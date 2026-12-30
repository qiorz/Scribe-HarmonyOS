param([string[]]$Models=@('base','sensevoice','parakeet-ultra','firered-ctc','parakeet-v2','qwen3-06','small'))
$ErrorActionPreference="Stop"
$folder=Join-Path $PSScriptRoot '../.cache/models'
New-Item -ItemType Directory -Force $folder | Out-Null
$url='https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/'
function Get-Asset($name,$file,[long]$size,$expected){
    $out=Join-Path $folder $file
    if(!(Test-Path $out) -or (Get-Item $out).Length -ne $size){
        curl.exe -fLsS --retry 3 --max-time 1800 -o "$out.partial" "$url$name"
        if($LASTEXITCODE -ne 0 -or (Get-Item "$out.partial").Length -ne $size){throw "Download incomplete: $file"}
        if($expected -and (Get-FileHash "$out.partial").Hash -ne $expected){throw "Bad hash: $file"}
        Copy-Item -LiteralPath "$out.partial" -Destination $out
    }
    $hash=(Get-FileHash $out).Hash
    if($expected -and $hash -ne $expected){throw "Bad checksum: $file"}
    Write-Host "$file $hash"
}
Get-Asset silero_vad.onnx silero_vad.onnx 643854 '9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6'
$items = Get-Content -Raw "$PSScriptRoot/models.json" | ConvertFrom-Json
foreach($r in $items){
    if($r[0] -notin $Models){continue}
    Get-Asset "sherpa-onnx-$($r[1]).tar.bz2" "$($r[0]).tar.bz2" $r[2] $r[3]
}
