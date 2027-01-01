# Native package binding and inventory. Loaded only by profile_store.ps1.
function Assert-LocalPath([string]$Path) {
    if ([IO.File]::Exists($Path) -or [IO.Directory]::Exists($Path)) {
        if ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) { Fail "Linked path: $Path" }
    }
}

function Assert-ProfileAncestors([string]$Path) {
    $current = [IO.DirectoryInfo]::new($Path)
    while ($current) {
        Assert-LocalPath $current.FullName
        $current = $current.Parent
    }
}

function Read-LayoutJson([string]$Path) {
    Assert-LocalPath $Path
    try {
        $value = (Read-Text $Path) | ConvertFrom-Json -ErrorAction Stop
        if ($value -isnot [PSCustomObject]) { Fail 'Expected object' }
        return $value
    } catch { Fail "Cannot read JSON: $Path" }
}

function Get-LayoutVersion($Root, $Requested, $Creating) {
    if ($Requested -and $Requested -cnotin '4','5') { Fail 'Invalid schema.' }
    $old = Join-Path $Root '09-档案管理'
    $current = Join-Path $Root '_档案管理'
    Assert-LocalPath $old
    Assert-LocalPath $current
    if ([IO.Directory]::Exists($old) -and [IO.Directory]::Exists($current)) { Fail 'Ambiguous profile.' }
    $version = if ([IO.Directory]::Exists($old) -or ($Creating -and $Requested -ceq '4')) { 4 } else { 5 }
    if ($Requested -and $Requested -ne [string]$version) { Fail 'Schema mismatch. Migration requires a separate copy.' }
    return $version
}

function Get-LayoutPaths($Root, $Version) {
    if ($Version -eq 5) {
        $sys = Join-Path $Root '_档案管理/系统'
        $admin = Join-Path $sys '资料包'
        $parent = Join-Path $sys '版本与恢复'
        foreach ($p in $sys,$admin,$parent,(Join-Path $sys '索引')) { Assert-LocalPath $p }
        $schema = 'assets/profile-layout.json'
    } else {
        $admin = Join-Path $Root '09-档案管理/04-资料包管理'
        Assert-LocalPath $admin
        $parent = $admin
        $schema = 'assets/directory-schema.json'
    }
    $tx = Join-Path $parent '事务'
    $pending = Join-Path $tx 'pending'
    Assert-LocalPath $tx
    Assert-LocalPath $pending
    return @{admin=$admin; pending=$pending; schema=(Join-Path $install $schema)}
}

function New-ReaderFiles($Root, $Spec) {
    if ([IO.Directory]::GetFileSystemEntries($Root) | Where-Object { [IO.Path]::GetFileName($_) -cne '.hello-lock' }) {
        Fail 'Use a new directory or bind the existing package.'
    }
    $identity = @{schema_version=5;package_id=[guid]::NewGuid().ToString('N');subject_id=[guid]::NewGuid().ToString('N')}
    foreach ($prop in $Spec.required.PSObject.Properties) {
        $name = $prop.Name
        switch ($prop.Value) {
            'manifest' { $text = $identity | ConvertTo-Json -Compress }
            'state' { $text = ($identity + @{profile_version=1;progress_version=1;capture_mode='prompt'}) | ConvertTo-Json -Compress }
            '{}' { $text = '{}' }
            default { $text = (Read-Text (Join-Path $install "assets/reader/$name")).TrimEnd("`n") }
        }
        Write-Atomic-New (Join-Path $Root $name) ($text+"`n")
        $name
    }
}

function Get-ReaderPattern($Spec) {
    $patterns = [Collections.Generic.HashSet[string]]::new()
    foreach ($name in $Spec.paths.PSObject.Properties.Name) {
        $prefix=''
        foreach ($segment in $name.TrimEnd('/').Split('/')) {
            $prefix += $segment
            if ($prefix.Length -lt $name.Length) { $prefix += '/' }
            $re = [regex]::Escape($prefix).Replace('<年>', '([0-9]{4}|年份待核实)').Replace('<建立年>', '([0-9]{4}|年份待核实)')
            [void]$patterns.Add(($re -replace '<[^>]+>', '[^/<>]+'))
        }
    }
    return '^(?:'+($patterns -join '|')+')$'
}

function Assert-ReaderName([string]$Rel) {
    if (!$Rel -or $Rel -match '(^/|//|[:\\"<>|?*\x00-\x1f]|(^|/)\.{1,2}(/|$)|[. ](/|$)|(^|/)(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|/|$))') {
        Fail 'Unsafe profile path.'
    }
}

