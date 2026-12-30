param(
  [Parameter(Mandatory)][string]$Stage,
  [string[]]$Models = @('sensevoice', 'small', 'parakeet-v2'),
  [switch]$ReleaseCandidate, [switch]$ReviewedLicenses,
  [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
if ($ReleaseCandidate.IsPresent -ne $ReviewedLicenses.IsPresent) { throw "Release candidate requires explicit license review" }
if ($Stage -notmatch '^[A-Za-z]:\\[A-Za-z0-9_-]+(\\[A-Za-z0-9_-]+)*$' -or (Test-Path -LiteralPath $Stage)) { throw 'Provide a NEW absolute ASCII stage directory' }
$root = (Resolve-Path "$PSScriptRoot/../..").Path
if ($Stage.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Stage must be outside source' }
$flags = @()
$mode = 'debug'
if ($ReleaseCandidate) { $mode = 'release'; $flags = @('--release-candidate', '--ack-licenses') }
& $Python -B "$PSScriptRoot/notices.py" --check
if ($LASTEXITCODE) { throw 'Notices outdated' }
& pwsh -NoProfile -File "$root/scripts/build.ps1" -Stage $Stage -Init -SyncOnly
if ($LASTEXITCODE) { throw 'Sync failed' }
& $Python -B "$PSScriptRoot/modules.py" $Stage --models @Models @flags
if ($LASTEXITCODE) { throw 'Module generation failed' }
$ide = if ($env:DEVECO_HOME) { $env:DEVECO_HOME } else { 'C:\Program Files\Huawei\DevEco Studio' }
$env:DEVECO_SDK_HOME = "$ide\sdk"
$env:JAVA_HOME = "$ide\jbr"
$env:Path = "$ide\tools\node;$ide\tools\ohpm\bin;$env:JAVA_HOME\bin;$env:Path"
$hv = "$ide\tools\hvigor\bin\hvigorw.js"
Push-Location $stage
try {
    & "$ide\tools\ohpm\bin\ohpm.bat" install
    if ($LASTEXITCODE) { throw "ohpm failed" }
    node $hv --mode project -p product=default -p "buildMode=$mode" assembleApp --no-daemon
    if ($LASTEXITCODE) { throw "assembleApp failed" }
    $apps = @(Get-ChildItem build/outputs/default -Recurse -Filter *.app)
    if ($apps.Count -ne 1) { throw "Expected one APP in a fresh stage" }
} finally { Pop-Location }
& $Python -B "$PSScriptRoot/modules.py" $Stage --models @Models @flags --verify-app $apps[0].FullName
if ($LASTEXITCODE) { throw 'APP verification failed' }
$apps[0] | Select-Object FullName,Length
Get-FileHash $apps[0].FullName -Algorithm SHA256 | Format-List Hash
