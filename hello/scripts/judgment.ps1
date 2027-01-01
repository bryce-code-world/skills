# Judgments and blind tests are private research, never confirmed profile facts.
function Read-Study {
    $script:StudyFile = '_档案管理/系统/资料包/探索与判断.json'
    $script:Study = [ordered]@{}
    if (!$files.ContainsKey($StudyFile)) { return }
    foreach ($p in (Read-LayoutJson (Get-JournalPath $StudyFile)).PSObject.Properties) {
        if ($p.Name -cnotmatch '^(X|J|P)-[a-zA-Z0-9_-]+$' -or $p.Name -cne $p.Value.id) { Fail 'Invalid study record.' }
        $Study.Add($p.Name,$p.Value)
    }
}

function New-StudyItem($Prefix, $Fields) {
    Need-Fields $q ("id "+$Fields)
    if ($id -cnotmatch ("^"+$Prefix+"-[a-zA-Z0-9_-]+$") -or $Study.Contains($id)) { Fail 'Invalid or reused study ID.' }
    $item = [ordered]@{id=$id;at=$now;status='pending';version=[string]($state.profile_version+1)}
    foreach ($name in $Fields.Split(' ')) { $item[$name]=$q.$name }
    $Study.Add($id,[PSCustomObject]$item)
    return $Study[$id]
}

function Get-StudyItem($Key,$Prefix) {
    $entry = $Study[[string]$Key]
    if (!$entry -or $entry.id -cne $Key -or !$Key.StartsWith($Prefix+'-') -or $entry.status -cin 'stale','denied','stop') { Fail 'Missing or invalid study reference.' }
    return $entry
}

function Get-Observation($Key) {
    $ev = $rows[[string]$Key]
    if (!$ev -or $ev.id -cne $Key -or $ev.entity -cnotmatch '^[ED]-' -or $ev.status -cne 'accepted' -or
        !$ev.occurrence -or $rows[$ev.source].status -cne 'active') { Fail 'Use a confirmed, independently identified event.' }
    return $ev
}

