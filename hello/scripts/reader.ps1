# Schema 5. Keep the text in Markdown. Only the records describe ownership and use.
function Initialize-Reader {
    $script:ReviewFile = '_档案管理/系统/资料包/候选处置索引.json'
    $script:StateFile4 = '_档案管理/系统/资料包/state.json'
    $script:MatrixFile = '_档案管理/信息版图.md'
    $script:MatrixTemplate = Join-Path $install 'assets/reader/_档案管理/信息版图.md'
    $script:InboxFile = '_档案管理/待确认.md'
    $script:ProgressFile = '_档案管理/访谈与回访.md'
    $script:ChecksFile = '_档案管理/未知与冲突.md'
    $script:SourcesFile = '10-原件与访谈/资料索引.md'
    $script:LogFile = '_档案管理/变更记录.md'
    $script:Archive4 = '10-原件与访谈/原件/旧包/年份待核实/'
}

function Assert-ReaderTitle([string]$Title) {
    if (!$Title.Trim() -or $Title -match '[\x00-\x1f\x7f/\\:*?"<>|#\[\]()%]|^[ .]|[ .]$' -or $Title.Length -gt 60) { Fail 'Use a short, plain title.' }
    Assert-ReaderName ($Title+'.md')
}

function Get-ReaderTopic($Topic) {
    if ($Topic -cmatch '^04-人生经历/0[23]-重要(事件|决策)/([0-9]{4}|年份待核实)$') { return 'event' }
    # A legacy claim may describe an experience or a preference. It has no verified event or rule identity.
    if ($spec.legacy_claims.PSObject.Properties.Name -ccontains $Topic) { return $spec.legacy_claims.$Topic }
    if ($spec.legacy.PSObject.Properties.Name -ccontains $Topic) { return $spec.legacy.$Topic.Split('+')[0] }
    return $Topic
}

function Test-ReaderDomain($Topic,$Domain) {
    if ($Topic.Contains('/')) { return ($Topic.Split('/')[0].Substring(0,2)+'.'+$Topic.Split('/')[1].Substring(0,2)) -ceq $Domain }
    foreach ($prop in $spec.legacy.PSObject.Properties) {
        $parts=$prop.Name.Split('/')
        if (($parts[0].Substring(0,2)+'.'+$parts[1].Substring(0,2)) -ceq $Domain -and $Topic -cin $prop.Value.Split('+')) { return $true }
    }
    return $false
}

function Get-ReaderEntityPath($Entry) {
    $topic = Get-ReaderTopic $Entry.topic
    $title = $Entry.title
    Assert-ReaderTitle $title
    if ($spec.topics.PSObject.Properties.Name -cnotcontains $topic -or
        (($Entry.entity -cmatch '^[ED]-') -ne ($topic -ceq 'event'))) { Fail 'Invalid topic or record type.' }
    $day = [string]$Entry.occurred
    $year = if ($day -cmatch '^[0-9]{4}($|-)') { $day.Substring(0,4) } else { '年份待核实' }
    $path = $spec.topics.$topic
    if ($topic -ceq 'promise') {
        if ($Entry.previous -cne 'new') {
            $before = $rows[$Entry.previous]
            if ($before.entity -cne $Entry.entity -or $before.topic -cne 'promise') { Fail 'Different commitment.' }
            return $before.path
        }
        return $path.Replace('<建立年>',$year)
    }
    if ($topic -ceq 'event') {
        $date = if (Test-HistoryDay $day) { $day } elseif ($year -eq '年份待核实') { '日期待核实' } else { $year }
        return $path.Replace('<年>',$year).Replace('<日期>',$date).Replace('<事件>',$title)
    }
    if ($topic -ceq 'daily') {
        if (!(Test-HistoryDay $day)) { Fail 'A daily record needs a date.' }
        return $path.Replace('<年月>',$day.Substring(0,7))
    }
    return [regex]::Replace($path,'<[^>]+>',{ $title })
}

