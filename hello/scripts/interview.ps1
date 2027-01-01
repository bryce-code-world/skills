# Journal helpers. Only the matrix holds coverage; the cursor holds conversation pacing.
$MatrixFile = '09-档案管理/01-访谈与回访/主题覆盖矩阵.md'
$MatrixTemplate = Join-Path $PSScriptRoot '../assets/profile-templates/target-package/主题覆盖矩阵.md'

function Get-InterviewMatrix {
    $source=(Read-Text $MatrixTemplate).TrimEnd("`n")
    $body=(Read-Text (Get-JournalPath $MatrixFile)).TrimEnd("`n")
    if ($body -ceq "# 主题覆盖矩阵`n`n主题编号、覆盖状态和最低证据") { $body=$source }
    $expected=$source.Split("`n")
    $lines=$body.Split("`n")
    if ($lines.Count -ne $expected.Count) { Fail 'Unexpected matrix layout. Review before updating.' }
    $states=[ordered]@{}
    $map=@(); $verify=@()
    $ready=$true; $complete=$true; $changed=$false
    for ($i=0;$i -lt $lines.Count;$i++) {
        if (($v5 -and ($expected[$i] -like '| ---*' -or ($expected[$i] -split ' \| ').Count -ne 7)) -or $expected[$i] -cnotmatch '^\| ([a-z][a-z.-]*|O-[0-9]{3}|[0-9]{2}\.[0-9]{2}) \| ') {
            if ($expected[$i] -cne $lines[$i]) { Fail 'Unexpected matrix content.' }
            continue
        }
        $key=$Matches[1]
        $cells=$lines[$i] -split ' \| '
        $ref=$expected[$i] -split ' \| '
        if ($cells.Count -ne 7 -or ($cells[0,1,2,4] -join '|') -cne ($ref[0,1,2,4] -join '|')) { Fail 'Invalid topic mapping.' }
        $status=$cells[3]; $proof=$cells[5]
        $edit=$op -ceq 'mark' -and $key -ceq $id
        if ($edit) {
            Need-Fields $q 'id status'
            $status=$q.status; $proof='—'
            $related=$cells[2] -ceq '领域' -and $state.focus -cin $cells[4].Split(',')
            if ($status -cin 'declined','not_applicable' -and (!$state.focus -or $state.focus -ceq $id -or $related)) {
                Set-InterviewCursor '' 0 ''
            }
            if ($status -cin 'signals_only','partial','confirmed_minimum','deepened','conflicted') {
                Need-Fields $q 'evidence'
                $proof=$q.evidence
            } elseif ($status -cnotin 'declined','not_applicable','unknown') { Fail 'Invalid coverage status.' }
        }
        if ($status -cnotin 'not_started','signals_only','partial','confirmed_minimum','deepened','unknown','conflicted','stale','declined','not_applicable') { Fail 'Unknown coverage status.' }
        $e=$rows[$proof]
        if ($status -cin 'signals_only','partial','confirmed_minimum','deepened','conflicted') {
            $ok=$e -and $e.id -ceq $proof -and ($e.status -ceq 'accepted' -or
                ($status -cnotin 'confirmed_minimum','deepened' -and $e.status -ceq 'active'))
            if (!$ok) {
                if ($edit) { Fail 'Active evidence required.' }
                $status='stale'
            }
        }
        if ($edit -or $cells[3] -cne $status) {
            $cells[3]=$status; $cells[5]=$proof; $cells[6]="$now |"
            $lines[$i]=$cells -join ' | '; $changed=$true
        }
        $states.Add($key,$status)
        $map+="- $key · $($cells[1]) · $status · $proof"
        if ($status -cin 'stale','conflicted','partial','unknown','signals_only' -or
            ($status -ceq 'not_started' -and $cells[2] -ceq '基线必答' -and
                ($op -cne 'revisit' -or $q.trigger -ceq 'first'))) { $verify+=$key }
        if ($status -cnotin 'confirmed_minimum','deepened','not_applicable') {
            $complete=$false
            if ($cells[2] -ceq '基线必答' -and $status -cne 'declined') { $ready=$false }
        }
    }
    if ($states.Count -ne $(if ($v5) { 232 } else { 48 })) { Fail 'Incomplete matrix.' }
    if ($op -ceq 'mark' -and $states.Keys -cnotcontains $id) { Fail 'Unknown topic or domain.' }
    if ($op -ceq 'coverage') {
        $reply.states=$states; $reply.baseline_ready=$ready; $reply.coverage_complete=$complete
    } elseif ($op -ceq 'revisit') {
        $reply.verify=$verify
    } elseif ($v5) {
        $script:ReaderStatus=$states
    } else {
        Set-View '个人信息版图.md' $map
        $todo=@($rows.Values | Where-Object status -ceq pending | ForEach-Object { $_.id })
        $recent=@($rows.Values | Where-Object { $_.status -ceq 'accepted' -and $_.origin } | ForEach-Object { $_.id })
        Set-View '09-档案管理/01-访谈与回访/回访计划.md' @(
            "- 首次及季度复核 · $($verify -join ' ')"
            "- 待确认 · $($todo -join ' ')"
            "- 重大变化 · $($recent -join ' ')")
    }
    if ($changed -and $op -cnotin 'coverage','revisit') { [void](Add-Change $MatrixFile (($lines -join "`n")+"`n")) }
}
function Set-InterviewCursor($Focus,$Count,$PromptText) {
    $state.progress_version++
    $state | Add-Member -Force NoteProperty focus $Focus
    $state | Add-Member -Force NoteProperty streak $Count
    $state | Add-Member -Force NoteProperty question $PromptText
    $reply.streak=$Count; $reply.checkpoint=($Count -ge 6)
    if (!$v5) { Set-View $ProgressFile @("版本 $($state.progress_version) · $id · $Focus $Count","下一问 $PromptText") }
}
function Write-Exploration {
    Need-Fields $q 'id'
    if ($id -cnotmatch '^X-[0-9]{1,16}$') { Fail 'Invalid exploration ID.' }
    $folder=Join-Path $root '07-认知探索'
    $found=@([IO.Directory]::EnumerateFiles($folder,"$id-对照.md",'AllDirectories'))
    if ($op -ceq 'explore') {
        Need-Fields $q 'kind left right difference support counter hypothesis'
        if ($found.Count -or $q.kind -cnotmatch '^0[3456]$' -or $q.left -ceq $q.right) { Fail 'Invalid comparison.' }
        foreach ($ref in $q.left,$q.right) {
            if ($rows[$ref].id -cne $ref -or $rows[$ref].status -cne 'active') { Fail 'Two active sources required.' }
        }
        $dir=@($spec.paths.PSObject.Properties.Name -cmatch "^07-认知探索/$($q.kind)-[^/]+/$")
        if ($dir.Count -ne 1) { Fail 'Unknown exploration directory.' }
        $rel=$dir[0]+"$id-对照.md"
        $body="# $id · 私密探索`n来源 $($q.left) $($q.right)`n`n差异：$($q.difference)`n依据：$($q.support)`n反例：$($q.counter)`n待验证解释：$($q.hypothesis)`n"
        $status='pending'
    } else {
        if ($found.Count -ne 1) { Fail 'Missing or ambiguous exploration.' }
        $rel=$found[0].Substring($root.Length+1).Replace('\','/')
        $body=Read-Text $found[0]
        if ($body -cnotmatch '(?m)^来源 (S-[a-zA-Z0-9_-]+) (S-[a-zA-Z0-9_-]+)$' -or
            $rows[$Matches[1]].status -cne 'active' -or $rows[$Matches[2]].status -cne 'active' -or
            $body -cmatch '(?m)^状态 (denied|stale) ') { Fail 'Inactive exploration.' }
        $status=$q.decision
        if ($status -cnotin 'denied','unknown','corrected','endorsed') { Fail 'Invalid decision.' }
        if ($status -ceq 'corrected') { Need-Fields $q 'response'; $body+="本人修正：$($q.response)`n" }
        if ($status -cne 'endorsed') { Set-InterviewCursor '' 0 '' }
    }
    [void](Add-Change $rel ($body+"状态 $status $now`n"))
    $reply.path=$rel; $reply.decision=$status
}
function Close-SourceExplorations {
    if ($v5) { return }
    foreach ($file in [IO.Directory]::EnumerateFiles((Join-Path $root '07-认知探索'),'X-*-对照.md','AllDirectories')) {
        $body=Read-Text $file
        if ($body -cmatch '(?m)^来源 (S-[a-zA-Z0-9_-]+) (S-[a-zA-Z0-9_-]+)$' -and
            ($id -ceq $Matches[1] -or $id -ceq $Matches[2]) -and $body -cnotmatch '(?m)^状态 (denied|stale) ') {
            [void](Add-Change ($file.Substring($root.Length+1).Replace('\','/')) ($body+"状态 stale $now`n"))
        }
    }
}

function Get-FollowUp {
    if ($op -ceq 'revisit') {
        if ($q.trigger -cnotin 'first','quarterly','major') { Fail 'Invalid trigger.' }
        Get-InterviewMatrix
        $reply.trigger=$q.trigger
        if ($q.PSObject.Properties['since']) {
            if (!(Test-HistoryDay $q.since)) { Fail 'Invalid review date.' }
            $months=switch ($q.trigger) { first {1} quarterly {3} major {0} }
            $reply.due=[datetime]::ParseExact($q.since,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture).AddMonths($months).ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
        }
        $reply.pending=@($rows.Values | Where-Object status -ceq pending | ForEach-Object { $_.id })
        $reply.changes=@($active.Values | Where-Object origin | ForEach-Object { $_.id })
        return
    }
    Need-Fields $q 'id package_id owner audience purpose expires'
    $audience=if ($op -ceq 'brief') { 'local-ai' } else { 'self' }
    $item=$active[$id]
    if ($q.package_id -cne $cfg.package_id -or $q.owner -cne $cfg.subject_id -or $q.audience -cne $audience -or
        !(Test-HistoryDay $q.expires) -or $q.expires -le $now.Substring(0,10) -or !$item -or
        $item.entity -cne $id -or $item.scope -cne 'context' -or $item.sensitivity -cne 'low' -or
        $rows[$item.source].status -cne 'active' -or $rows[$item.source].scope -cne 'context' -or
        ((Test-HistoryDay $item.occurred) -and $item.occurred -gt $now.Substring(0,10))) { Fail 'Not authorized.' }
    foreach ($name in 'id','package_id','owner','audience','purpose','expires') { $reply[$name]=$q.$name }
    foreach ($name in 'text','source','confirmed','occurred') { $reply[$name]=$item.$name }
    $reply.candidate=$item.id
    $reply.generated=$now
    $reply.limit='限本次用途，资料版本或授权变更即失效，禁止转发'
    if ($op -ceq 'reflection' -and $item.origin) {
        $old=$rows[$rows[$item.origin].previous]
        if ($old.status -ceq 'historical' -and $old.scope -ceq 'context' -and $old.sensitivity -ceq 'low' -and
            $rows[$old.source].status -ceq 'active' -and $rows[$old.source].scope -ceq 'context') {
            $reply.before=$old.text; $reply.until=$old.until; $reply.before_source=$old.source
        }
    }
}
