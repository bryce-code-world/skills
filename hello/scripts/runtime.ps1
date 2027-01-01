# Management is confined to a private, single-package test directory.
param([string]$Provider,[string]$PrivateDir,[string]$Action)
$ErrorActionPreference='Stop'
$utf=[Text.UTF8Encoding]::new($false,$true)
$base="$PrivateDir/hello-$Provider"
$fragment="$base/hooks.json"
function Get-Registration {
    $cmd='powershell.exe -NoProfile -File "'+$PSScriptRoot+'\hook.ps1" '+$Provider+' "'+$PrivateDir+'" managed'
    $events=switch ($Provider) {
        codex { 'UserPromptSubmit','Stop','Interrupt' }
        claude { 'UserPromptSubmit','Stop','StopFailure' }
        agy { 'PreInvocation','Stop' }
    }
    $hooks=[ordered]@{}
    foreach ($event in $events) { $hooks[$event]=@(@{hooks=@([ordered]@{type='command';command=$cmd})}) }
    return (@{hooks=$hooks} | ConvertTo-Json -Depth 9 -Compress)
}
function Test-Registration {
    return ([IO.File]::Exists($fragment) -and [IO.File]::ReadAllText($fragment).Equals((Get-Registration)))
}
function Test-Lease {
    if (![IO.File]::Exists("$base/expires")) { return $false }
    $end=[IO.File]::ReadAllText("$base/expires").Trim()
    return ($end -match '^[0-9]{1,12}$' -and [long]$end -gt (Get-Epoch))
}
function Remove-Expired {
    if ([IO.File]::Exists("$base/expires") -and !(Test-Lease)) {
        Stop-Queue 'expired'
        [IO.File]::Delete("$PrivateDir/approved.txt")
    }
}
function Test-Running {
    return ((Test-Lease) -and (Test-Registration) -and [IO.File]::Exists("$base/enabled"))
}
function Set-Gap($path,$reason) {
    if (![IO.File]::Exists($path)) { return }
    $target=[IO.Path]::ChangeExtension($path,'gap')
    if ($path.EndsWith('.active')) { $target="$path.$([guid]::NewGuid()).gap" }
    [IO.File]::Move($path,$target)
    [IO.File]::WriteAllText("$base/failure",$reason)
}
function Get-Jobs($pattern) {
    if ([IO.Directory]::Exists($base)) { Get-ChildItem -LiteralPath $base -File -Filter $pattern }
}
function Stop-Queue($reason) {
    [IO.File]::Delete("$base/enabled")
    foreach ($f in (Get-Jobs '*')) {
        if ($f.Extension -in '.active','.ready') { Set-Gap $f.FullName $reason }
    }
}
function Get-Epoch { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Read-Policy { [IO.File]::ReadAllText("$PrivateDir/grant.json",$utf) | ConvertFrom-Json }
function Test-LocalBinding {
    try {
        $g=Read-Policy
        $cfg=[IO.File]::ReadAllText("$PSScriptRoot/../.hello/config.json",$utf) | ConvertFrom-Json
        return ($g.package_id -and $g.subject_id -and $g.package_id -ceq $cfg.package_id -and
            $g.subject_id -ceq $cfg.subject_id -and $g.root -ceq $cfg.profile_root -and
            $g.transport -ceq 'local-isolated' -and $g.host -ceq $Provider -and
            $g.state -ceq 'enabled' -and $g.origin -ceq 'personal' -and $g.excluded -ceq 'no' -and
            [IO.File]::Exists("$PrivateDir/approved.txt") -and ![IO.File]::Exists("$base/closed"))
    } catch { return $false }
}
function Get-Report {
    $reason=''
    if ([IO.File]::Exists("$base/failure")) { $reason=[IO.File]::ReadAllText("$base/failure") }
    $pending=$null
    try {
        $g=Read-Policy
        $cfg=[IO.File]::ReadAllText("$PSScriptRoot/../.hello/config.json")|ConvertFrom-Json
        if ($g.package_id -ceq $cfg.package_id -and $g.subject_id -ceq $cfg.subject_id -and $g.root -ceq $cfg.profile_root -and
            $g.state -ceq 'enabled' -and $g.excluded -ceq 'no' -and (Test-Running)) {
            $admin=if ([IO.Directory]::Exists("$($g.root)/_档案管理")) {
                if ([IO.Directory]::Exists("$($g.root)/09-档案管理") -or [IO.Directory]::Exists("$($g.root)/_档案管理/系统/版本与恢复/事务/pending")) { throw 'Unavailable profile.' }
                '_档案管理/系统/资料包'
            } else { '09-档案管理/02-审核与核实' }
            $index=[IO.File]::ReadAllText("$($g.root)/$admin/候选处置索引.json")|ConvertFrom-Json
            $pending=@($index.PSObject.Properties | Where-Object { $_.Value.status -ceq 'pending' }).Count
        }
    } catch {}
    $last=@(Get-Jobs '*.done' | Sort-Object LastWriteTimeUtc -Descending)
    $success=if ($last.Count) { $last[0].LastWriteTimeUtc.ToString('o') } else { '' }
    $trigger=if ([IO.File]::Exists("$base/trigger")) { [IO.File]::GetLastWriteTimeUtc("$base/trigger").ToString('o') } else { '' }
    [Console]::WriteLine((@{host=$Provider;registered=(Test-Registration);enabled=(Test-Running);trust='unknown'
        attempts=@(Get-Jobs '*.attempt').Count;backlog=@(Get-Jobs '*.ready').Count;waiting=@(Get-Jobs '*.active').Count
        gaps=@(Get-Jobs '*.gap').Count;success=$last.Count;failure=$reason;last_success=[string]$success;last_trigger=[string]$trigger
        pending=$pending;unobserved='unknown'} | ConvertTo-Json -Compress))
}
function Invoke-Drain {
    try { $lock=[IO.File]::Open("$base/worker.lock",'OpenOrCreate','Write','None') } catch { return }
    try {
        foreach ($f in (Get-Jobs '*.active')) {
            if ($f.LastWriteTimeUtc -lt [datetime]::UtcNow.AddMinutes(-5)) { Set-Gap $f.FullName 'missing_stop' }
        }
        foreach ($job in (Get-Jobs '*.ready' | Sort-Object LastWriteTimeUtc)) {
            if (!(Test-Running)) { break }
            if ($job.BaseName -cnotmatch '^([a-zA-Z0-9_-]+)\.([a-zA-Z0-9_-]+)$') { continue }
            $sid=$Matches[1]; $turn=$Matches[2]
            $work="$base/$sid.$turn"
            if ([IO.Directory]::Exists($work)) {
                if ((Get-Item -LiteralPath $work -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    Set-Gap $job.FullName 'interrupted'; continue
                }
                [IO.File]::Delete("$work/request.json")
            }
            $reason='interrupted'
            foreach ($i in 1,2) {
                if (![IO.File]::Exists($job.FullName)) { break }
                $attempt="$base/$sid.$turn.$i.attempt"
                if ([IO.File]::Exists($attempt)) { continue }
                if (@(Get-Jobs '*.attempt').Count -ge 32) { $reason='quota'; break }
                [IO.File]::WriteAllText($attempt,'')
                & "$PSHOME/powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot/hook.ps1" $Provider $PrivateDir worker $sid $turn *> $null
                $code=$LASTEXITCODE
                if (!$code) {
                    if ([IO.File]::Exists($job.FullName)) { [IO.File]::Move($job.FullName,"$base/$sid.$turn.done");[IO.File]::SetLastWriteTimeUtc("$base/$sid.$turn.done",[datetime]::UtcNow) }
                    break
                }
                $reason=switch ($code) { 75 {'transient'} 124 {'timeout'} 65 {'invalid_output'} default {'authorization_or_source'} }
                if ($code -notin 75,124 -or $i -eq 2) { break }
                Start-Sleep -Seconds 1
            }
            Set-Gap $job.FullName $reason
        }
    } finally { $lock.Dispose() }
}
if ($MyInvocation.InvocationName -eq '.') { return }
if ($Provider -cnotin 'codex','agy','claude' -or ![IO.Path]::IsPathRooted($PrivateDir)) { exit 2 }
if ($Action -ceq 'register') {
    if (!(Test-LocalBinding) -or $PrivateDir -match '[%!"&]' -or $PSScriptRoot -match '[%!"&]') { exit 2 }
    [void][IO.Directory]::CreateDirectory($base)
    if ([IO.File]::Exists($fragment) -and !(Test-Registration)) { exit 2 }
    [IO.File]::WriteAllText($fragment,(Get-Registration),$utf)
    if (!(Test-Lease)) {
        if ([IO.File]::Exists("$base/expires")) { Remove-Expired; exit 2 }
        [IO.File]::WriteAllText("$base/expires",[string]((Get-Epoch)+3600))
    }
    if (!(Test-Running)) { [IO.File]::WriteAllText("$base/enabled",[guid]::NewGuid().ToString()) }
}
if ([IO.Directory]::Exists($base)) {
    Remove-Expired
    if ((Test-Running) -and !(Test-LocalBinding)) { Stop-Queue 'authorization_or_source' }
    switch ($Action) {
        close {
            if (![IO.File]::Exists("$base/expires")) { exit 2 }
            Stop-Queue 'closed'
            [IO.File]::WriteAllText("$base/closed",'')
            [IO.File]::Delete("$PrivateDir/approved.txt")
        }
        pause { Stop-Queue 'paused' }
        resume { if ((Test-LocalBinding) -and (Test-Lease) -and (Test-Registration) -and !(Test-Running)) { [IO.File]::WriteAllText("$base/enabled",[guid]::NewGuid().ToString()) } }
        drain { Invoke-Drain }
        unregister {
            if (![IO.File]::Exists("$base/expires")) { exit 2 }
            Stop-Queue 'unregistered'
            if (Test-Registration) { [IO.File]::Delete($fragment) }
            [IO.File]::Delete("$PrivateDir/approved.txt")
        }
    }
}
Get-Report