function Set-ReaderFields {
    $topic = Get-ReaderTopic $q.topic
    if ($topic -ceq 'promise' -or $q.phase) {
        if ($topic -cnotin 'promise','project','goal' -or $q.phase -cnotin 'waiting','promised','doing','blocked','done','cancelled') { Fail 'Invalid action phase.' }
        $row.phase = $q.phase
        if ($q.due) {
            if (!(Test-HistoryDay $q.due)) { Fail 'Invalid due date.' }
            $row.due = $q.due
        }
    }
    if ($q.PSObject.Properties['speaker']) {
        Need-Fields $q 'speaker'
        $row.speaker = $q.speaker
    }
    if ($q.PSObject.Properties['occurrence']) {
        if ($topic -cne 'event' -or $q.occurrence -cnotmatch '^A-[a-zA-Z0-9_-]+$') { Fail 'Invalid occurrence.' }
        if ($prior -and $prior.occurrence -and $q.occurrence -cne $prior.occurrence) { Fail 'Cannot change the occurrence of a known event.' }
        $row.occurrence = $q.occurrence
    } elseif ($prior -and $prior.occurrence) { $row.occurrence=$prior.occurrence }
    if ($q.PSObject.Properties['outcome']) {
        Need-Fields $q 'outcome'
        if (!$row.occurrence -or !$q.text.Contains($q.outcome)) { Fail 'The outcome must be part of the event.' }
        $row.outcome=$q.outcome
    }
}

function Get-ReaderTurnPath {
    $title = if ($q.subject) { $q.subject } else { '访谈' }
    Assert-ReaderTitle $title
    foreach ($old in $rows.Values) {
        if ($old.id.StartsWith("S-$($q.session)-T-")) {
            if ($q.subject -and $old.subject -cne $q.subject) { Fail 'Session subject changed.' }
            return $old.path
        }
    }
    $file = "10-原件与访谈/访谈/$($q.session.Substring(0,4))/$($q.session.Substring(0,10))-$title.md"
    if ($files.ContainsKey($file)) { $file=$file.Substring(0,$file.Length-3)+'-'+$q.session.Split('-')[-1]+'.md' }
    if ($files.ContainsKey($file)) { Fail 'Interview already exists.' }
    return $file
}

function Read-ReaderText($Entry) {
    $key = $Entry.id
    $rel = $Entry.path
    if (!$files.ContainsKey($rel)) { Fail 'Missing record file.' }
    if (!$texts.ContainsKey($rel)) { $texts[$rel] = Read-Text (Get-JournalPath $rel) }
    $matchesFound = [regex]::Matches($texts[$rel],"(?m)^<!-- hello:entry $key -->`n([^`n]+)`n")
    if ($matchesFound.Count -ne 1) { Fail "Missing or ambiguous record $key." }
    $hydrated[$key]=$true
    $Entry | Add-Member -Force NoteProperty text $matchesFound[0].Groups[1].Value
}

function Get-ReaderLink([string]$From,[string]$To,[string]$Label) {
    $parts = $From.Split('/')
    $dest = $To.Split('/')
    $i=0
    while ($i -lt $parts.Count-1 -and $i -lt $dest.Count-1 -and $parts[$i] -ceq $dest[$i]) { $i++ }
    $href = ('../' * ($parts.Count-1-$i)) + ($dest[$i..($dest.Count-1)] -join '/')
    $href = $href.Replace('%','%25').Replace(' ','%20').Replace('(','%28').Replace(')','%29').Replace('#','%23').Replace('[','%5B').Replace(']','%5D')
    return "[$($Label.Replace('[','【').Replace(']','】'))]($href)"
}

function Get-ReaderPage($Rel) {
    if ($files.ContainsKey($Rel)) { return Read-Text (Get-JournalPath $Rel) }
    return "# $([IO.Path]::GetFileNameWithoutExtension($Rel))`n`n$(Get-ReaderLink $Rel '首页.md' '返回首页')`n"
}

