# Live Codex uses session and stage only. Other modes are isolated tests.
param([string]$Provider,[string]$PrivateDir,[string]$Mode,[string]$JobSession,[string]$JobTurn)
$ErrorActionPreference = 'Stop'
$utf = [Text.UTF8Encoding]::new($false,$true)
[Console]::InputEncoding = [Console]::OutputEncoding = $OutputEncoding = $utf
$install = Split-Path $PSScriptRoot -Parent
function Read-ObjectFile($path) { [IO.File]::ReadAllText($path,$utf) | ConvertFrom-Json }
$permissionFile = "$install/.hello/codex-session.json"
function Get-ProfileAdmin($Root) {
    if ([IO.Directory]::Exists("$Root/_档案管理")) {
        if ([IO.Directory]::Exists("$Root/09-档案管理") -or [IO.Directory]::Exists("$Root/_档案管理/系统/版本与恢复/事务/pending")) { throw 'Unavailable profile.' }
        return "$Root/_档案管理/系统/资料包"
    }
    return "$Root/09-档案管理/04-资料包管理"
}
function Get-SessionPermission {
    if (![IO.File]::Exists($permissionFile)) { return }
    $grant = Read-ObjectFile $permissionFile
    $binding = Read-ObjectFile "$install/.hello/config.json"
    if ($grant.mode -cne 'auto-stage' -or $grant.sessions -ne $PrivateDir -or
        $binding.config_version -ne 1 -or !$binding.package_id -or !$binding.subject_id -or
        $grant.root -cne $binding.profile_root -or $grant.package_id -cne $binding.package_id -or
        $grant.subject_id -cne $binding.subject_id) { return }
    $state = Read-ObjectFile "$(Get-ProfileAdmin $grant.root)/state.json"
    if ($state.schema_version -notin 4,5 -or $state.capture_mode -cnotin 'prompt','auto-stage' -or
        $state.package_id -cne $binding.package_id -or $state.subject_id -cne $binding.subject_id) { return }
    $state | Add-Member -NotePropertyName globalSession -NotePropertyValue ($grant.scope -is [string] -and $grant.scope -ceq 'global')
    return $state
}
function Get-SpanDigest([string]$salt,[string]$span) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [Convert]::ToBase64String($sha.ComputeHash($utf.GetBytes("$salt/$span"))) }
    finally { $sha.Dispose() }
}
function Invoke-SessionStage {
    if ($Provider -cne 'codex' -or $env:HELLO_INTERNAL -or $env:CODEX_THREAD_ID -cne $JobSession -or
        $JobSession -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z' -or $JobTurn -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z') { throw 'Session' }
    $marker = [IO.Path]::Combine($PrivateDir, 'active-' + $JobSession)
    $data = [Console]::In.ReadToEnd() | ConvertFrom-Json
    $state = Get-SessionPermission
    $ticket = Read-ObjectFile $marker
    if ($data -is [array] -or @($data.PSObject.Properties.Name).Count -ne 1 -or
        !$state -or ($ticket.automatic -and !$state.globalSession) -or
        [IO.File]::Exists([IO.Path]::Combine($PrivateDir, 'off-' + $JobSession)) -or
        $ticket.turn -cne $JobTurn -or $ticket.package -cne $state.package_id -or
        $ticket.owner -cne $state.subject_id -or $ticket.until -lt [DateTime]::UtcNow.Ticks -or
        $data.candidates -isnot [array] -or !$data.candidates.Count -or $data.candidates.Count -gt 32) { throw 'Inactive' }
    foreach ($item in $data.candidates) {
        if ($item.evidence -isnot [string] -or $ticket.spans -cnotcontains (Get-SpanDigest $ticket.salt $item.evidence) -or
            $item.subject -isnot [string] -or $item.subject.Length -gt 40 -or $item.subject -match '[\d<>@:/\\]') { throw 'Evidence' }
    }
    $grant = Read-ObjectFile $permissionFile
    $q = @{op='extract';medium='chat';quality='personal';locator="codex/$JobSession/$JobTurn"
        version=$state.profile_version;progress=$state.progress_version;session_package=$state.package_id
        excerpt=($data.candidates.evidence -join ' ');candidates=$data.candidates}
    $file = Join-Path $PrivateDir ([guid]::NewGuid().ToString()+'.json')
    try {
        [IO.File]::WriteAllText($file,($q | ConvertTo-Json -Depth 8 -Compress),$utf)
        $current = Get-SessionPermission
        if (!$current -or ($ticket.automatic -and !$current.globalSession) -or
            (Read-ObjectFile $marker).salt -cne $ticket.salt) { throw 'Expired' }
        $result = & "$PSHOME/powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "$PSScriptRoot/profile_store.ps1" journal --root $grant.root --input $file --confirmed
        if ($LASTEXITCODE) { throw 'Journal' }
        $reply = $result | ConvertFrom-Json
        if (!$reply.ok) { throw 'Journal' }
        [Console]::Write((@{ok=$true;added=$reply.added} | ConvertTo-Json -Compress))
    } finally { [IO.File]::Delete($file) }
}
if ($Mode -ceq 'stage') {
    try { Invoke-SessionStage } catch { [Console]::Error.WriteLine("Hello stage failed: $($_.InvocationInfo.ScriptLineNumber)"); exit 1 }
    exit 0
}
function Invoke-SessionPrompt {
    $state = $null
    if ($Provider -cne 'codex' -or $env:HELLO_INTERNAL -or ![IO.Path]::IsPathRooted($PrivateDir)) { return }
    $e = [Console]::In.ReadToEnd() | ConvertFrom-Json
    if ($e -is [array] -or $e.hook_event_name -cne 'UserPromptSubmit' -or $e.agent_type -or $e.agent_id -or
        $e.prompt -isnot [string] -or $e.session_id -isnot [string] -or
        $e.session_id -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z') { return }
    $marker = [IO.Path]::Combine($PrivateDir, 'active-' + $e.session_id)
    $off = [IO.Path]::Combine($PrivateDir, 'off-' + $e.session_id)
    $automatic = $false
    $body = $e.prompt
    $called = $body -match '^\s*(?:\$hello|\[\$hello\]\((?:[^)\r\n]*[\\/])?hello[\\/]SKILL\.md\))(?=$|[\s，。,:：！!？?])'
    if ($called) {
        $body = $body.Substring($Matches[0].Length).Trim()
        [void][IO.Directory]::CreateDirectory($PrivateDir)
        if ($body -match '^(off|stop|停止|关闭|停用|暂停)($|[\s。！!])') {
            [IO.File]::WriteAllText($off,'',$utf)
            if ([IO.File]::Exists($marker)) { [IO.File]::Delete($marker) }
            return @{systemMessage='Hello 已停止处理本会话的后续输入。'}
        }
        if ([IO.File]::Exists($off)) { [IO.File]::Delete($off) }
        [IO.File]::WriteAllText($marker,'',$utf)
        $state = Get-SessionPermission
    } else {
        if ([IO.File]::Exists($off)) { return }
        $automatic = ![IO.File]::Exists($marker)
        if (!$automatic -and (Get-Item -LiteralPath $marker).Length -gt 0) {
            $prior = Read-ObjectFile $marker
            [IO.File]::Delete($marker)
            $automatic = [bool]$prior.automatic
            $state = Get-SessionPermission
            if (!$state -or $prior.package -cne $state.package_id -or $prior.owner -cne $state.subject_id) { return }
        } else {
            $state = Get-SessionPermission
            if (!$state.globalSession) {
                if ($automatic) { return }
                $state = $null
            } else { $automatic = $true }
        }
        if ($automatic -and !$state.globalSession) { return }
    }
    if ($state) {
        $turn = $e.turn_id
        if ($turn -isnot [string] -or $turn -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z') { $turn = [guid]::NewGuid().ToString() }
        $salt = [guid]::NewGuid().ToString()
        if ($body -match '别记|不要记录|不许记录|不要保存|不留档|不要采集|不要提取|不要暂存|不要存档') { $body = '' }
        $body = $body -replace '(?ms)^\s*(```|~~~).*?(?:^\s*\1[^\r\n]*|\z)',''
        $body = $body -replace '(?m)^[ \t]*(?:>|# |\|).*$', ''
        $spans = @(foreach ($line in ($body -split '[。！？；\r\n]')) {
            $span = $line.Trim()
            if ($span -and $span.Length -le 256 -and $span -notmatch '不要记录|不要保存|别记|不许记录|密码|口令|验证码|密钥|身份证|住址|银行卡|token|password|api[_ -]?key|sk-|[0-9]{7}|@|https?://|[<>\x00-\x1f]') {
                Get-SpanDigest $salt $span
            }
        })
        if ($automatic -and !$spans.Count) { return }
        [void][IO.Directory]::CreateDirectory($PrivateDir)
        $ticket = @{turn=$turn;salt=$salt;spans=$spans;package=$state.package_id;owner=$state.subject_id;automatic=$automatic
            until=[DateTime]::UtcNow.AddHours(1).Ticks}
        [IO.File]::WriteAllText($marker,($ticket | ConvertTo-Json -Compress),$utf)
        if (!$spans.Count -and !$called) { return }
        $cmd = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$PSCommandPath+'" codex "'+$PrivateDir+'" stage '+$e.session_id+' '+$turn
        return @{hookSpecificOutput=@{hookEventName='UserPromptSubmit';additionalContext=(
            'Hello 本轮已授权自动暂存。先完成原任务。仅考虑本轮本人明确自述的长期经历、价值观、认知变化、习惯和稳定偏好。排除代码、工作指令、转述、第三方、假设、临时信息、自动消息及敏感隐私。不扫描历史，不推测。拒绝、停止或无候选时跳过全部提取步骤，不读资料、不提示。' +
            "仅有候选时读取 $install/references/extraction.md 和领域矩阵。每项只含 domain、type、subject、summary、evidence、occurred。subject 不含数字及特殊符号。evidence 取去掉调用前缀后按中文句末标点、分号或换行切分的完整短句，去掉分隔符和两端空白。" +
            '有候选须在本轮结束前自动将 {"candidates":[...]} 以 UTF-8 JSON 从标准输入送给以下命令。只写待审，无需逐项询问。不得自动入档或绕过失败，失败须告知。保留原命令参数，运行超时至少 180 秒。命令为 ' + $cmd
        )}}
    }
    return @{hookSpecificOutput=@{
        hookEventName='UserPromptSubmit'
        additionalContext='本会话已调用 $hello。按 hello/SKILL.md 和 references/extraction.md 先完成当前任务，仅从本轮本人明确自述中识别长期变化。排除转述、指令、第三方、临时参数和敏感细节。不扫描历史，不另调模型。仅在私密对话中逐条预览候选，未经本人明确确认不得暂存或入档。无候选则不提，拒绝或停止时立即停止。'
    }}
}
if ($Mode -ceq 'session') {
    try {
        $result = Invoke-SessionPrompt
        if ($result) { [Console]::Write(($result | ConvertTo-Json -Compress)) }
    } catch { [Console]::Write('{"systemMessage":"Hello 本轮未运行，请检查事件格式与会话目录权限。"}') }
    return
}

function Test-Grant {
    if ($Mode -eq 'worker' -and (!(Test-Running) -or ![IO.File]::Exists("$base/$JobSession.$JobTurn.ready"))) { return $false }
    if ($approved -and !$approved.Equals([IO.File]::ReadAllText("$PrivateDir/approved.txt",$utf))) { return $false }
    if ([IO.File]::ReadAllText("$PrivateDir/grant.json",$utf) -cne $rawGrant) { return $false }
    $cfg = Read-ObjectFile "$install/.hello/config.json"
    $admin = Get-ProfileAdmin $g.root
    $state = Read-ObjectFile "$admin/state.json"
    foreach ($obj in @($cfg,$state,(Read-ObjectFile "$admin/manifest.json"))) {
        if (!$obj.package_id -or !$obj.subject_id -or $obj.package_id -cne $g.package_id -or
            $obj.subject_id -cne $g.subject_id) { return $false }
    }
    return ($cfg.config_version -eq 1 -and $cfg.profile_root -ceq $g.root -and
        $state.schema_version -in 4,5 -and $state.capture_mode -cin 'prompt','auto-stage' -and
        ![IO.Directory]::Exists("$admin/事务/pending"))
}
function Invoke-LocalExtractor {
    $schema = "$install/assets/extraction.schema.json"
    $rules = [IO.File]::ReadAllLines("$install/references/extraction.md",$utf) -cmatch '^>'
    $domains = [IO.File]::ReadAllLines("$install/assets/profile-templates/target-package/主题覆盖矩阵.md",$utf) -cmatch '^\| \d\d\.\d\d '
    if (!$rules -or $domains.Count -ne 31) { return }
    $message = (@($rules) + $domains + ('材料 ' + (ConvertTo-Json -InputObject $approved -Compress))) -join [Environment]::NewLine
    switch ($Provider) {
        codex { $options = @('exec','--ephemeral','--ignore-user-config','--sandbox','read-only','--skip-git-repo-check','--output-schema',$schema,'-') }
        agy {
            $options = @('-p','--input-format','stream-json','--output-format','stream-json','--json-schema',$schema,'--sandbox','--disable-slash-commands')
            $message = @{event='user';message=@{content=$message}} | ConvertTo-Json -Compress
        }
        claude {
            $spec = (Read-ObjectFile $schema | ConvertTo-Json -Depth 20 -Compress).Replace('"','\"')
            $options = @('-p','--bare','--tools','""','--no-session-persistence','--output-format','json','--json-schema',$spec)
        }
    }
    $env:HELLO_INTERNAL = '1'
    Push-Location -LiteralPath $work
    try {
        $env:HELLO_FLAGS = ConvertTo-Json -InputObject $options -Compress
        $env:HELLO_CLI = $g.cli
        $start=[Diagnostics.ProcessStartInfo]::new("$PSHOME/powershell.exe",('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$PSScriptRoot+'\hook.ps1" '+$Provider+' "'+$PrivateDir+'" invoke'))
        $start.UseShellExecute=$false; $start.CreateNoWindow=$true; $start.WorkingDirectory=$work
        $start.RedirectStandardInput=$start.RedirectStandardOutput=$start.RedirectStandardError=$true
        $start.StandardOutputEncoding=$utf
        $proc=[Diagnostics.Process]::Start($start)
        try {
            $outputTask=$proc.StandardOutput.ReadToEndAsync()
            $errors=$proc.StandardError.ReadToEndAsync()
            $bytes=$utf.GetBytes($message)
            $writing=$proc.StandardInput.BaseStream.WriteAsync($bytes,0,$bytes.Length)
            if ($writing.Wait(5000)) { $proc.StandardInput.Close() }
            $timeout=if ([string]$g.timeout -match '^([1-9]|[12][0-9]|30)$') { [int]$g.timeout } else { 15 }
            if (!$proc.WaitForExit($timeout*1000)) {
                $script:outcome=124
                & "$env:SystemRoot/System32/taskkill.exe" /PID $proc.Id /T /F *> $null
                return
            }
            if ($proc.ExitCode -eq 75) { $script:outcome=75; return }
            $script:outcome=65
            if ($proc.ExitCode -or !$outputTask.Wait(1000)) { return }
            $out=$outputTask.Result.Trim() -split '\r?\n'
        } finally { $proc.Dispose() }
        if ($Provider -eq 'agy') {
            $response = @($out)[-1] | ConvertFrom-Json
            if ($response.event -cne 'result') { return }
        } else { $response = ($out -join ' ') | ConvertFrom-Json }
        if ($Provider -ne 'codex') {
            if ($response.is_error -or ($Provider -eq 'claude' -and $response.type -cne 'result')) { return }
            $response = $response.structured_output
        }
        if ($response -is [PSCustomObject] -and ($response.PSObject.Properties.Name -join ',') -ceq 'candidates' -and
            $response.candidates -is [array] -and $response.candidates.Count -le 32) {
            if (!$response.candidates.Count) { $script:outcome=0; return }
            return $response
        }
    } finally { Pop-Location }
}
function Invoke-HelloHook {
    if ($env:HELLO_INTERNAL -or $Provider -cnotin 'agy','codex','claude' -or ![IO.Path]::IsPathRooted($PrivateDir)) { return }
    $PrivateDir = [IO.Path]::GetFullPath($PrivateDir).TrimEnd([char]92)
    if ($Mode) {
        if ($Mode -cnotin 'managed','worker') { return }
        . "$PSScriptRoot/runtime.ps1" $Provider $PrivateDir
        Remove-Expired
        if (!(Test-Running)) { return }
    }
    $approved = $null
    $rawGrant = [IO.File]::ReadAllText("$PrivateDir/grant.json",$utf)
    $g = $rawGrant | ConvertFrom-Json
    if ($g.state -cne 'enabled' -or $g.excluded -cne 'no' -or $g.origin -cne 'personal' -or
        $g.transport -cne 'local-isolated' -or $g.host -cne $Provider -or !$g.cwd -or
        $g.revision -cnotmatch '^[A-Za-z0-9_-]{1,64}$' -or ![IO.Path]::IsPathRooted($g.cli) -or
        [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($g.cli)) -cne $PrivateDir -or
        [IO.Path]::GetExtension($g.cli) -cne '.ps1' -or ![IO.File]::Exists($g.cli) -or !(Test-Grant)) { return }
    if ($Mode -eq 'worker') {
        if ($JobSession -cne $g.session -or $JobTurn -cnotmatch '^[a-zA-Z0-9_-]{1,100}$') { return }
        $sid=$JobSession; $turn=$JobTurn; $kind='Stop'
    } else {
        $e = [Console]::In.ReadToEnd() | ConvertFrom-Json
        if ($e.cwd -cne $g.cwd -or $e.agent_id -or $e.agent_type -or $e.agentId -or
            ($e.role -and $e.role -cne 'user') -or ($e.source -and $e.source -cne 'user')) { return }
        if ($Provider -eq 'agy') {
            $sid = $e.conversationId
            if ($sid -cne $e.rootConversationId) { return }
            $kind = $e.hookEventName
            $turn = [string]$e.initialNumSteps
            if ($kind -ceq 'PreInvocation') {
                if ([string]$e.invocationNum -cne '0' -or $turn -notmatch '^\d+$') { return }
                $kind = 'UserPromptSubmit'
            } elseif ($kind -ceq 'UserPromptSubmit') { return }
        } else {
            $sid = $e.session_id
            $kind = $e.hook_event_name
            $turn = if ($Provider -eq 'codex') { $e.turn_id } else { $e.prompt_id }
        }
    }
    if ($sid -isnot [string] -or $sid -cnotmatch '^[A-Za-z0-9_-]{1,100}$' -or $sid -cne $g.session) { return }
    $prefix = "$PrivateDir/$Provider-$sid"
    if ($Mode) { $prefix="$base/$sid" }
    $slot = "$prefix.active"
    if ($Mode -eq 'managed') { [IO.File]::WriteAllText("$base/trigger",'') }
    if ($kind -cin 'Interrupt','StopFailure') {
        if ($Mode) { Set-Gap $slot 'interrupted'; return }
        if ([IO.File]::Exists($slot)) { [IO.File]::Delete($slot) }
        return
    }
    $approved = [IO.File]::ReadAllText("$PrivateDir/approved.txt",$utf)
    if (!$approved.Trim() -or $approved -match '[\x00-\x1f]') { return }
    $seal = [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash($utf.GetBytes($rawGrant+$approved)))
    if ($Mode) { $seal+=[IO.File]::ReadAllText("$base/enabled") }
    if ($kind -ceq 'UserPromptSubmit') {
        $text = if ($Provider -eq 'agy') { $e.lastUserInput } else { $e.prompt }
        if ($turn -cnotmatch '^[A-Za-z0-9_-]{1,100}$' -or $text -isnot [string] -or !$text.Equals($approved)) {
            [IO.File]::Delete($slot)
            return
        }
        if ($Mode) {
            foreach ($ext in 'ready','done','gap') { if ([IO.File]::Exists("$prefix.$turn.$ext")) { return } }
            if ([IO.File]::Exists($slot) -and [IO.File]::ReadAllText($slot) -cne "$turn $seal") { Set-Gap $slot 'missing_stop' }
        }
        if ([IO.File]::Exists("$prefix.$turn.claim")) { return }
        [IO.File]::WriteAllText($slot,"$turn $seal",$utf)
        return
    }
    if ($kind -cne 'Stop') { return }
    if ($Mode -eq 'worker') { $slot="$prefix.$turn.ready" }
    $pending = [IO.File]::ReadAllText($slot,$utf).Split(' ')
    if ($Mode -ne 'worker' -and $Provider -eq 'agy') {
        $turn = $pending[0]
        if ($e.lastUserInput -isnot [string] -or !$approved.Equals($e.lastUserInput) -or $e.terminationReason -cne 'NO_TOOL_CALL' -or
            [string]$e.executionNum -cne '0' -or $e.continuationActive -isnot [bool] -or $e.continuationActive -or
            $e.fullyIdle -isnot [bool] -or !$e.fullyIdle) { return }
    } elseif ($Mode -ne 'worker' -and ($e.stop_hook_active -isnot [bool] -or $e.stop_hook_active)) { return }
    if ($turn -cne $pending[0] -or $seal -cne $pending[1] -or $turn -cnotmatch '^[A-Za-z0-9_-]{1,100}$') { return }
    $work = "$prefix.$turn"
    if ($Mode -eq 'managed') {
        [IO.File]::Move($slot,"$work.ready")
        if ($g.dispatch -cne 'manual') {
            $argsList='-NoProfile -ExecutionPolicy Bypass -File "'+$PSScriptRoot+'\runtime.ps1" '+$Provider+' "'+$PrivateDir+'" drain'
            Start-Process -WindowStyle Hidden -FilePath "$PSHOME/powershell.exe" -ArgumentList $argsList
        }
        return
    }
    if (!$Mode) { [IO.File]::Move($slot,"$work.claim") }
    [void][IO.Directory]::CreateDirectory($work)
    $file = "$work/request.json"
    try {
        $state = Read-ObjectFile "$(Get-ProfileAdmin $g.root)/state.json"
        if (!(Test-Grant)) { return }
        $result = Invoke-LocalExtractor
        if (!$result -or !(Test-Grant)) { return }
        $request = @{op='extract';version=$state.profile_version;progress=$state.progress_version;medium='chat'
            locator="$Provider/$sid/$turn";quality='personal';excerpt=$approved;candidates=$result.candidates}
        [IO.File]::WriteAllText($file,($request | ConvertTo-Json -Depth 10 -Compress),$utf)
        & "$PSHOME/powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot/profile_store.ps1" journal --root $g.root --input $file --confirmed *> $null
        if (!$LASTEXITCODE) { $script:outcome=0 }
    } finally {
        [IO.File]::Delete($file)
        [IO.Directory]::Delete($work)
    }
}
if ($Mode -ceq 'invoke' -and $env:HELLO_INTERNAL -eq '1') {
    $flags=$env:HELLO_FLAGS | ConvertFrom-Json
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($env:HELLO_CLI)) -cne $PrivateDir) { exit 1 }
    & $env:HELLO_CLI @flags
    exit $LASTEXITCODE
}
$script:outcome=1
try { Invoke-HelloHook } catch { }
if ($Mode -eq 'worker') { exit $script:outcome }
exit 0