function Set-Study {
    Need-Fields $q 'id'
    switch -CaseSensitive ($op) {
        'explore' {
            $x = New-StudyItem 'X' 'kind left right difference support counter hypothesis'
            if ($x.kind -cnotmatch '^0[3456]$' -or $x.left -ceq $x.right) { Fail 'Invalid comparison.' }
            foreach ($src in $x.left,$x.right) {
                if (!$src.StartsWith('S-') -or $rows[$src].id -cne $src -or $rows[$src].status -cne 'active') { Fail 'Two active sources required.' }
            }
            $reply.path='09-判断与验证/待探索的问题.md'; $reply.decision='pending'
        }
        'reflect' {
            $x = Get-StudyItem $id 'X'
            if ($x.status -cne 'pending' -or $q.decision -cnotin 'denied','unknown','corrected','endorsed') { Fail 'Invalid reflection.' }
            if ($q.decision -ceq 'corrected') { Need-Fields $q 'response'; $x | Add-Member NoteProperty response $q.response }
            $x.status=$q.decision
            $x | Add-Member NoteProperty reviewed $now
            if ($x.status -cne 'endorsed') { Set-InterviewCursor '' 0 '' }
            $reply.path='09-判断与验证/待探索的问题.md'; $reply.decision=$x.status
        }
        'rule' {
            $j = New-StudyItem 'J' 'title exploration first second conditions hypothesis criterion confidence'
            Assert-ReaderTitle $j.title
            $x = Get-StudyItem $j.exploration 'X'
            $a = Get-Observation $j.first
            $b = Get-Observation $j.second
            if ($x.status -cnotin 'corrected','endorsed' -or $a.source -cne $x.left -or $b.source -cne $x.right -or
                $a.occurrence -eq $b.occurrence -or $files.ContainsKey("09-判断与验证/判断/$($j.title).md") -or
                ($Study.Values | Where-Object { $_.id -cne $id -and $_.title -eq $j.title })) { Fail 'Need two independent observations and a reviewed exploration.' }
            $x | Add-Member -Force NoteProperty first $j.first
            $x | Add-Member -Force NoteProperty second $j.second
            if ($q.principle) {
                Need-Fields $q 'principle'
                $statement = $rows[$q.principle]
                if ($statement.id -cne $q.principle -or $statement.status -cne 'accepted' -or $statement.entity -cnotmatch '^CL-') { Fail 'Link a separately confirmed personal statement.' }
                $j | Add-Member NoteProperty principle $q.principle
            }
        }
        'revise' {
            $j = New-StudyItem 'J' 'previous basis reason conditions hypothesis criterion confidence'
            $prev = Get-StudyItem $j.previous 'J'
            $test = Get-StudyItem $j.basis 'P'
            if ($test.rule -cne $prev.id -or $test.quality -cne 'observed' -or $prev.status -ceq 'revised' -or
                ($j.conditions -ceq $prev.conditions -and $j.hypothesis -ceq $prev.hypothesis) -or
                ($Study.Values | Where-Object { $_.rule -ceq $prev.id -and $_.status -ceq 'pending' })) { Fail 'Review results before revising.' }
            $prev.status='revised'
            $j | Add-Member NoteProperty title $prev.title
        }
        'predict' {
            $p = New-StudyItem 'P' 'rule opportunity mode inputs expected baseline'
            $j = Get-StudyItem $p.rule 'J'
            if ($j.status -cnotin 'pending','retain' -or $p.opportunity -cnotmatch '^A-[a-zA-Z0-9_-]+$' -or
                ($rows.Values | Where-Object { $_.occurrence -eq $p.opportunity }) -or
                ($Study.Values | Where-Object { $_.opportunity -eq $p.opportunity -and $_.id -cne $id })) { Fail 'Use an unseen opportunity and current judgment.' }
            if ($j.status -ceq 'retain') { Reset-Judgment $j }
            if ($j.previous) {
                if ($p.mode -cnotin 'repair','preserve') { Fail 'Separate repair from preservation.' }
                Need-Fields $q 'original'
                $p | Add-Member NoteProperty original $q.original
            } elseif ($p.mode -cne 'initial') { Fail 'Invalid initial test.' }
            if ($q.actual -or $q.event -or $q.quality) { Fail 'Record outcomes only after prediction.' }
            $p | Add-Member NoteProperty path "09-判断与验证/检验/$($now.Substring(0,4))/$($j.title)-$id.md"
            if ($files.ContainsKey($p.path)) { Fail 'Test already exists.' }
        }
        'reveal' {
            $p = Get-StudyItem $id 'P'
            if ($p.status -cne 'pending' -or $q.quality -cnotin 'observed','prompted','known','missing','no_chance') { Fail 'Outcome unavailable or already recorded.' }
            if ($q.quality -cin 'observed','prompted' -or $q.event) {
                Need-Fields $q 'event actual'
                $ev = Get-Observation $q.event
                if ($ev.occurrence -cne $p.opportunity -or [int]$rows[$ev.source].recorded -le [int]$p.version) { Fail 'The event must follow the sealed prediction.' }
                if ($q.quality -ceq 'observed' -and (!(Test-HistoryDay $ev.occurred) -or
                    $ev.occurred -lt $p.at.Substring(0,10) -or $ev.occurred -gt $now.Substring(0,10))) {
                    Fail 'A late report of a past event is not a new observation.'
                }
                if ($q.quality -ceq 'observed' -and ($rows.Values | Where-Object {
                    $_.entity -ceq $ev.entity -and [int]$rows[$_.source].recorded -le [int]$p.version
                })) { Fail 'A correction does not create a new opportunity.' }
                $answer = if ($ev.outcome) { $ev.outcome } else { $ev.text }
                if ($q.actual -cne $answer) { Fail 'Outcome differs from the confirmed event.' }
                foreach ($other in $Study.Values) {
                    if (!$other.event) { continue }
                    $seen = $rows[$other.event]
                    if ($seen.entity -ceq $ev.entity -or $seen.source -ceq $ev.source) { Fail 'The event or source has already been used.' }
                }
                $p | Add-Member NoteProperty event $ev.id
                $p | Add-Member NoteProperty actual $q.actual
            }
            $p | Add-Member NoteProperty quality $q.quality
            $p | Add-Member NoteProperty revealed $now
            $p.status='closed'
        }
        'assess' {
            Need-Fields $q 'decision reason'
            $j = Get-StudyItem $id 'J'
            if ($j.status -ceq 'pause' -and $q.decision -ceq 'resume') {
                $j | Add-Member -Force NoteProperty resumed "$now · $($j.conclusion) · $($q.reason)"
                Reset-Judgment $j
                return
            }
            if ($j.status -cne 'pending' -or $q.decision -cnotin 'retain','revise','pause','stop') { Fail 'Invalid judgment disposition.' }
            $tests = @($Study.Values | Where-Object { $_.rule -ceq $id })
            $good = @($tests | Where-Object { $_.status -ceq 'closed' -and $_.quality -ceq 'observed' -and $_.expected -ceq $_.actual })
            if ($q.decision -ceq 'retain') {
                if (!$good.Count -or ($tests | Where-Object { $_.status -ceq 'closed' -and $_.quality -ceq 'observed' -and $_.expected -cne $_.actual }) -or ($tests | Where-Object { $_.status -ceq 'pending' }) -or ($j.previous -and (
                    !($good | Where-Object { $_.mode -ceq 'repair' -and $_.original -cne $_.actual }) -or
                    !($good | Where-Object { $_.mode -ceq 'preserve' -and $_.original -ceq $_.actual })))) { Fail 'Independent tests still needed.' }
            }
            $j.status=$q.decision
            $j | Add-Member NoteProperty conclusion $q.reason
            $j | Add-Member NoteProperty assessed $now
        }
        default { Fail 'Unknown study action.' }
    }
}