function Write-ReaderEntries {
    foreach ($rel in $changedPages.Keys) {
        $lines = @()
        foreach ($entry in $rows.Values) {
            if ($entry.path -cne $rel) { continue }
            $key = $entry.id
            if ($key.StartsWith('S-') -and $entry.session) {
                $lines += "## $($entry.turn) · $($entry.session)"
                if ($entry.status -ceq 'withdrawn') {
                    $lines += "已停止使用 · $key"
                    continue
                }
                if ($entry.prompt) { $lines += "提问 · $($entry.prompt)" }
                $lines += "<!-- hello:entry $key -->`n$($entry.text)"
                $lines += "本人记录 · $($entry.at) · $($entry.scope) · $($entry.sensitivity) · $key"
                continue
            }
            if (!$entry.entity -or $entry.status -cnotin 'accepted','historical') { continue }
            $source = $rows[$entry.source]
            $origin = if (!$source.medium -and $files.ContainsKey($source.path)) { Get-ReaderLink $rel $source.path $entry.source } else { $entry.source }
            $lines += "## $($entry.title)"
            $lines += "<!-- hello:entry $key -->`n$($entry.text)"
            $when = $entry.occurred
            if ($entry.until) { $when += " 至 $($entry.until) 前" }
            $kindName = $kinds[[string]$entry.kind]
            $by = if ($entry.speaker) { $entry.speaker } else { '见来源' }
            $lines += "$kindName · $when · 讲述人 $by · 依据 $origin"
            if ($entry.occurrence) {
                $lines += "机会 $($entry.occurrence)$(if ($entry.outcome) {' · 核对结果 '+$entry.outcome})"
            }
            if ($entry.phase) { $lines += "$($phases[$entry.phase]) · 期限 $(if ($entry.due) {$entry.due} else {'未定'})" }
            if ($entry.cause) { $lines += "变化依据 · $($entry.cause)" }
            $lines += "记录 $($entry.at) · 确认 $($entry.confirmed) · $($entry.scope) · $($entry.sensitivity) · $($entry.entity) · $key"
        }
        if (!$lines.Count) { $lines += "相关条目已更正或撤回 · $now" }
        Set-View $rel ($lines -join "`n`n")
    }
}