function Test-LayoutInventory($Root, $Spec, $Rebuild) {
    $required = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $allowed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $v5 = $Spec.schema_version -eq 5
    if ($v5) {
        $dynamic = Get-ReaderPattern $Spec
        foreach ($name in $Spec.required.PSObject.Properties.Name) { [void]$required.Add($name) }
    } else {
    $patterns = @()
    $paths = @($Spec.paths.PSObject.Properties.Name)
    foreach ($name in $paths) {
        if ($name -cne $Spec.change_log -and $name -notmatch '<' -and (!$name.EndsWith('/') -or $name -match '^[^/]+/$')) {
            [void]$required.Add($name)
        }
        $path = $name
        if ($name.EndsWith('/') -and $name -notlike '09-*' -and !($paths -cmatch ('^' + [regex]::Escape($name) + '.'))) {
            foreach ($suffix in $Spec.suffixes.PSObject.Properties) {
                if ($name.StartsWith($suffix.Name)) { $path += $suffix.Value }
            }
            $path += '<文件>'
        }
        $part = ''
        foreach ($segment in $path.TrimEnd('/').Split('/')) {
            $part += $segment
            if ($part.Length -lt $path.Length) { $part += '/' }
            if ($part.Contains('<')) {
                $pattern = $part.Replace('.', '\.').Replace('<年份>', '([0-9]{4}|年份待核实)').Replace('<序号>', '[0-9]+')
                $pattern = $pattern.Replace('<会话编号>', '[0-9]{4}-[0-9]{2}-[0-9]{2}[\w.-]*').Replace('<轮次编号>', '[\w-]+')
                $patterns += ($pattern -replace '<[^>]+>', '[^/<>]+')
            } else { [void]$allowed.Add($part) }
        }
    }
    $dynamic = '^(' + ($patterns -join '|') + ')$'
    }
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($Root)
    $hashes = [ordered]@{}
    $indexName = if ($v5) {'_档案管理/系统/索引/files.json'} else {'09-档案管理/04-资料包管理/索引/files.json'}
    while ($queue.Count) {
        foreach ($path in [IO.Directory]::EnumerateFileSystemEntries($queue.Dequeue())) {
            Assert-LocalPath $path
            $rel = $path.Substring($Root.Length + 1).Replace('\','/')
            if ($Rebuild -and $script:JournalPublishing -and $path -ceq $pending) { continue }
            if ($rel -ceq '.hello-lock') { continue }
            if ($rel -ceq $indexName -and [IO.File]::Exists($path)) { continue }
            $isDir = [IO.Directory]::Exists($path)
            if ($v5) { Assert-ReaderName $rel }
            if ($isDir) { $rel += '/' }
            if (!$allowed.Contains($rel) -and $rel -cnotmatch $dynamic) { Fail "Unknown path: $rel" }
            [void]$required.Remove($rel)
            if ($isDir) { $queue.Enqueue($path); continue }
            if ($v5 -and $rel -ceq '随手记.md') { continue }
            if (($v5 -and $rel -like '_档案管理/系统/资料包/*.json') -or (!$v5 -and $rel -like '09-*.json')) { [void](Read-LayoutJson $path) }
            if ($rel -like '*.md' -and (($v5 -and $rel -notmatch '^(10-原件与访谈/原件/|11-应用成果/|_档案管理/系统/版本与恢复/)') -or (!$v5 -and $rel -notmatch '^0[58]-'))) {
                try { $body = [IO.File]::ReadAllText($path,$script:StrictUtf8) } catch { Fail "Invalid UTF-8: $rel" }
                if (!$body.Trim() -or $body.Contains("`r") -or $body.Contains([char]0)) { Fail "Invalid Markdown: $rel" }
            }
            $hashes[$rel] = Get-Sha256Hex $path
        }
    }
    if ($required.Count) { Fail ("Missing: " + ($required -join ', ')) }
    $index = Join-Path $Root $indexName
    if ($Rebuild) {
        if ($v5 -and $script:JournalPublishing) {
            # During recovery the planned pages may already have changed. Every other hash is still binding.
            $before = Read-LayoutJson $index
            if ($before.schema_version -ne 5 -or !$before.files) { Fail 'Invalid recovery index.' }
            $expected = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
            foreach ($pair in $before.files.PSObject.Properties) { $expected.Add($pair.Name,$pair.Value) }
            foreach ($line in [IO.File]::ReadAllLines((Join-Path $pending 'plan'),$script:StrictUtf8) | Select-Object -Skip 1) {
                $priorHash,$nextHash,$name = $line.Split("`t")
                if ($nextHash -ceq '-') { [void]$expected.Remove($name) } else { $expected[$name]=$nextHash }
            }
            if ($expected.Count -ne $hashes.Count) { Fail 'Unplanned files during recovery.' }
            foreach ($name in $hashes.Keys) {
                if ($expected[$name] -cne $hashes[$name]) { Fail 'Unplanned change during recovery.' }
            }
        }
        if ($v5 -and !$script:JournalPublishing -and !$created.Count -and [IO.File]::Exists($index)) {
            $old = Read-LayoutJson $index
            foreach ($key in $hashes.Keys) {
                if ($old.files.$key -cne $hashes[$key]) { Fail "Unreviewed edit: $key. Compare before accepting." }
            }
            if (@($old.files.PSObject.Properties).Count -ne $hashes.Count) { Fail 'Unreviewed removal.' }
        }
        if ($v5 -and !$script:JournalPublishing -and !$created.Count -and ![IO.File]::Exists($index)) { Fail 'Restore a verified index before editing.' }
        Write-Atomic $index ((@{schema_version=$Spec.schema_version;files=$hashes} | ConvertTo-Json -Depth 4 -Compress)+"`n")
    } else {
        $old = Read-LayoutJson $index
        if ($old.schema_version -ne $Spec.schema_version -or !$old.files) { Fail "Invalid index: $index" }
        foreach ($key in $hashes.Keys) {
            if ($old.files.$key -cne $hashes[$key]) { Fail "Index mismatch: $key" }
        }
        foreach ($key in $old.files.PSObject.Properties.Name) {
            if (!$hashes.Contains($key)) { Fail "Missing: $key" }
        }
    }
    return $hashes.Count
}

function New-LayoutFiles($Root, $Spec) {
    if ([IO.Directory]::GetFileSystemEntries($Root) | Where-Object { [IO.Path]::GetFileName($_) -cne '.hello-lock' }) {
        Fail 'Nonempty directory. Bind an existing schema 4 package explicitly.'
    }
    $metadata = @{schema_version=4;package_id=[guid]::NewGuid().ToString('N');subject_id=[guid]::NewGuid().ToString('N')}
    $names = @($Spec.paths.PSObject.Properties.Name)
    $dirs = @($names -cmatch '^[^/]+/$')
    $created = @()
    foreach ($name in $dirs) {
        [void][IO.Directory]::CreateDirectory((Join-Path $Root $name))
        $created += $name
    }
    foreach ($name in $names) {
        if ($name -ceq $Spec.change_log -or $name.EndsWith('/') -or $name.Contains('<')) { continue }
        $data = '{}'
        if ($name.EndsWith('.md')) {
            $data = "# $([IO.Path]::GetFileNameWithoutExtension($name))`n`n$($Spec.paths.$name)"
            if ($name.EndsWith('/主题覆盖矩阵.md')) {
                $data = (Read-Text (Join-Path $PSScriptRoot '../assets/profile-templates/target-package/主题覆盖矩阵.md')).TrimEnd("`n")
            }
            if ($name -ceq 'README.md') {
                $data += "`n"
                foreach ($dir in $dirs) { $data += "`n- $dir — $($Spec.paths.$dir)" }
            }
        } elseif ($name.EndsWith('/manifest.json')) {
            $data = $metadata | ConvertTo-Json -Compress
        } elseif ($name.EndsWith('/state.json')) {
            $data = ($metadata + @{capture_mode='prompt';profile_version=1;progress_version=1}) | ConvertTo-Json -Compress
        }
        Write-Atomic-New (Join-Path $Root $name) ($data + "`n")
        $created += $name
    }
    return $created
}

function Invoke-Layout4($Command,$Values,$Confirmed) {
    $install = Split-Path $PSScriptRoot -Parent
    $local = Join-Path $install '.hello'
    $config = Join-Path $local 'config.json'
    $binding = $Command -in @('init','bind')
    if ($binding -or $Command -eq 'rebuild-index') {
        Require-Confirmed $Confirmed
        if (!$Values.ContainsKey('root')) { Fail 'Explicit --root required.' }
    }
    Assert-LocalPath $local
    $lock = $null
    $held = $false
    try {
        if ($binding) {
            [void][IO.Directory]::CreateDirectory($local)
            $lock = [IO.File]::Open((Join-Path $local 'binding.lock'),'CreateNew','Write','None')
        }
        $cfg = $null
        if (Test-Path -LiteralPath $config) {
            $cfg = Read-LayoutJson $config
            if ($cfg.config_version -ne 1 -or ![IO.Path]::IsPathRooted($cfg.profile_root)) { Fail "Invalid config: $config" }
        }
        $raw = if ($Values.ContainsKey('root')) { $Values['root'] } else { $cfg.profile_root }
        $root = (Resolve-ProfileRoot $raw $true).TrimEnd('\','/')
        if (!$root -or ($root+'\').StartsWith($install+'\',[StringComparison]::OrdinalIgnoreCase) -or
            ($install+'\').StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) { Fail 'Profile must be separate from installation.' }
        Assert-ProfileAncestors $root
        if ($cfg -and $Command -ne 'bind' -and $cfg.profile_root.Replace('/','\') -ne $root) { Fail 'Path differs from binding.' }
        if ($Command -eq 'rebuild-index' -and !$cfg) { Fail 'Bind this package first.' }
        $created = @()
        $version = Get-LayoutVersion $root $Values['schema'] ($Command -eq 'init' -and !$cfg)
        $paths = Get-LayoutPaths $root $version
        $admin = $paths.admin
        $pending = $paths.pending
        if ($Command -notin @('status','resolve-root')) {
            $spec = Read-LayoutJson $paths.schema
            if ($spec.schema_version -ne $version -or !$spec.paths) { Fail 'Invalid directory schema.' }
            foreach ($name in $spec.paths.PSObject.Properties.Name) {
                if ($name -match '(^/|\\|:|(^|/)\.\.(/|$))') { Fail 'Invalid schema path.' }
            }
        }
        if ($Command -eq 'init' -and !$cfg) {
            [void][IO.Directory]::CreateDirectory($root)
            Enter-ProfileLock $root
            $held = $true
            if ($version -eq 5) { $created = @(New-ReaderFiles $root $spec) }
            else { $created = @(New-LayoutFiles $root $spec) }
        }
        if (Test-Path -LiteralPath $pending) { Fail 'Interrupted journal; recover first.' }
        $manifest = Read-LayoutJson (Join-Path $admin 'manifest.json')
        if ($manifest.schema_version -ne $version) { Fail 'Invalid manifest.json version.' }
        foreach ($key in 'package_id','subject_id') {
            if ($manifest.$key -cnotmatch '^[a-z0-9-]{1,80}$' -or ($cfg -and $cfg.$key -cne $manifest.$key)) { Fail "Invalid manifest.json $key" }
        }
        $state = Read-LayoutJson (Join-Path $admin 'state.json')
        if ($state.schema_version -ne $version -or $state.package_id -cne $manifest.package_id -or
            $state.subject_id -cne $manifest.subject_id -or $state.capture_mode -cnotin @('prompt','auto-stage','explicit') -or
            $state.profile_version -notmatch '^[1-9][0-9]*$' -or $state.progress_version -notmatch '^[1-9][0-9]*$') { Fail 'Invalid state.json' }
        $ids = @{package_id=$manifest.package_id;subject_id=$manifest.subject_id}
        $result = $ids + @{ok=$true;command=$Command;root=$root;schema_version=$version;capture_mode=$state.capture_mode;
                           profile_version=$state.profile_version;progress_version=$state.progress_version}
        if ($Command -notin @('status','resolve-root')) {
            if ($Command -eq 'rebuild-index') {
                Enter-ProfileLock $root
                $held = $true
            }
            if (!$held -and (Test-Path -LiteralPath (Join-Path $root '.hello-lock'))) { Fail 'Profile space is busy.' }
            $result.file_count = Test-LayoutInventory $root $spec ($created.Count -gt 0 -or $Command -eq 'rebuild-index')
        }
        if ($binding) {
            if (!$cfg -or $cfg.profile_root.Replace('/','\') -ne $root) {
                $new = $ids + @{config_version=1;profile_root=$root}
                Write-Atomic $config (($new | ConvertTo-Json -Compress)+"`n")
            }
            $result.created = $created
        }
        return $result
    } finally {
        if ($held) { Exit-ProfileLock $root }
        if ($lock) { $lock.Dispose(); [IO.File]::Delete((Join-Path $local 'binding.lock')) }
    }
}