function Reset-Judgment($Item) {
    $Item.status='pending'
    $Item.PSObject.Properties.Remove('conclusion')
    $Item.PSObject.Properties.Remove('assessed')
}

function Update-StudyUse {
    # Re-evaluate dependencies every time a fact or source changes, newest versions last.
    foreach ($v in $Study.Values) {
        $stale = $false
        foreach ($src in $v.left,$v.right) {
            if ($src -and $rows[$src].status -cne 'active') { $stale=$true }
        }
        foreach ($key in $v.first,$v.second,$v.principle,$v.event) {
            if ($key -and $rows[$key].status -cne 'accepted') { $stale=$true }
        }
        foreach ($key in $v.exploration,$v.previous,$v.basis,$v.rule) {
            if ($key -and $Study[$key].status -cin 'stale','denied') { $stale=$true }
        }
        if ($stale) {
            $v.status='stale'
            if ($v.rule -and $Study[$v.rule].status -cin 'retain','pause','revise') { Reset-Judgment $Study[$v.rule] }
            foreach ($f in 'support','counter','difference','hypothesis','response','conditions','criterion','confidence','reason','inputs','expected','original','baseline','actual','conclusion','resumed') {
                $v.PSObject.Properties.Remove($f)
            }
        }
    }
}

function Write-Study {
    Update-StudyUse
    $probe='09-判断与验证/待探索的问题.md'
    $queue='09-判断与验证/等待复验.md'
    $labels=@{pending='待核对';denied='本人否定';unknown='本人暂不确定';corrected='本人修正';endorsed='本人认可这一对照';stale='已失效';
        retain='限定使用';revise='需要修订';pause='暂缓';stop='停用';revised='已修订';closed='已揭晓'}
    $modes=@{initial='首次检验';repair='纠正旧错';preserve='保留原有表现'}
    $outcomes=@{observed='独立观察';prompted='受过提示';known='结果已知';no_chance='未出现机会';missing='过程不完整'}
    $notes=@(); $wait=@(); $pages=[ordered]@{}
    foreach ($v in $Study.Values) {
        $code=$v.id
        $status=$labels[$v.status]
        if ($code.StartsWith('X-')) {
            $notes+="## $code · $status"
            if ($v.status -cnotin 'stale','denied') {
                $notes+="差异 · $($v.difference)`n`n依据 · $($v.support)`n`n反例 · $($v.counter)`n`n待验证解释 · $($v.hypothesis)"
                if ($v.response) { $notes+="本人修正 · $($v.response)" }
                $notes+="对照 $($v.left) / $($v.right) · $($v.at)"
            }
            continue
        }
        if ($code.StartsWith('J-')) {
            $page="09-判断与验证/判断/$($v.title).md"
            if (!$pages.Contains($page)) { $pages[$page]=@('以下各版为模型假设，不能代替本人作决定。') }
            $pages[$page]+="## $code · $status · $($v.at)"
            if ($v.status -ceq 'stale') { continue }
            if ($v.principle) {
                $direct=$rows[$v.principle]
                $pages[$page]+="本人表述 · $(Get-ReaderLink $page $direct.path $v.principle)"
            }
            if ($v.first) {
                $pages[$page]+="观察 · $(Get-ReaderLink $page $rows[$v.first].path $v.first) / $(Get-ReaderLink $page $rows[$v.second].path $v.second) · $(Get-ReaderLink $page $probe $v.exploration)"
            } else { $pages[$page]+="从 $($v.previous) 修订 · $($v.reason) · 依据 $(Get-ReaderLink $page $Study[$v.basis].path $v.basis)" }
            $pages[$page]+="适用条件 · $($v.conditions)`n`n模型推断 · $($v.hypothesis)`n`n对照标准 · $($v.criterion) · 把握 $($v.confidence)"
            if ($v.resumed) { $pages[$page]+="暂缓后恢复 · $($v.resumed)" }
            if ($v.conclusion) { $pages[$page]+="评估 · $($v.assessed) · $($v.conclusion)" }
            $tests=@($Study.Values | Where-Object { $_.rule -ceq $code })
            foreach ($t in $tests) { $pages[$page]+="$(Get-ReaderLink $page $t.path $t.id) · $($modes[$t.mode]) · $($labels[$t.status])" }
            if ($v.status -cin 'pending','pause','revise') {
                $scored = @($tests | Where-Object { $_.status -ceq 'closed' -and $_.quality -ceq 'observed' })
                $need = @()
                if ($tests | Where-Object { $_.status -ceq 'pending' }) { $need+='待揭晓' }
                if ($scored | Where-Object { $_.expected -cne $_.actual }) { $need+='有反例待复核' }
                if ($v.previous) {
                    if (!($scored | Where-Object { $_.mode -ceq 'repair' -and $_.expected -ceq $_.actual -and $_.original -cne $_.actual })) { $need+='还需纠正旧错' }
                    if (!($scored | Where-Object { $_.mode -ceq 'preserve' -and $_.expected -ceq $_.actual -and $_.original -ceq $_.actual })) { $need+='还需保留原有表现' }
                } elseif (!$scored.Count) { $need+='等待独立机会' }
                if (!$need.Count) { $need+='等待评估' }
                $wait+="- $(Get-ReaderLink $queue $page $v.title) · $code · $status · $($need -join '、') · $($v.criterion)"
            }
            continue
        }
        $judge=$Study[$v.rule]
        $ruleLink=Get-ReaderLink $v.path "09-判断与验证/判断/$($judge.title).md" $v.rule
        $body=@("判断 $ruleLink · $status")
        if ($v.status -cne 'stale') {
            $body+="## 事先记录 · $($v.at)"
            $body+="$($modes[$v.mode]) · $($v.opportunity) · $($v.inputs)"
            $body+="当前版 · $($v.expected) · 简单猜法 · $($v.baseline)"
            if ($v.original) { $body+="原版 $($judge.previous) · $($v.original)" }
            if ($v.quality) {
                $body+="## 结果 · $($v.revealed) · $($outcomes[$v.quality])"
                if ($v.event) { $body+="实际 · $($v.actual) · $(Get-ReaderLink $v.path $rows[$v.event].path $v.event)" }
                if ($v.quality -ceq 'observed') {
                    foreach ($pair in @(@('当前版',$v.expected),@('原版',$v.original),@('简单猜法',$v.baseline))) {
                        if ($pair[1]) { $body+="$($pair[0]) · $(if ($pair[1] -ceq $v.actual) {'相符'} else {'不符'})" }
                    }
                } else { $body+='本次不计入独立验证。' }
            }
        }
        Set-View $v.path ($body -join "`n`n")
    }
    if ($notes.Count) { Set-View $probe ($notes -join "`n`n") }
    foreach ($page in $pages.Keys) { Set-View $page ($pages[$page] -join "`n`n") }
    if ($pages.Count) {
        if (!$wait.Count) { $wait+='当前没有需要安排的独立复验。' }
        Set-View $queue $wait
    }
    [void](Add-Change $StudyFile ((Convert-JournalJson $Study)+"`n"))
}
