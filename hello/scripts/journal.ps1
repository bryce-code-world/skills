# Interview journal for schema 4 and 5. Stage a complete redo set before publishing any changes.
. (Join-Path $PSScriptRoot 'interview.ps1')
. (Join-Path $PSScriptRoot 'history.ps1')
. (Join-Path $PSScriptRoot 'extraction.ps1')
. (Join-Path $PSScriptRoot 'reader.ps1')
. (Join-Path $PSScriptRoot 'judgment.ps1')
$ReviewFile = '09-档案管理/02-审核与核实/候选处置索引.json'
$InboxFile = '09-档案管理/02-审核与核实/待确认信息.md'
$ProgressFile = '09-档案管理/01-访谈与回访/访谈进度.md'
$SourcesFile = '09-档案管理/03-来源与权限/资料索引.md'
$LogFile = '09-档案管理/03-来源与权限/档案更新日志.md'
$StateFile4 = '09-档案管理/04-资料包管理/state.json'
$Archive4 = '05-原始资料/09-其他授权材料/旧包/年份待核实/'

function Convert-JournalJson($Value) {
    # Windows PowerShell escapes HTML characters even inside plain JSON.
    $json = ConvertTo-Json -InputObject $Value -Depth 6 -Compress
    return [regex]::Replace($json,'(?<!\\)\\u(0027|003c|003e|0026)',{param($m) [char][convert]::ToInt32($m.Groups[1].Value,16)})
}
function Need-Fields($Object,[string]$Names) {
    foreach ($name in $Names.Split(' ')) {
        $v = $Object.$name
        if ($v -isnot [string] -or !$v.Trim() -or $v -match '[\x00-\x1f\x7f]') { Fail "Invalid field: $name" }
    }
}
function Get-JournalPath($Rel) {
    if ($v5) {
        Assert-ReaderName $Rel
        if ($Rel -cnotmatch $readerPattern -or $Rel -cmatch '^(随手记|_档案管理/使用说明)\.md$|^_档案管理/系统/(索引|版本与恢复)/|/manifest\.json$') { Fail 'Unsafe journal destination.' }
    } elseif ($Rel -match '(^/|[:\\"\x00-\x1f]|(^|/)\.{1,2}(/|$)|[. ](/|$))' -or
        $Rel -cnotmatch '^(07-认知探索/0[3456]-[^/]+/X-[0-9]+-对照\.md$|0[1-6]-|08-应用成果/.+/说明\.md$|09-档案管理/0[123]-|09-档案管理/04-资料包管理/state\.json$|个人信息版图\.md$|个人全景档案\.md$|人生时间线\.md$)') {
        Fail 'Unsafe journal destination.'
    }
    $p = $root
    foreach ($part in $Rel.Split('/')) { $p = Join-Path $p $part; Assert-LocalPath $p }
    return $p
}
function Get-FileVersion($Path) {
    if ([IO.File]::Exists($Path)) { return (Get-Sha256Hex $Path).ToLowerInvariant() }
    if ([IO.Directory]::Exists($Path)) { Fail 'Destination is a directory.' }
    return '-'
}
function Add-Change($Rel,$Text,$Copy=$null,$Delete=$false) {
    $dest = Get-JournalPath $Rel
    $old = Get-FileVersion $dest
    if ($v5) {
        if (($files.ContainsKey($Rel) -and $files[$Rel] -cne $old) -or (!$files.ContainsKey($Rel) -and $old -cne '-')) { Fail "Edit conflict: $Rel" }
        if (!$Copy -and !$Delete -and $old -cne '-' -and (Read-Text $dest) -ceq $Text) { return $old }
    }
    $file = Join-Path $stage ([string]($changes.Count+1))
    $new = '-'
    if (!$Delete) {
        if ($Copy) { [IO.File]::Copy($Copy,$file) }
        else { [IO.File]::WriteAllText($file,$Text,$script:Utf8) }
        $new = Get-FileVersion $file
    }
    $changes.Add("$old`t$new`t$Rel")
    return $new
}
function Set-View($Rel,$Lines) {
    $text = if ($v5) { Get-ReaderPage $Rel } else { Read-Text (Get-JournalPath $Rel) }
    $head = ($text -split '(?m)^<!-- hello:journal -->',2)[0]
    [void](Add-Change $Rel ($head.TrimEnd()+"`n`n<!-- hello:journal -->`n"+($Lines -join "`n")+"`n"))
}
function Complete-Journal($Interrupt) {
    $plan = Join-Path $pending 'plan'
    Assert-LocalPath $plan
    $lines = [IO.File]::ReadAllLines($plan,$script:StrictUtf8)
    if ($lines.Count -lt 2 -or $lines[0] -cne "$($cfg.package_id) $($cfg.subject_id)") { Fail 'Foreign transaction.' }
    for ($i=1;$i -lt $lines.Count;$i++) {
        $old,$new,$rel = $lines[$i].Split("`t")
        $dest = Get-JournalPath $rel
        $src = Join-Path $pending ([string]$i)
        Assert-LocalPath $src
        $current = Get-FileVersion $dest
        if ($current -cne $old -and $current -cne $new) { Fail "Conflict: $rel" }
        if ($new -ceq '-') {
            if (!$rel.StartsWith($Archive4)) { Fail 'Unsafe rollback.' }
            if ($current -cne '-') { [IO.File]::Delete($dest) }
        } else {
            if ((Get-FileVersion $src) -cne $new) { Fail "Damaged transaction: $rel" }
            if ($current -cne $new) {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
                $temp = Join-Path $lockDir 'publish'
                [IO.File]::Copy($src,$temp,$true)
                if ($current -ceq '-') { [IO.File]::Move($temp,$dest) }
                else { [IO.File]::Replace($temp,$dest,(Join-Path $lockDir 'previous'),$true); [IO.File]::Delete((Join-Path $lockDir 'previous')) }
            }
        }
        if ($Interrupt) { Fail 'Interrupted after first write. Run recover.' }
    }
    $script:JournalPublishing = $true
    try { [void](Test-LayoutInventory $root $spec $true) } finally { $script:JournalPublishing = $false }
    [IO.Directory]::Move($pending,$stage)
}
function Get-OldFiles($Path) {
    if (!$Path) { Fail 'Missing legacy --target.' }
    $oldRoot = [IO.Path]::GetFullPath($Path).TrimEnd('\','/')
    foreach ($base in $root,$install) {
        if (($oldRoot+'\').StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase) -or
            ($base+'\').StartsWith($oldRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { Fail 'Overlapping migration paths.' }
    }
    Assert-LocalPath $oldRoot
    $marker = Join-Path $oldRoot '.hello-state'
    Assert-LocalPath $marker
    if ((Read-Text $marker) -cnotmatch '(?m)^schema_version=(1|2|3|target-draft-0\.1)$') { Fail 'Unknown legacy layout.' }
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($oldRoot)
    $mapping = [ordered]@{}
    while ($queue.Count) {
        foreach ($file in [IO.Directory]::EnumerateFileSystemEntries($queue.Dequeue())) {
            Assert-LocalPath $file
            $rel = $file.Substring($oldRoot.Length+1).Replace('\','/')
            if ($rel -match '(^|/)\.hello(-lock|-transaction|-layout-transaction)?(/|$)|[\x00-\x1f]') { Fail 'Unsafe legacy path or active transaction.' }
            if ([IO.Directory]::Exists($file)) { $queue.Enqueue($file); continue }
            $mapping.Add($rel,(Get-FileVersion $file))
        }
    }
    return $mapping
}
function Get-LegacyFields($Path) {
    $meta = @{}
    if ($Path -clike '*.md') {
        try { $body = Read-Text $Path } catch { return $meta }
        if ($body -match '(?s)^---\n(.*?)\n---(?:\n|$)') {
            foreach ($line in $Matches[1].Split("`n")) {
                if ($line -cmatch '^(?:- )?([a-z_]+): *([^\x00-\x1f]+)$') {
                    $name=$Matches[1]; $value=$Matches[2]
                    switch -Regex ($name) {
                        '^((claim|decision|event|source|draft)_)?id$' { $meta.legacy_id=$value }
                        '^status$' { $meta.legacy_status=$value }
                        '^source_refs?$' { $meta.legacy_source=$value }
                        '^allowed_uses?$' { $meta.legacy_scope=$value }
                        '^sensitivity$' { $meta.legacy_sensitivity=$value }
                    }
                }
            }
        }
    }
    return $meta
}
function Invoke-Transfer {
    $mapping = Get-OldFiles $values.target
    $keys=[string[]]@($mapping.Keys)
    [array]::Sort($keys,[StringComparer]::Ordinal)
    $destinations=[ordered]@{}
    $n=0
    foreach ($key in $keys) {
        $n++
        $destinations[$key]=$Archive4+"S-legacy-$n/"+[IO.Path]::GetFileName($key)
    }
    if ($op -ceq 'plan') {
        $reply.mapping=$mapping
        $reply.destinations=$destinations
        return
    }
    if (!$q.mapping -or $mapping.Count -ne @($q.mapping.PSObject.Properties).Count) { Fail 'Review migration plan first.' }
    foreach ($key in $mapping.Keys) {
        if ($mapping[$key] -cne $q.mapping.$key) { Fail 'Legacy data changed.' }
    }
    if ($op -ceq 'rollback') {
        if ($state.profile_version -ne 2 -or $rows.Count -ne $mapping.Count) { Fail 'Cannot rollback after subsequent changes.' }
        foreach ($r in $rows.Values) {
            if (!$r.original -or $mapping[$r.original] -cne $r.hash -or (Get-FileVersion (Get-JournalPath $r.path)) -cne $r.hash) { Fail 'Source mismatch.' }
            [void](Add-Change $r.path '' $null $true)
        }
        $rows.Clear()
        return
    }
    if ($rows.Count -or $state.profile_version -ne 1) { Fail 'Use an isolated new package.' }
    $n=0
    foreach ($key in $keys) {
        $n++; $sid="S-legacy-$n"
        $rel=$destinations[$key]
        $sourcePath=Join-Path $values.target $key
        if ([IO.File]::Exists((Get-JournalPath $rel))) { Fail 'Archive collision.' }
        $hash=Add-Change $rel '' $sourcePath
        if ($hash -cne $mapping[$key]) { Fail 'Legacy data changed during copy.' }
        $meta=Get-LegacyFields $sourcePath
        $rows[$sid]=[PSCustomObject]($meta+@{id=$sid;original=$key;hash=$hash;path=$rel;status='pending';scope='private';sensitivity='high';at=$now})
    }
}
function Get-EntityPath($q,$spec) {
    if ($v5) { return Get-ReaderEntityPath $q }
    $topic=$q.topic
    if ($q.entity.StartsWith('CL-')) {
        $paths=$spec.paths.PSObject.Properties.Name
        if ($topic -cnotmatch '^0[123]-' -or $paths -cnotcontains "$topic/" -or ($paths -cmatch ('^'+[regex]::Escape("$topic/")+'.'))) { Fail 'Invalid topic.' }
    } else {
        $folder=if ($q.entity.StartsWith('E-')) {'02-重要事件'} else {'03-重要决策'}
        if ($topic -cnotmatch "^04-人生经历/$folder/([0-9]{4}|年份待核实)$") { Fail 'Invalid year.' }
    }
    $result="$topic/$($q.entity)-$($q.title).md"
    return $result
}
function Invoke-Journal($Values,$Confirmed,$Interrupt) {
    if (!$Values.root -or !$Values.input) { Fail 'Specify --root and --input.' }
    $install=Split-Path $PSScriptRoot -Parent
    Assert-LocalPath (Join-Path $install '.hello')
    $cfg=Read-LayoutJson (Join-Path $install '.hello/config.json')
    $root=(Resolve-ProfileRoot $Values.root $true).TrimEnd('\','/')
    Assert-ProfileAncestors $root
    if ($cfg.config_version -ne 1 -or $root -ne $cfg.profile_root.Replace('/','\')) { Fail 'Binding mismatch.' }
    $fromSession = $Values.input -ceq ':session-stdin:'
    if ($fromSession) {
        . (Join-Path $PSScriptRoot 'session.ps1')
        [Console]::InputEncoding = $script:SessionEncoding
        $q = [Console]::In.ReadToEnd() | ConvertFrom-Json
        $req = $q.session_request
        if ($q.op -cne 'extract' -or !$q.session_package -or !$req -or $q.medium -cne 'chat' -or
            $q.quality -cne 'personal' -or $q.locator -cne "codex/$($req.sid)/$($req.turn)" -or
            $q.PSObject.Properties['equivalent'] -or $q.excerpt -cne ($q.candidates.evidence -join ' ')) { Fail 'Invalid session envelope.' }
    } else {
        $q=Read-LayoutJson ([IO.Path]::GetFullPath($Values.input))
        if ($q.PSObject.Properties['session_package'] -or $q.PSObject.Properties['session_request']) { Fail 'Use session stage.' }
    }
    Need-Fields $q 'op'
    $op=$q.op
    $read=$op -cin 'resume','preview','context','plan','coverage','asof'
    if (!$read) { Require-Confirmed $Confirmed }
    $version = Get-LayoutVersion $root $null $false
    $v5 = $version -eq 5
    $layout = Get-LayoutPaths $root $version
    $spec = Read-LayoutJson $layout.schema
    $admin = $layout.admin
    $pending = $layout.pending
    if ($v5) {
        Initialize-Reader
        $readerPattern = Get-ReaderPattern $spec
        $changedPages = @{}
        $texts = @{}
        $hydrated = @{}
    }
    $lockDir=Join-Path $root '.hello-lock'
    $stage=Join-Path $lockDir 'stage'
    Enter-ProfileLock $root
    try {
        foreach ($p in $admin,(Split-Path $pending -Parent),$pending) { Assert-LocalPath $p }
        $manifest=Read-LayoutJson (Join-Path $admin 'manifest.json')
        $state=Read-LayoutJson (Join-Path $admin 'state.json')
        foreach ($m in $manifest,$state) {
            if ($m.schema_version -ne $version -or $m.package_id -cne $cfg.package_id -or $m.subject_id -cne $cfg.subject_id) { Fail 'Package mismatch.' }
        }
        if ($op -ceq 'recover') {
            Complete-Journal $false
            $state=Read-LayoutJson (Join-Path $admin 'state.json')
        }
        if (Test-Path -LiteralPath $pending) { Fail 'Interrupted journal; recover first.' }
        [void](Test-LayoutInventory $root $spec $false)
        $reply=@{ok=$true;command='journal';op=$op;profile_version=$state.profile_version;progress_version=$state.progress_version}
        if ($op -ceq 'recover') { return $reply }
        if ($v5) {
            $files = @{}
            $snapshot = Read-LayoutJson (Join-Path $root '_档案管理/系统/索引/files.json')
            foreach ($pair in $snapshot.files.PSObject.Properties) { $files.Add($pair.Name,$pair.Value) }
        }
        $rows=[ordered]@{}
        foreach ($prop in (Read-LayoutJson (Join-Path $root $ReviewFile)).PSObject.Properties) {
            if ($prop.Name -cne $prop.Value.id -or $prop.Name -cnotmatch '^(C|S)-[a-zA-Z0-9_-]+$') { Fail 'Invalid record.' }
            $rows.Add($prop.Name,$prop.Value)
        }
        $id=[string]$q.id
        $r=$rows[$id]
        if ($r -and $r.id -cne $id) { Fail 'Identifier case mismatch.' }
        $active=@{}
        foreach ($entry in $rows.Values) {
            if ($v5 -and ($entry.status -cin 'accepted','historical' -or ($entry.session -and $entry.status -ceq 'active'))) { Read-ReaderText $entry }
            if ($entry.status -ceq 'accepted') { $active.Add($entry.entity,$entry) }
        }
        if ($op -ceq 'asof') { Get-StateOnDay; return $reply }
        if ($op -ceq 'coverage') { Get-InterviewMatrix; return $reply }
        if ($op -ceq 'resume') {
            $reply.focus=[string]$state.focus; $reply.streak=[int]$state.streak
            $reply.checkpoint=($reply.streak -ge 6)
            $reply.pending=@($rows.Values | Where-Object status -ceq pending | ForEach-Object { $_.id })
            $reply.question=[string]$state.question
            return $reply
        }
        if ($op -ceq 'preview') {
            if (!$r -or $r.status -cne 'pending') { Fail 'Not pending.' }
            $reply.review=(Get-FileVersion (Join-Path $root $ReviewFile))+'-'+$id
            if ($r.domain) {
                $reply.support=@($rows.Values | Where-Object { $_.status -ceq 'support' -and $_.parent -ceq $id })
                $reply.conflict=Test-Dispute $r
            }
            $reply.before=$active[[string]$r.entity]; $reply.after=$r
            return $reply
        }
        if ($op -ceq 'context') {
            $item=$active[$id]
            if (!$item -or $item.entity -cne $id -or $item.scope -cne 'context' -or $rows[$item.source].status -cne 'active') { Fail 'Not authorized.' }
            $reply.text=$item.text; $reply.source=$item.source
            return $reply
        }
        $now=Utc-Now
        if ($op -cin 'turn','propose') {
            Need-Fields $q 'text sensitivity scope'
            if ($q.scope -cnotin 'context','private' -or $q.sensitivity -cnotin 'low','medium','high') { Fail 'Invalid permission.' }
        }
        if ($op -ceq 'turn') {
            Need-Fields $q 'session turn question'
            if ($q.PSObject.Properties['focus']) {
                Need-Fields $q 'focus'
                if ($q.focus -cnotmatch '^[a-z-]+$' -or (Read-Text $MatrixTemplate) -cnotmatch ('(?m)^\| '+$q.focus+' \| ')) { Fail 'Unknown focus.' }
            }
            if ($q.session -cnotmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]+$' -or $q.turn -cnotmatch '^T-[0-9]+$') { Fail 'Invalid turn.' }
            $id="S-$($q.session)-$($q.turn)"
            $reply.source=$id
            if ($rows.Contains($id)) {
                if ($v5 -and ($rows[$id].status -cne 'active' -or ($q.subject -and $q.subject -cne $rows[$id].subject) -or $q.prompt -cne $rows[$id].prompt)) { Fail 'Turn conflict.' }
                foreach ($field in 'text','question','sensitivity','scope','focus') {
                    if ([string]$rows[$id].$field -cne [string]$q.$field) { Fail 'Turn conflict.' }
                }
                return $reply
            }
        }
        if (!$read -and ([string]$q.version -cne [string]$state.profile_version -or [string]$q.progress -cne [string]$state.progress_version)) { Fail 'Version conflict.' }
        if ($op -cin 'brief','reflection','revisit') { Get-FollowUp; return $reply }
        $changes=[Collections.Generic.List[string]]::new()
        [void][IO.Directory]::CreateDirectory($stage)
        $invalid=@()
        $reason=''
        $studyOp = $op -cin 'explore','reflect','rule','revise','predict','reveal','assess'
        if ($v5 -and $studyOp) {
            Read-Study
            Set-Study
            Write-Study
        } else {
        switch -CaseSensitive ($op) {
            {$_ -cin 'plan','import','rollback'} {
                Invoke-Transfer
                if ($read) { return $reply }
            }
            {$_ -cin 'original','output'} { if (!$v5) { Fail 'Requires schema 5.' }; Add-ReaderAttachment }
            'refresh' { if (!$v5) { Fail 'Requires schema 5.' }; Get-InterviewMatrix }
            'pause' { Set-InterviewCursor '' 0 '' }
            'mark' { Get-InterviewMatrix }
            'explore' { Write-Exploration }
            'reflect' { Write-Exploration }
            'turn' {
                $path="06-访谈记录/$($q.session.Substring(0,4))/$($q.session)/$($q.turn).md"
                if ($v5) { $path=Get-ReaderTurnPath }
                elseif ([IO.File]::Exists((Get-JournalPath $path))) { Fail 'Turn exists.' }
                $rows[$id]=[PSCustomObject]@{id=$id;path=$path;text=$q.text;focus=[string]$q.focus;question=$q.question;scope=$q.scope;sensitivity=$q.sensitivity;status='active';at=$now}
                if ($v5) {
                    $subject = if ($q.subject) { $q.subject } else { '访谈' }
                    $rows[$id] | Add-Member NoteProperty subject $subject
                    $rows[$id] | Add-Member NoteProperty session $q.session
                    $rows[$id] | Add-Member NoteProperty recorded ([string]($state.profile_version+1))
                    $rows[$id] | Add-Member NoteProperty turn $q.turn
                    if ($q.prompt) { Need-Fields $q 'prompt'; $rows[$id] | Add-Member NoteProperty prompt $q.prompt }
                    $changedPages[$path]=$true
                } else { [void](Add-Change $path "# $id`n`n$($q.text)`n") }
                $count=0
                if ($q.focus) {
                    $count=1
                    if ($q.focus -ceq $state.focus -and $state.streak -lt 6) { $count=[int]$state.streak+1 }
                }
                Set-InterviewCursor ([string]$q.focus) $count $q.question
            }
            'extract' {
                if ($q.session_package -and ($state.package_id -cne $q.session_package -or
                    $state.capture_mode -cnotin 'prompt','auto-stage')) { Fail 'Session permission changed.' }
                Write-Extraction
                if (!$reply.added) {
                    if ($fromSession) { Complete-SessionRequest $q $root 0 }
                    return $reply
                }
            }
            'propose' {
                Need-Fields $q 'id entity topic source title previous occurred'
                $s=$rows[$q.source]
                $levels=@{low=1;medium=2;high=3}
                if (!$s -or $s.id -cne $q.source -or $s.status -cnotin 'active','pending' -or !$s.id.StartsWith('S-') -or
                    ($s.scope -cne 'context' -and $q.scope -ceq 'context') -or $levels[$s.sensitivity] -gt $levels[$q.sensitivity]) { Fail 'Source or permission mismatch.' }
                if (($rows.Contains($id) -and !$r.domain) -or $id -cnotmatch '^C-[a-zA-Z0-9_-]+$' -or $q.entity -cnotmatch '^(CL|D|E)-[a-zA-Z0-9_-]+$' -or
                    $q.title -match '[/\\:*?"<>|]' -or $q.title.Length -gt 60) { Fail 'Invalid identifier or title.' }
                $path=Get-EntityPath $q $spec
                $prior=$active[$q.entity]
                if ($prior) {
                    if ($q.previous -cne $prior.id) { Fail 'Stale correction.' }
                    if ($path -cne $prior.path) { Test-YearCorrection $q }
                } elseif ($q.previous -cne 'new' -or (!$v5 -and [IO.File]::Exists((Get-JournalPath $path))) -or
                    ($rows.Values | Where-Object { $_.entity -eq $q.entity -and $_.status -eq 'withdrawn' })) { Fail 'Identifier in use.' }
                $row=[ordered]@{status='pending';at=$now;path=$path}
                foreach ($k in 'id','entity','source','title','topic','text','previous','scope','sensitivity','occurred') { $row[$k]=$q.$k }
                if ($r.domain) {
                    Test-ExtractionRoute $r
                    foreach ($key in 'domain','type','evidence','locator','related') {
                        if ($r.$key) { $row[$key]=$r.$key }
                    }
                } elseif ($s.medium) { Fail 'Use the extracted candidate ID.' }
                if ($v5) { Set-ReaderFields }
                Set-HistoryProposal
                $rows[$id]=[PSCustomObject]$row
            }
            'skip' {
                if (!$r -or $r.status -cne 'pending') { Fail 'Not pending.' }
                return $reply
            }
            'reject' {
                Need-Fields $q 'reason'
                if (!$r -or $r.status -cne 'pending') { Fail 'Not pending.' }
                $r.status='rejected'; $reason=$q.reason
            }
            'accept' {
                if ($q.review -cne ((Get-FileVersion (Join-Path $root $ReviewFile))+'-'+$id)) { Fail 'Preview this revision first.' }
                if (!$r -or !$r.entity -or $r.status -cne 'pending' -or $r.previous -cne $q.previous) { Fail 'Review required.' }
                if ($r.domain -and (Test-Dispute $r)) { Fail 'Resolve conflict first.' }
                if ($r.path -cne (Get-EntityPath $r $spec)) { Fail 'Topic changed. Review a new proposal.' }
                $prior=$active[$r.entity]
                if ($prior) {
                    if ($prior.id -cne $q.previous) { Fail 'Stale correction.' }
                    if ($r.path -cne $prior.path) {
                        Test-YearCorrection $r
                        if ($v5) { $changedPages[$prior.path]=$true } else { [void](Add-Change $prior.path "# $($r.entity) 年份已更正 · $now`n") }
                    }
                    Close-PreviousState; $invalid+=$prior.entity
                } elseif ($q.previous -cne 'new' -or (!$v5 -and [IO.File]::Exists((Get-JournalPath $r.path))) -or ($v5 -and ($rows.Values | Where-Object { $_.entity -eq $r.entity -and $_.status -eq 'withdrawn' }))) { Fail 'Entity conflict.' }
                $s=$rows[$r.source]
                if ($s.status -cnotin 'active','pending') { Fail 'Source unavailable.' }
                if ($s.status -ceq 'pending') { $s.status='active' }
                $r.status='accepted'
                $r | Add-Member NoteProperty confirmed $now
                $body="# $($r.entity) $($r.title)`n`n$($r.text)`n`n$($r.topic) · $($r.occurred) · $($r.source) · $id`n讲述 $($s.at) · 确认 $now · $($r.sensitivity) · $($r.scope)`n"
                if ($v5) { $changedPages[$r.path]=$true } else { [void](Add-Change $r.path $body) }
            }
            'withdraw' {
                Need-Fields $q 'id reason'
                $reason=$q.reason
                if ($r -and $id.StartsWith('S-') -and $r.status -cin 'active','pending') {
                    $r.status='withdrawn'; $invalid+=$id
                    if ($v5 -and $r.session) { $changedPages[$r.path]=$true }
                } elseif (!$active[$id] -or $active[$id].entity -cne $id) { Fail 'Unknown active record.' }
                foreach ($item in $rows.Values) {
                    if ($item.domain -and $item.source -ceq $id -and $item.status -cin 'pending','support') { $item.status='withdrawn' }
                    if (!$item.entity -or ($item.source -cne $id -and $item.entity -cne $id)) { continue }
                    if ($item.status -ceq 'accepted') {
                        $invalid+=$item.entity
                        if (!$v5) { [void](Add-Change $item.path "# $($item.entity) 已撤回 · $now`n") }
                    }
                    if ($v5 -and $item.status -cin 'accepted','historical') { $changedPages[$item.path]=$true }
                    if ($item.status -cin 'pending','accepted','historical') { $item.status='withdrawn' }
                }
                Set-InterviewCursor '' 0 ''
                if ($id.StartsWith('S-')) { Close-SourceExplorations }
            }
            default { Fail 'Unknown operation.' }
        }
        }
        if ($v5 -and !$studyOp -and $op -cin 'accept','withdraw','refresh') {
            Read-Study
            if ($Study.Count) { Write-Study }
        }
        if ($reason -and $rows[$id]) { $rows[$id] | Add-Member -Force NoteProperty reason $reason }
        if ($op -cin 'accept','withdraw','propose','extract','reject','defer') { Get-InterviewMatrix }
        $outputDir = if ($v5) { '11-应用成果' } else { '08-应用成果' }
        if ($invalid.Count -and [IO.Directory]::Exists((Join-Path $root $outputDir))) {
            foreach ($file in [IO.Directory]::EnumerateFiles((Join-Path $root $outputDir),'说明.md','AllDirectories')) {
                $body=Read-Text $file
                if ($invalid | Where-Object { $body -cmatch ('(?<![a-zA-Z0-9_-])'+[regex]::Escape($_)+'(?![a-zA-Z0-9_-])') }) {
                    [void](Add-Change ($file.Substring($root.Length+1).Replace('\','/')) ("# 已失效 · $now`n"+$body))
                }
            }
        }
        $state.profile_version++
        $reply.profile_version=$state.profile_version; $reply.progress_version=$state.progress_version
        if ($v5) { Write-ReaderViews } else {
        $inbox=@(); $sources=@(); $overview=@(); $timeline=@()
        foreach ($row in $rows.Values) {
            $line="- $($row.id) · $($row.path)"
            if ($row.status -ceq 'pending') {
                if ($row.domain -and $row.text) { $line += ' · ' + $row.text }
                $inbox+=$line
            }
            if ($row.id.StartsWith('S-')) { $sources+="$line · $($row.status) · $($row.scope)" }
            if ($row.status -cin 'accepted','historical' -and $row.origin) {
                $timeline+="$($row.occurred) · $($row.id) · $($row.entity) · $($row.text)"
            }
            if ($row.status -ceq 'accepted') {
                if ($row.entity.StartsWith('CL-')) {
                    $overview+="$line · $($row.text) · 起始 $($row.occurred)"
                } else { $timeline+="$($row.occurred) · $($line.Substring(2))" }
            }
        }
        if ($op -cin 'extract','withdraw','reject','accept') { Write-Checks }
        Set-View $InboxFile $inbox
        Set-View $SourcesFile $sources
        if ($op -cin 'accept','withdraw') {
            Set-View '个人全景档案.md' $overview
            Set-View '人生时间线.md' @($timeline | Sort-Object | ForEach-Object { "- $_" })
            Write-PersonalChanges
        }
        }
        [void](Add-Change $ReviewFile ((Convert-JournalJson $rows)+"`n"))
        $audit = ("- $now · v$($state.profile_version) · $op $id $reason").TrimEnd()
        [void](Add-Change $LogFile ((Read-Text (Join-Path $root $LogFile))+"`n$audit`n"))
        [void](Add-Change $StateFile4 ((Convert-JournalJson $state)+"`n"))
        [IO.File]::WriteAllText((Join-Path $stage 'plan'),"$($cfg.package_id) $($cfg.subject_id)`n"+($changes -join "`n")+"`n",$script:Utf8)
        [void][IO.Directory]::CreateDirectory((Split-Path $pending -Parent))
        if ($fromSession) { Complete-SessionRequest $q $root $reply.added $stage $pending }
        else { [IO.Directory]::Move($stage,$pending) }
        Complete-Journal $Interrupt
        return $reply
    } finally {
        if ([IO.Directory]::Exists($stage)) {
            foreach ($file in [IO.Directory]::GetFiles($stage)) { [IO.File]::Delete($file) }
            [IO.Directory]::Delete($stage)
        }
        Exit-ProfileLock $root
    }
}
