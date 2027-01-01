# A local envelope supplies identity and permissions. The model supplies only spans.
$ChecksFile='09-档案管理/02-审核与核实/未知与冲突.md'

function Get-ExtractSource {
    if ($q.medium -ceq 'interview') {
        Need-Fields $q 'source'
        $src=$rows[$q.source]
        if (!$src -or $src.id -cne $q.source -or !$src.id.StartsWith('S-') -or
            $src.status -cne 'active' -or !$src.text -or !$src.text.Contains($q.excerpt)) { Fail 'Invalid interview source.' }
        return $src.id
    }
    $hash=''
    if ($q.medium -cne 'chat') {
        if (!$values.target) { Fail 'Missing original.' }
        $file=[IO.Path]::GetFullPath($values.target)
        Assert-LocalPath $file
        if (![IO.File]::Exists($file)) { Fail 'Missing original.' }
        $hash=Get-FileVersion $file
        if ($q.quality -ceq 'personal') {
            if ($q.medium -cin 'text','table') {
                if (!((Read-Text $file).Replace("`n",' ').Replace("`t",' ')).Contains($q.excerpt)) { Fail 'Excerpt mismatch.' }
            } elseif ($q.verified -cne 'yes') { Fail 'Verify transcription first.' }
        }
    }
    foreach ($src in $rows.Values) {
        if (!$src.id.StartsWith('S-')) { continue }
        if (($hash -and $src.hash -ceq $hash) -or (!$hash -and $src.medium -ceq 'chat' -and $src.path -ceq $q.locator)) {
            if ($src.status -cne 'active') { Fail 'Unavailable source.' }
            return $src.id
        }
    }
    $sid="S-input-$($state.profile_version)"
    $rows.Add($sid,[PSCustomObject]@{id=$sid;at=$now;medium=$q.medium;path=$q.locator;hash=$hash;status='active';scope='private';sensitivity='high'})
    if ($v5) { $rows[$sid] | Add-Member NoteProperty recorded ([string]($state.profile_version+1)) }
    return $sid
}

function Test-SameSubject($left,$right) {
    return ($left.domain -ceq $right.domain -and $left.type -ceq $right.type -and
            $left.title -ceq $right.title -and $left.occurred -ceq $right.occurred)
}

function Test-Dispute($candidate) {
    foreach ($peer in $rows.Values) {
        if ($peer.status -ceq 'pending' -and $peer.domain -and (Test-SameSubject $peer $candidate) -and
            $peer.text -cne $candidate.text) { return $true }
    }
    return $false
}

