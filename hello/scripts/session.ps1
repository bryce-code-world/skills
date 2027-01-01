# Windows Codex session state. Only ephemeral metadata lives alongside the local binding.
$script:SessionHome = Join-Path (Split-Path $PSScriptRoot -Parent) '.hello'
$script:PermissionFile = Join-Path $script:SessionHome 'codex-session.json'
$script:EpochFile = Join-Path $script:SessionHome 'session-epochs.json'
$script:SessionEncoding = [Text.UTF8Encoding]::new($false,$true)

function Read-SessionRecord($Path) {
    if ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked state' }
    $raw = [IO.File]::ReadAllText($Path,$script:SessionEncoding)
    if (!$raw.TrimStart().StartsWith('{')) { throw 'Invalid state' }
    return ($raw | ConvertFrom-Json -ErrorAction Stop)
}
function Assert-SessionText($Value,[string]$Fields) {
    # PowerShell coerces a comparison to the type of its left operand, including arrays.
    foreach ($key in $Fields.Split(' ')) {
        if ($Value.$key -isnot [string] -or !$Value.$key.Trim()) { throw 'Invalid metadata' }
    }
}
function Write-SessionRecord($Path,$Value) {
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp,($Value | ConvertTo-Json -Depth 6 -Compress),$script:SessionEncoding)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp,$Path,"$tmp.old",$true) }
        else { [IO.File]::Move($tmp,$Path) }
    } finally { [IO.File]::Delete($tmp); [IO.File]::Delete("$tmp.old") }
}
function Enter-SessionLock($Path,$Seconds=10) {
    # binding.lock is shared with native bind/init. Never hold it while acquiring a profile lock.
    $end = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ($true) {
        try {
            return [IO.FileStream]::new([string]$Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        } catch [IO.IOException] {
            if (![IO.File]::Exists($Path) -or [DateTime]::UtcNow -ge $end) { throw 'Session busy' }
            Start-Sleep -Milliseconds 30
        }
    }
}
function Enter-PermissionLock {
    if ([IO.File]::GetAttributes($script:SessionHome) -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked installation state' }
    return Enter-SessionLock (Join-Path $script:SessionHome 'binding.lock')
}
function Get-SessionDirectory([string]$Path) {
    if ($Path -notmatch '^[a-z]:[\\/]' -or $Path -match '[\x00-\x1f"]') { throw 'Absolute local directory required' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\','/')
    if ($full.Length -le 3) { throw 'Invalid directory' }
    $dir = [IO.DirectoryInfo]::new($full)
    while ($dir) {
        if ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Linked directory' }
        $dir = $dir.Parent
    }
    return $full
}
function Get-ProfileAdmin($Root) {
    if ([IO.Directory]::Exists("$Root/_档案管理")) {
        if ([IO.Directory]::Exists("$Root/09-档案管理")) { throw 'Ambiguous profile' }
        return "$Root/_档案管理/系统/资料包"
    }
    return "$Root/09-档案管理/04-资料包管理"
}
function Get-SessionBinding($Sessions) {
    $config = Join-Path $script:SessionHome 'config.json'
    $binding = Read-SessionRecord $config
    Assert-SessionText $binding 'profile_root package_id subject_id'
    $directory = Get-SessionDirectory $Sessions
    $root = Get-SessionDirectory $binding.profile_root
    if (($binding.config_version -isnot [int] -and $binding.config_version -isnot [long]) -or $binding.config_version -ne 1 -or
        ($directory+'\').StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid binding' }
    $admin = Get-ProfileAdmin $root
    $state = Read-SessionRecord "$admin/state.json"
    Assert-SessionText $state 'capture_mode package_id subject_id'
    if (($state.schema_version -isnot [int] -and $state.schema_version -isnot [long]) -or $state.schema_version -notin 4,5 -or $state.capture_mode -cnotin 'prompt','auto-stage','explicit' -or
        $state.package_id -cne $binding.package_id -or $state.subject_id -cne $binding.subject_id) { throw 'Profile mismatch' }
    $pending = if ($state.schema_version -eq 5) { "$root/_档案管理/系统/版本与恢复/事务/pending" } else { "$admin/事务/pending" }
    return @{root=$root;sessions=$directory;package=$state.package_id;owner=$state.subject_id;state=$state
        pending=$pending;binding=[IO.File]::GetLastWriteTimeUtc($config).Ticks.ToString()}
}
function Get-SpanDigest([string]$salt,[string]$span) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [Convert]::ToBase64String($sha.ComputeHash($script:SessionEncoding.GetBytes("$salt/$span"))) }
    finally { $sha.Dispose() }
}
function Clear-SessionTickets($Old,[bool]$GlobalOnly) {
    # Epoch rotation is authoritative even when a previous session directory is offline.
    if (!$Old -or !$Old.base) { return }
    try {
        $dir = Get-SessionDirectory $Old.sessions
        if (![IO.Directory]::Exists($dir)) { return }
        foreach ($p in [IO.Directory]::GetFiles($dir,'ticket-*')) {
            if ([IO.Path]::GetFileName($p) -cnotmatch '\Aticket-[A-Za-z0-9_-]{1,100}\z') { continue }
            try {
                $ticket = Read-SessionRecord $p
                if ($ticket.base -ceq $Old.base -and (!$GlobalOnly -or $ticket.automatic)) { [IO.File]::Delete($p) }
            } catch { continue }
        }
    } catch { return }
}
function Reset-SessionPermission {
    if (![IO.File]::Exists($script:EpochFile)) { return }
    $old = $null
    try { $old = Read-SessionRecord $script:EpochFile } catch { }
    [IO.File]::Delete($script:EpochFile)
    Clear-SessionTickets $old $false
}
function Get-SessionPermission($PrivateDir,[bool]$Inspect=$false) {
    # Observe even a temporary loss of authorization. A restored file cannot revive the old epoch.
    try {
        if (![IO.File]::Exists($script:PermissionFile)) { Reset-SessionPermission; return }
        $grant = Read-SessionRecord $script:PermissionFile
        Assert-SessionText $grant 'mode sessions root package_id subject_id'
        $ctx = Get-SessionBinding $grant.sessions
        if ($grant.mode -cne 'auto-stage' -or (Get-SessionDirectory $grant.root) -cne $ctx.root -or
            $grant.package_id -cne $ctx.package -or $grant.subject_id -cne $ctx.owner -or
            $ctx.state.capture_mode -ceq 'explicit') { Reset-SessionPermission; return }
        $globalScope = $grant.scope -is [string] -and $grant.scope -ceq 'global'
        $old = if ([IO.File]::Exists($script:EpochFile)) { Read-SessionRecord $script:EpochFile }
        if ($old) {
            Assert-SessionText $old 'base global_id binding root sessions package owner'
            if ($old.global -isnot [bool] -or ($old.schema -isnot [int] -and $old.schema -isnot [long]) -or
                $old.base -cnotmatch '\A[a-f0-9]{32}\z' -or $old.global_id -cnotmatch '\A[a-f0-9]{32}\z') { throw 'Invalid epoch' }
        }
    } catch { Reset-SessionPermission; return }
    $same = $old -and $old.base -and $old.global_id -and $old.binding -ceq $ctx.binding -and
        $old.root -ceq $ctx.root -and $old.sessions -ceq $ctx.sessions -and $old.package -ceq $ctx.package -and
        $old.owner -ceq $ctx.owner -and $old.schema -eq $ctx.state.schema_version
    if (!$same -or $old.global -ne $globalScope) {
        $base = if ($same) { $old.base } else { [guid]::NewGuid().ToString('N') }
        $epoch = @{base=$base;global_id=[guid]::NewGuid().ToString('N');global=$globalScope
            root=$ctx.root;sessions=$ctx.sessions;package=$ctx.package;owner=$ctx.owner
            schema=$ctx.state.schema_version;binding=$ctx.binding;config_version=1
            observed_at=[DateTime]::UtcNow.ToString('o')}
        Write-SessionRecord $script:EpochFile $epoch
        Clear-SessionTickets $old $same
    } else { $epoch = $old }
    $ctx.unavailable = if ($ctx.sessions -ne $PrivateDir) { 'sessions' }
        elseif ([IO.Directory]::Exists($ctx.pending)) { 'pending' } else { '' }
    if ($ctx.unavailable -and !$Inspect) { return }
    $ctx.base = $epoch.base
    $ctx.global_id = $epoch.global_id
    $ctx.global = $globalScope
    return $ctx
}
function Set-SessionPermission($PrivateDir,$Action) {
    # Caller holds binding.lock. Only an explicit management command can grant rights.
    if ($Action -ceq 'revoke') {
        [IO.File]::Delete($script:PermissionFile)
        Reset-SessionPermission
        if ([IO.File]::Exists($script:PermissionFile)) { throw 'Could not revoke' }
        return @{ok=$true;scope='off'}
    }
    $current = Get-SessionPermission $PrivateDir ($Action -ceq 'status')
    if ($Action -cin 'active','global') {
        $ctx = Get-SessionBinding $PrivateDir
        if ($ctx.state.capture_mode -ceq 'explicit' -or [IO.Directory]::Exists($ctx.pending)) { throw 'Unavailable profile' }
        $grant = @{mode='auto-stage';sessions=$ctx.sessions;root=$ctx.root;package_id=$ctx.package
            subject_id=$ctx.owner;authorized_at=[DateTime]::UtcNow.ToString('o')}
        if ($Action -ceq 'global') { $grant.scope='global' }
        if (!$current -or $current.global -eq ($Action -ceq 'global')) { Reset-SessionPermission }
        Write-SessionRecord $script:PermissionFile $grant
        $current = Get-SessionPermission $PrivateDir
        if (!$current -or $current.global -ne ($Action -ceq 'global')) { throw 'Not enabled' }
    } elseif ($Action -cne 'status') { throw 'Invalid permission action' }
    $configured = [IO.File]::Exists($script:PermissionFile)
    $scope = if (!$configured) { 'off' } elseif (!$current) { 'unknown' } elseif ($current.global) { 'global' } else { 'active' }
    $policy = try { (Get-SessionBinding $PrivateDir).state.capture_mode } catch { 'unknown' }
    $reason = if ($current) { $current.unavailable } elseif ($configured) { 'invalid-or-ineligible' } else { 'off' }
    return @{ok=$true;scope=$scope;capture_mode=$policy;configured=$configured;available=(!$reason);unavailable=$reason}
}

function Get-SessionRequest($Request,$Candidates) {
    Assert-SessionText $Request 'sid turn nonce sessions'
    $sid = $Request.sid
    $turn = $Request.turn
    $nonce = $Request.nonce
    if ($env:HELLO_INTERNAL -or $sid -isnot [string] -or $turn -isnot [string] -or $nonce -isnot [string] -or
        $env:CODEX_THREAD_ID -cne $sid -or $sid -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z' -or
        $turn -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z' -or $nonce -cnotmatch '\A[a-f0-9]{32}\z') { throw 'Invalid session' }
    $dir = Get-SessionDirectory $Request.sessions
    $ctx = Get-SessionPermission $dir
    if (!$ctx -or [IO.File]::Exists("$dir/off-$sid")) { throw 'Unavailable session' }
    $path = Join-Path $dir "ticket-$sid"
    $t = Read-SessionRecord $path
    Assert-SessionText $t 'sid turn nonce salt base global_id root package owner'
    if ($t.spans -isnot [array] -or $t.until -isnot [long] -or $t.sid -cne $sid -or $t.turn -cne $turn -or $t.nonce -cne $nonce -or !$t.salt -or
        $t.base -cne $ctx.base -or $t.root -cne $ctx.root -or $t.package -cne $ctx.package -or
        $t.owner -cne $ctx.owner -or $t.automatic -isnot [bool] -or
        ($t.automatic -and (!$ctx.global -or $t.global_id -cne $ctx.global_id)) -or
        (!$t.automatic -and [IO.File]::ReadAllText("$dir/active-$sid") -cne $ctx.base) -or
        [DateTime]::UtcNow.Ticks -ge [long]$t.until) { throw 'Expired session' }
    if ($Candidates -isnot [array] -or !$Candidates.Count -or $Candidates.Count -gt 32) { throw 'Invalid batch' }
    foreach ($span in $t.spans) {
        if ($span -isnot [string] -or $span -cnotmatch '\A[A-Za-z0-9+/]{43}=\z') { throw 'Invalid proof' }
    }
    # Keep batch order, but ignore object key order on a retry. Never discard unknown fields.
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $canonical = foreach ($item in $Candidates) {
        $names = @($item.PSObject.Properties.Name)
        if ($names.Count -ne 6 -or ($names | Where-Object { $_ -cnotin 'domain','type','subject','summary','evidence','occurred' })) { throw 'Unexpected field' }
        Assert-SessionText $item 'domain type subject summary evidence'
        if ($item.occurred -isnot [string]) { throw 'Invalid date' }
        if (!$seen.Add($item.evidence)) { throw 'Repeated session evidence' }
        if ($item.evidence -isnot [string] -or !$item.evidence.Equals($item.summary) -or
            $t.spans -cnotcontains (Get-SpanDigest $t.salt $item.evidence) -or
            $item.subject -isnot [string] -or $item.subject.Length -gt 40 -or
            $item.subject -match '[\d<>@:/\\]|病情|复诊|住址|密码|同事|身份证') { throw 'Invalid evidence' }
        [ordered]@{domain=$item.domain;type=$item.type;subject=$item.subject;summary=$item.summary;evidence=$item.evidence;occurred=$item.occurred}
    }
    $digest = Get-SpanDigest $t.salt (ConvertTo-Json -InputObject @($canonical) -Depth 3 -Compress)
    if ($t.PSObject.Properties['claim'] -or $t.PSObject.Properties['done'] -or $t.PSObject.Properties['added']) {
        if ($t.claim -isnot [string] -or $t.claim -cne $digest -or $t.done -isnot [bool] -or !$t.done -or
            ($t.added -isnot [int] -and $t.added -isnot [long]) -or $t.added -lt 0 -or $t.added -gt $Candidates.Count) {
            throw 'Invalid or consumed ticket'
        }
    }
    return @{context=$ctx;ticket=$t;path=$path;digest=$digest}
}
function Complete-SessionRequest($Envelope,$Root,$Added,$StageDir,$PendingDir) {
    # The journal already holds the profile lock. Linearize revoke, off and turn changes
    # against the redo-directory move, not against the earlier launch of the child.
    Assert-SessionText $Envelope.session_request 'sid sessions'
    $sid = $Envelope.session_request.sid
    if ($sid -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z') { throw 'Invalid session' }
    $dir = Get-SessionDirectory $Envelope.session_request.sessions
    $turnGuard = Enter-SessionLock (Join-Path $dir "turn-$sid")
    $guard = $null
    try {
        $guard = Enter-PermissionLock
        $check = Get-SessionRequest $Envelope.session_request $Envelope.candidates
        $ctx = $check.context
        $ticket = $check.ticket
        if ($ticket.claim -or $ctx.root -ne $Root -or $ctx.package -cne $Envelope.session_package) { throw 'Session changed' }
        $ticket | Add-Member NoteProperty claim $check.digest
        $ticket | Add-Member NoteProperty added $Added
        $ticket | Add-Member NoteProperty done $false
        Write-SessionRecord $check.path $ticket
        if ([DateTime]::UtcNow.Ticks -ge [long]$ticket.until) { throw 'Expired session' }
        if ($Added) { [IO.Directory]::Move($StageDir,$PendingDir) }
        $ticket.done = $true
        Write-SessionRecord $check.path $ticket
    } finally {
        if ($guard) { $guard.Dispose() }
        $turnGuard.Dispose()
    }
}
