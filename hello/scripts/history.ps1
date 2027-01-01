# Date intervals are [occurred, until). Only confirmed transitions close an interval.
function Test-HistoryDay([string]$Day) {
    $parsed=[datetime]::MinValue
    return [datetime]::TryParseExact($Day,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsed)
}

function Test-YearCorrection($item) {
    if ($item.kind -cne 'correction' -or $item.entity -cnotmatch '^[ED]-' -or
        $item.title -cne $prior.title -or !(Test-HistoryDay $item.occurred) -or
        (!$v5 -and !$item.topic.EndsWith('/'+$item.occurred.Substring(0,4))) -or
        [IO.File]::Exists((Get-JournalPath (Get-EntityPath $item $spec)))) { Fail 'Invalid year correction.' }
}

function Get-StateOnDay {
    Need-Fields $q 'id date'
    if ($id -cnotmatch '^CL-[a-zA-Z0-9_-]+$' -or !(Test-HistoryDay $q.date)) { Fail 'Invalid history query.' }
    foreach ($v in $rows.Values) {
        if ($v.entity -cne $id -or $v.status -cnotin 'accepted','historical' -or
            $rows[$v.source].status -cne 'active' -or !(Test-HistoryDay $v.occurred)) { continue }
        if ($v.occurred -le $q.date -and (!$v.until -or $v.until -gt $q.date)) {
            $reply.text=$v.text; $reply.source=$v.source; $reply.candidate=$v.id
            return
        }
    }
}

function Set-HistoryProposal {
    $kind=if ($prior) { 'correction' } else { 'baseline' }
    if ($q.PSObject.Properties['kind']) { Need-Fields $q 'kind'; $kind=$q.kind }
    $row.kind=$kind
    $day=$q.occurred
    if ($day -match '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' -and !(Test-HistoryDay $day)) { Fail 'Invalid date.' }
    if ($kind -cin 'reality','cognition') {
        if (!$prior -or !$q.entity.StartsWith('CL-') -or !(Test-HistoryDay $day) -or
            ((Test-HistoryDay $prior.occurred) -and $day -le $prior.occurred) -or $q.text -ceq $prior.text) { Fail 'Invalid transition.' }
        if ($q.PSObject.Properties['cause']) { Need-Fields $q 'cause'; $row.cause=$q.cause }
        $row.origin=$id
    } elseif ($kind -ceq 'correction' -and $prior) {
        if ($prior.origin) {
            $before=$rows[$rows[$prior.origin].previous]
            if (!(Test-HistoryDay $day) -or ((Test-HistoryDay $before.occurred) -and $day -le $before.occurred)) { Fail 'Invalid correction date.' }
            $row.origin=$prior.origin
        }
    } elseif ($kind -ceq 'supplement' -and !$prior -and $q.entity -cmatch '^[ED]-') {
        if (!(Test-HistoryDay $day) -or (!$v5 -and !$q.topic.EndsWith('/'+$day.Substring(0,4)))) { Fail 'Invalid backfill date.' }
    } elseif ($kind -cne 'baseline' -or $prior) { Fail 'Invalid history kind.' }
}

function Close-PreviousState {
    if ($r.kind -cin 'reality','cognition') {
        $prior.status='historical'
        $prior | Add-Member NoteProperty until $r.occurred
    } else {
        $prior.status='superseded'
        if ($prior.origin) { $rows[$rows[$prior.origin].previous].until=$r.occurred }
    }
}

function Write-PersonalChanges {
    $lines=@()
    foreach ($v in $rows.Values) {
        if (!$v.origin -or $v.status -cnotin 'accepted','historical') { continue }
        $start=$rows[$v.origin]; $old=$rows[$start.previous]
        if ($old.status -cne 'historical' -or $rows[$start.source].status -cne 'active') { continue }
        $label=if ($start.kind -ceq 'reality') { '现实变化' } else { '认知变化' }
        $cause=if ($start.cause) { $start.cause } else { '未知' }
        $lines+="- H-$($v.origin) · $($v.occurred) · $label · $($v.topic) · $($old.text) → $($v.text) · 原因 $cause · $($v.entity) $($old.id) → $($v.id) · 来源 $($old.source) / $($start.source) / $($v.source) · 记录 $($start.at) · 已确认 $($v.confirmed)"
    }
    if ($spec.change_log -cne '04-人生经历/个人变化日志.md') { Fail 'Unexpected history destination.' }
    $dest=Get-JournalPath $spec.change_log
    $header="# 个人变化日志`n`n<!-- hello:history -->`n"
    if ([IO.File]::Exists($dest)) {
        if (!(Read-Text $dest).StartsWith($header)) { Fail 'Unmanaged personal log.' }
    } elseif (!$lines.Count) { return }
    [void](Add-Change $spec.change_log ($header+($lines -join "`n")+"`n"))
}