function Write-Extraction {
    Need-Fields $q 'medium locator quality'
    if ($q.medium -cnotin 'chat','interview','text','table','document','image' -or
        $q.quality -cnotin 'personal','unreadable','general' -or $q.candidates -isnot [array] -or
        $q.candidates.Count -gt 32 -or ($q.quality -cne 'personal' -and $q.candidates.Count)) { Fail 'Invalid extraction.' }
    $reply.added=0
    if (!$q.candidates.Count -and $q.quality -cne 'unreadable') { return }
    if ($q.quality -cne 'unreadable') { Need-Fields $q 'excerpt' }
    $sid=Get-ExtractSource
    $reply.source=$sid
    if ($q.quality -ceq 'unreadable') {
        if ($rows[$sid].gap -cne $q.locator) {
            $rows[$sid] | Add-Member -Force NoteProperty gap $q.locator
            $reply.added=1
        }
        return
    }
    $matrix=Read-Text $MatrixTemplate
    $n=0
    foreach ($item in $q.candidates) {
        $n++
        $names=@($item.PSObject.Properties.Name)
        if ($names.Count -ne 6 -or ($names | Where-Object { $_ -cnotin 'domain','type','subject','summary','evidence','occurred' })) { Fail 'Unexpected candidate field.' }
        Need-Fields $item 'domain type subject summary evidence'
        if ($item.domain -cnotmatch '^0[123]\.[0-9]{2}$' -or !$matrix.Contains("| $($item.domain) | ") -or
            $item.type -cnotin 'fact','event','decision','belief','clue' -or
            $item.occurred -isnot [string] -or ($item.occurred -and (!(Test-HistoryDay $item.occurred) -or !$item.evidence.Contains($item.occurred))) -or
            !$q.excerpt.Contains($item.evidence) -or !$item.evidence.Contains($item.summary)) { Fail 'Invalid candidate or evidence.' }
        $cid="C-input-$($state.profile_version)-$n"
        $day=if ($item.occurred) { $item.occurred } else { '未知' }
        $entry=[PSCustomObject]@{id=$cid;at=$now;source=$sid;path=$q.locator;locator=$q.locator;title=$item.subject;domain=$item.domain;type=$item.type;
            text=$item.summary;evidence=$item.evidence;occurred=$day;scope='private';sensitivity='high';status='pending'}
        if ($q.PSObject.Properties['equivalent']) {
            Need-Fields $q 'equivalent'
            $match=$rows[$q.equivalent]
            if ($q.candidates.Count -ne 1 -or !$match -or $match.id -cne $q.equivalent -or
                $match.status -cnotin 'pending','accepted' -or !(Test-SameSubject $match $entry)) { Fail 'Invalid equivalence.' }
            $entry.status='support'
            $entry | Add-Member NoteProperty parent $match.id
        }
        $skip=$false
        foreach ($peer in $rows.Values) {
            if ($peer.status -ceq 'accepted' -and $peer.title -ceq $entry.title -and
                $peer.entity -cmatch '^CL-' -and $entry.type -cin 'fact','belief') {
                $parts=$peer.topic.Split('/')
                if (($parts.Count -gt 1 -and ($parts[0].Substring(0,2)+'.'+$parts[1].Substring(0,2)) -ceq $entry.domain) -or
                    ($v5 -and ($peer.domain -ceq $entry.domain -or (Test-ReaderDomain $peer.topic $entry.domain)))) {
                    if ($peer.text -ceq $entry.text -and $peer.occurred -ceq $day) {
                        $entry.status='support'
                        $entry | Add-Member -Force NoteProperty parent $peer.id
                    } else { $entry | Add-Member -Force NoteProperty related $peer.id }
                }
            }
            if (!$peer.domain -or !(Test-SameSubject $entry $peer)) { continue }
            if ($peer.source -ceq $sid -and ($peer.text -ceq $entry.text -or $peer.status -ceq 'rejected' -or
                ($peer.parent -and $rows[$peer.parent].status -ceq 'rejected'))) { $skip=$true; break }
            if ($peer.status -cin 'pending','accepted' -and $peer.text -ceq $entry.text) {
                $entry.status='support'
                $entry | Add-Member -Force NoteProperty parent $peer.id
            }
        }
        if (!$skip) { $rows.Add($cid,$entry); $reply.added++ }
    }
}

function Test-ExtractionRoute($entry) {
    if ($entry.status -cne 'pending' -or $entry.entity -or $entry.type -ceq 'clue' -or
        $entry.source -cne $q.source -or $entry.text -cne $q.text -or $entry.title -cne $q.title -or
        $entry.occurred -cne $q.occurred -or $q.scope -cne 'private' -or $q.sensitivity -cne 'high' -or
        (Test-Dispute $entry)) { Fail 'Resolve or review the extraction first.' }
    if ($entry.related -and $rows[$entry.related].status -ceq 'accepted' -and $q.previous -cne $entry.related) { Fail 'Compare existing entry first.' }
    $prefix=switch ($entry.type) { 'event' {'E-'} 'decision' {'D-'} default {'CL-'} }
    if (!$q.entity.StartsWith($prefix) -or ($prefix -eq 'CL-' -and $(if ($v5) { !(Test-ReaderDomain $q.topic $entry.domain) }
        else { ($q.topic -split '/')[0].Substring(0,2)+'.'+($q.topic -split '/')[1].Substring(0,2) -cne $entry.domain }))) { Fail 'Different domain or type.' }
}

function Write-Checks {
    $notes=@()
    foreach ($item in $rows.Values) {
        if ($item.gap -and $item.status -ceq 'active') { $notes+="- 无法读取 · $($item.id) · $($item.gap)" }
        if ($item.domain -and $item.status -ceq 'pending' -and ((Test-Dispute $item) -or ($item.related -and $rows[$item.related].status -ceq 'accepted'))) {
            $compare=if ($item.related) { "对照 $($item.related)" } else { '候选不一致' }
            $notes+="- 待核实 · $($item.id) · $($item.title) · $($item.occurred) · $($item.source) · $compare"
        }
    }
    if ($v5) {
        foreach ($key in $script:ReaderStatus.Keys) {
            $status = $script:ReaderStatus[$key]
            if ($status -cin 'conflicted','unknown','stale','declined','not_applicable','signals_only','partial') { $notes += "- $key · $status" }
        }
        if ($notes.Count -or $files.ContainsKey($ChecksFile)) { Set-View $ChecksFile $notes }
    } elseif ($notes.Count -or (Read-Text (Get-JournalPath $ChecksFile)).Contains('<!-- hello:journal -->')) { Set-View $ChecksFile $notes }
}
