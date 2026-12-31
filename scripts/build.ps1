param([Parameter(Mandatory)][string]$Stage,[switch]$Init,[switch]$SyncOnly,[switch]$HostedPrivacy,[switch]$Clean,[ValidateSet("release","debug")][string]$Mode="release")
$ErrorActionPreference="Stop"
$ide=if ($env:DEVECO_HOME){$env:DEVECO_HOME}else{'C:\Program Files\Huawei\DevEco Studio'}
$env:DEVECO_SDK_HOME="$ide\sdk"
$env:JAVA_HOME="$ide\jbr"
$env:Path="$ide\tools\node;$ide\tools\ohpm\bin;$env:JAVA_HOME\bin;"+$env:Path
$root=(Resolve-Path "$PSScriptRoot\..").Path
$marker=Join-Path $Stage '.scribe-stage'
$hostedMarker=Join-Path $Stage '.scribe-hosted'
if (!(Test-Path $marker)) {
    if (!$Init -or (Test-Path $Stage)) {throw "Need -Init and a new staging directory: $Stage"}
    New-Item -ItemType Directory $Stage | Out-Null
    Set-Content $marker -Value $root
    if ($HostedPrivacy) { Set-Content $hostedMarker -Value 'hosted' }
    Copy-Item "$root\build-profile.json5" $Stage
}
if ((Get-Content $marker -Raw).Trim() -ne $root) {throw 'Wrong staging directory'}
if ((Test-Path $hostedMarker) -ne [bool]$HostedPrivacy) {
    throw 'Staging directory privacy mode differs; use a new staging directory'
}
foreach($dir in @("hvigor","AppScope","entry")){
    & robocopy "$root\$dir" "$Stage\$dir" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD build .cxx .hvigor oh_modules /XF oh-package-lock.json5 | Out-Null
    if($LASTEXITCODE -ge 8){throw "Sync failed: $dir"}
}
Copy-Item "$root\hvigorfile.ts","$root\oh-package.json5" $Stage
if ($HostedPrivacy) {
    Copy-Item "$root\scripts\hosted\HostedPrivacy.ets" "$Stage\entry\src\main\ets\core\Privacy.ets" -Force
    foreach($asset in @('privacy.txt','agreement.txt')){
        $local=Join-Path $Stage "entry\src\main\resources\rawfile\$asset"
        if (Test-Path -LiteralPath $local) { Remove-Item -LiteralPath $local -Force }
    }
    Set-Content $hostedMarker -Value 'hosted'
}
if ($SyncOnly) {exit 0}
Push-Location $Stage
try {
    if (!(Test-Path "entry\oh_modules\libscribe.so") -or $Init) {
        & "$ide\tools\ohpm\bin\ohpm.bat" install
        if($LASTEXITCODE){throw "ohpm failed"}
    }
    $hv="$ide\tools\hvigor\bin\hvigorw.js"
    if($Clean){ & node $hv clean --no-daemon; if($LASTEXITCODE){throw "Clean failed"} }
    & node $hv --mode module -p module=entry@default -p product=default -p "buildMode=$Mode" assembleHap --no-daemon
    if($LASTEXITCODE){throw "HAP build failed"}
    Get-ChildItem entry\build\default\outputs\default -Filter *.hap | Select FullName,Length,LastWriteTime
} finally {Pop-Location}