function Add-ReaderAttachment {
    Need-Fields $q 'name sha256'
    Assert-ReaderTitle $q.name
    if (!$Values.target -or $q.sha256 -cnotmatch '^[0-9a-f]{64}$') { Fail 'Select and verify a local file.' }
    $source = [IO.Path]::GetFullPath($Values.target)
    Assert-ProfileAncestors $source
    if (![IO.File]::Exists($source) -or $source.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or
        $source.StartsWith($install+'\',[StringComparison]::OrdinalIgnoreCase) -or
        $source -eq [IO.Path]::GetFullPath($Values.input) -or
        [IO.Path]::GetExtension($source) -ine [IO.Path]::GetExtension($q.name) -or
        (Get-FileVersion $source) -cne $q.sha256) { Fail 'Review the file, type, and location first.' }
    if ($op -ceq 'original') {
        Need-Fields $q 'category year'
        Assert-ReaderTitle $q.category
        if ($q.year -cnotmatch '^([0-9]{4}|年份待核实)$' -or
            ($rows.Values | Where-Object { $_.hash -ceq $q.sha256 })) { Fail 'Invalid year or previously registered source.' }
        $rel = "10-原件与访谈/原件/$($q.category)/$($q.year)/$($q.name)"
        $sid = "S-file-$($state.profile_version)"
        if ($rows.Contains($sid)) { Fail 'Source already used.' }
        $rows.Add($sid,[PSCustomObject]@{id=$sid;at=$now;path=$rel;hash=$q.sha256;original=$q.name;status='active';sensitivity='high';scope='private';recorded=[string]($state.profile_version+1)})
        $reply.source=$sid
    } else {
        Need-Fields $q 'purpose edition audience evidence feedback'
        Assert-ReaderTitle $q.purpose
        Assert-ReaderTitle $q.edition
        $base = "11-应用成果/$($q.purpose)/$($q.edition)"
        if ($q.audience -cne 'self' -or $q.name -eq '说明.md' -or $q.evidence -cnotmatch '^C-[a-zA-Z0-9_-]+( C-[a-zA-Z0-9_-]+)*$' -or
            [IO.Directory]::Exists((Join-Path $root $base))) { Fail 'Use a new private output version and confirmed references.' }
        $rel = "$base/$($q.name)"
        $note = "$base/说明.md"
        $links = @()
        foreach ($key in $q.evidence.Split(' ')) {
            $ref = $rows[$key]
            if ($ref.id -cne $key -or $ref.status -cne 'accepted' -or $rows[$ref.source].status -cne 'active') { Fail 'An output needs current authorized evidence.' }
            $links += "- $(Get-ReaderLink $note $ref.path $key) · $($ref.entity) · $($ref.source)"
        }
        $body = @("# $($q.purpose) · $($q.edition)",(Get-ReaderLink $note '首页.md' '返回首页'),"仅供本人 · 登记时有效 · $now · 档案 v$($state.profile_version)",(Get-ReaderLink $note $rel $q.name),'## 使用依据',($links -join "`n"),"## 本人反馈","$($q.feedback)","依据更正、撤回或超出使用范围时停用。外部副本须另行检查。")
        [void](Add-Change $note (($body -join "`n`n")+"`n"))
    }
    if ($files.ContainsKey($rel) -or (Add-Change $rel '' $source) -cne $q.sha256) { Fail 'File changed or destination already used.' }
    $reply.path=$rel
}

function Write-ReaderViews {
    $phases=@{waiting='待答复';promised='已约定';doing='进行中';blocked='受阻';done='已完成';cancelled='已取消'}
    $kinds=@{baseline='初次记录';correction='更正';supplement='补录';cognition='认知变化';reality='现实变化'}
    Write-ReaderEntries
    $todo = @(); $clues = @(); $pendingSources = @(); $sources = @(); $timeline = @(); $deltas = @(); $tasks = @()
    $when = $now.Substring(0,10)
    $lines = '07-经历与变化/人生时间线.md'
    $delta = '07-经历与变化/变化记录.md'
    $open = '08-目标与约定/进行中.md'
    $dates = @{}
    $permissions = @("当前采集模式 · $($state.capture_mode)","仅列已登记的使用范围。private 仅供本人核对，context 还须条目已确认且来源有效。其他使用另行授权。","")
    $scopes = @{private='本人核对';context='可按授权用于上下文'}
    $states = @{pending='待核对';active='有效来源';accepted='已确认';historical='历史';superseded='已更正';withdrawn='已撤回';rejected='已拒绝';support='补充依据'}
    foreach ($entry in $rows.Values) {
        $key = $entry.id
        $rel = [string]$entry.path
        if ($entry.scope -and $entry.status -cne 'pending') {
            $access = if ($entry.status -cin 'active','accepted') { $scopes[$entry.scope] } else { '不可作为当前依据' }
            $stageLabel = if ($states[$entry.status]) { $states[$entry.status] } else { $entry.status }
            $permissions += "- $key · $stageLabel · $access · $($entry.at)"
        }
        if ($entry.status -ceq 'pending') {
            $note = if ($entry.domain) { "领域 $($entry.domain)" } elseif ($entry.entity) { $entry.entity } else { '来源' }
            if ($key.StartsWith('S-')) {
                $ref = if (!$entry.medium -and $files.ContainsKey($rel)) { Get-ReaderLink $InboxFile $rel ([IO.Path]::GetFileName($rel)) } else { '待核来源' }
                $pendingSources += "- $ref · $key · $($entry.at)"
            } else {
                $title = ([string]$entry.title).Replace('[','【').Replace(']','】').Replace('<','＜').Replace('>','＞')
                $line = "- $title · $key · $note · $($entry.source) · $($entry.at)"
                if ($entry.domain -and $entry.text) {
                    $excerpt = $entry.text.Replace('[','【').Replace(']','】').Replace('<','＜').Replace('>','＞')
                    $line += "`n  > $excerpt"
                }
                if ($entry.type -ceq 'clue') { $clues += $line } else { $todo += $line }
            }
        }
        if ($key.StartsWith('S-')) {
            $label = if (!$entry.medium -and $entry.status -cne 'withdrawn' -and ($files.ContainsKey($rel) -or $changedPages.ContainsKey($rel) -or $reply.path -ceq $rel)) { Get-ReaderLink $SourcesFile $rel $key } else { $key }
            $sources += "- $label · $($entry.at) · $($entry.status) · $($entry.scope)"
        }
        if ($entry.status -cnotin 'accepted','historical') { continue }
        $topic = Get-ReaderTopic $entry.topic
        if ($topic -cin 'event','career','stage','education','project','work','review' -or $entry.origin) {
            $timeline += "- $($entry.occurred) · $(Get-ReaderLink $lines $rel $entry.title) · $($entry.entity)"
        }
        if ($entry.kind -and $entry.kind -cne 'baseline') {
            $deltas += "- $($entry.occurred) · $($kinds[$entry.kind]) · $(Get-ReaderLink $delta $rel $entry.title) · 记录 $($entry.at) · $key"
        }
        if ($entry.status -ceq 'accepted' -and $entry.phase -cin 'waiting','promised','doing','blocked') {
            if ($entry.due) { $dates[$entry.due]++ }
            $tasks += $entry
        }
    }
    Set-View '_档案管理/授权与撤回.md' $permissions
    if ($tasks.Count -or $files.ContainsKey($open)) {
        $list = @("更新于 $when。以下按本次更新时的期限汇总。")
        foreach ($task in $tasks | Sort-Object phase,due) {
            $alert = ''
            if ($task.due) {
                if ($task.due -lt $when) { $alert += ' · 已逾期' }
                if ($dates[$task.due] -gt 1) { $alert += ' · 同日多项，请核对' }
            }
            $list += "- $($phases[$task.phase]) · $(Get-ReaderLink $open $task.path $task.title) · $($task.due)$alert · $($task.entity)"
        }
        Set-View $open $list
    }
    # Existing handwritten events may already appear in the author's chronology.
    $intro = if ($files.ContainsKey($lines)) { ((Get-ReaderPage $lines) -split '(?m)^<!-- hello:journal -->',2)[0] } else { '' }
    foreach ($rel in $files.Keys) {
        if ($rel -cnotmatch '^07-经历与变化/事件/.+\.md$' -or $changedPages.ContainsKey($rel)) { continue }
        $link = Get-ReaderLink $lines $rel ([IO.Path]::GetFileNameWithoutExtension($rel))
        if (!$intro.Contains($link.Substring($link.LastIndexOf(']('))) -and !(Get-ReaderPage $rel).Contains('<!-- hello:journal -->')) {
            $timeline += "- $($rel.Split('/')[2]) · $link · 手工记录"
        }
    }
    if ($timeline.Count -or $files.ContainsKey($lines)) { Set-View $lines @($timeline | Sort-Object) }
    if ($deltas.Count -or $files.ContainsKey($delta)) { Set-View $delta @($deltas | Sort-Object -Descending) }
    $pendingTotal=$todo.Count+$clues.Count+$pendingSources.Count
    if ($pendingTotal -or $files.ContainsKey($InboxFile)) {
        $head=@("按编号预览后再决定。线索需要补充证据，跳过的项目继续保留。`n","[候选表述](#候选表述) $($todo.Count) 项　[线索](#线索) $($clues.Count) 项　[待核来源](#待核来源) $($pendingSources.Count) 项`n","## 候选表述`n")
        Set-View $InboxFile ($head + $todo + @("`n## 线索`n") + $clues + @("`n## 待核来源`n") + $pendingSources)
    }
    if ($sources.Count -or $files.ContainsKey($SourcesFile)) { Set-View $SourcesFile $sources }
    if ($state.question -or $state.focus -or $files.ContainsKey($ProgressFile) -or $op -cin 'turn','pause','mark') {
        $focusLabel = if ($state.focus) { $state.focus } else { '暂无指定主题' }
        $promptLabel = if ($state.question) { $state.question } else { '尚未安排' }
        Set-View $ProgressFile @("访谈版本 $($state.progress_version) · $focusLabel · 连续 $([int]$state.streak) 轮","下一问 · $promptLabel","需复核的范围见[信息版图](信息版图.md)。")
    }
    if ($op -cin 'extract','withdraw','reject','accept','mark','refresh','propose') { Write-Checks }
    $seen = @{}
    foreach ($path in $files.Keys) { $seen[$path]=$true }
    foreach ($change in $changes) { $seen[$change.Split("`t")[2]]=$true }
    $front = @("更新于 $when · 待核对 $($todo.Count) 条表述、$($clues.Count) 条线索、$($pendingSources.Count) 份来源 · 已登记未结事项 $($tasks.Count) 项","")
    if ($seen['07-经历与变化/回顾/迁移前的个人全景.md']) {
        $front += "[从原来的个人全景读起](07-经历与变化/回顾/迁移前的个人全景.md)　[按时间回看](07-经历与变化/人生时间线.md)`n"
    }
    foreach ($name in $open,$delta,$InboxFile,$ChecksFile,$ProgressFile,'09-判断与验证/等待复验.md') {
        if ($seen[$name]) { $front += "- $(Get-ReaderLink '首页.md' $name ([IO.Path]::GetFileNameWithoutExtension($name)))" }
    }
    foreach ($group in ($seen.Keys | Where-Object { $_ -cmatch '^(0[1-9]|1[01])-.+\.(md|csv)$' -and $_ -cnotmatch '^(10-.+/(原件|访谈)/|11-.+/(?!说明\.md$)[^/]+$)' -and $_ -cnotin $delta,$open,'09-判断与验证/等待复验.md' } | Sort-Object | Group-Object { $_.Split('/')[0] })) {
        $heading = "`n## $($group.Name)`n"
        $block = @()
        foreach ($path in $group.Group) {
            if ($path -cmatch '^07-.+/事件/' -and $seen[$lines]) { continue }
            if ($path -cmatch '^09-.+/检验/' -and $seen['09-判断与验证/等待复验.md']) { continue }
            $label = if ($path -like '11-*') { ($path.Split('/')[1..2] -join ' · ') } else { [IO.Path]::GetFileNameWithoutExtension($path) }
            $block += Get-ReaderLink '首页.md' $path $label
        }
        if ($block.Count) { $front += $heading; $front += ($block -join '　') }
    }
    Set-View '首页.md' $front
    foreach ($entry in $rows.Values) {
        if ($hydrated[$entry.id] -or $entry.status -cin 'accepted','historical' -or ($entry.session -and $entry.status -ceq 'active')) { $entry.PSObject.Properties.Remove('text') }
        if ($op -ceq 'withdraw' -and $entry.status -ceq 'withdrawn' -and ($entry.source -ceq $id -or $entry.id -ceq $id -or $entry.entity -ceq $id)) {
            foreach ($field in 'prompt','question','outcome','evidence','text','cause') { $entry.PSObject.Properties.Remove($field) }
        }
    }
}
