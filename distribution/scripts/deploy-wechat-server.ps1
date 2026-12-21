#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9.-]*$')][string]$SshHost,
    [Parameter(Mandatory=$true)][ValidatePattern('^wx[a-f0-9]{16}$')][string]$AppId
)
$ErrorActionPreference = 'Stop'
$source = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../server'))
$build = Join-Path ([IO.Path]::GetTempPath()) ('wechat-draft-build-' + [guid]::NewGuid().ToString('N'))
$staging = '/tmp/wechat-draft-deploy-' + [guid]::NewGuid().ToString('N')
$priorOS = $env:GOOS; $priorArch = $env:GOARCH; $priorCgo = $env:CGO_ENABLED
[IO.Directory]::CreateDirectory($build) | Out-Null
try {
    $env:GOOS='linux'; $env:GOARCH='amd64'; $env:CGO_ENABLED='0'
    Push-Location $source
    try {
        & go build -trimpath -o (Join-Path $build 'wechat-drafts') .
        if ($LASTEXITCODE -ne 0) { throw 'Linux build failed' }
    } finally { Pop-Location }
    # Windows checkouts may have CRLF. Always stage UTF-8 LF for Linux.
    foreach ($name in @('install.sh','wechat-drafts.service')) {
        $text = [IO.File]::ReadAllText((Join-Path $source $name)).Replace("`r`n","`n")
        [IO.File]::WriteAllText((Join-Path $build $name), $text, [Text.UTF8Encoding]::new($false))
    }
    & ssh -o BatchMode=yes -o ConnectTimeout=10 $SshHost "mkdir -m 700 '$staging'"
    if ($LASTEXITCODE -ne 0) { throw 'Remote staging creation failed' }
    & scp (Join-Path $build 'wechat-drafts') (Join-Path $build 'wechat-drafts.service') (Join-Path $build 'install.sh') "${SshHost}:$staging/"
    if ($LASTEXITCODE -ne 0) { throw "Transfer failed; inspect owned staging: $staging" }
    & ssh -o BatchMode=yes -o ConnectTimeout=10 $SshHost "sh '$staging/install.sh' '$AppId'"
    if ($LASTEXITCODE -ne 0) { throw "Deployment failed; inspect owned staging: $staging" }
} finally {
    $env:GOOS=$priorOS; $env:GOARCH=$priorArch; $env:CGO_ENABLED=$priorCgo
    $resolvedBuild = [IO.Path]::GetFullPath($build)
    if ([IO.Path]::GetDirectoryName($resolvedBuild).TrimEnd('\') -ne ([IO.Path]::GetTempPath()).TrimEnd('\')) { throw 'Unexpected build directory; retained' }
    foreach ($name in @('wechat-drafts','wechat-drafts.service','install.sh')) {
        $file = Join-Path $resolvedBuild $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    Remove-Item -LiteralPath $resolvedBuild
}
