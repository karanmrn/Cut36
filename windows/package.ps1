param([Parameter(Mandatory=$true)][string]$HarnessRoot)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$stage = Join-Path $PSScriptRoot 'stage'
$dist = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force $stage, $dist | Out-Null
function Expand-Verified($name, $url, $hash, $destination) {
    $archive = Join-Path $env:RUNNER_TEMP ($name + '.zip')
    curl.exe -fLsS --retry 3 $url -o $archive
    if ($LASTEXITCODE -or (Get-FileHash $archive).Hash -ne $hash) { throw "$name download verification failed" }
    Expand-Archive $archive $destination -Force
}

Expand-Verified 'python312' 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip' '4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3' "$stage/runtime"
Expand-Verified 'pillow' 'https://files.pythonhosted.org/packages/8c/ce/e7dfc873bdd9828f3b6e5c2bbb74e47a98ec23cc5c74fc4e54462f0d9204/pillow-11.3.0-cp312-cp312-win_amd64.whl' 'a6444696fce635783440b7f7a9fc24b3ad10a9ea3f0ab66c5905be1c19ccf17d' "$stage/runtime/site"
Expand-Verified 'ffmpeg' 'https://github.com/GyanD/codexffmpeg/releases/download/8.0.1/ffmpeg-8.0.1-essentials_build.zip' 'e2aaeaa0fdbc397d4794828086424d4aaa2102cef1fb6874f6ffd29c0b88b673' "$env:RUNNER_TEMP/ffmpeg-distribution"
$media = (Get-ChildItem "$env:RUNNER_TEMP/ffmpeg-distribution" -Directory | Select-Object -First 1).FullName
New-Item -ItemType Directory -Force "$stage/media", "$stage/studio" | Out-Null
Copy-Item "$media/bin/ffmpeg.exe", "$media/bin/ffprobe.exe", "$media/LICENSE" "$stage/media"
@('python312.zip', '.', 'site', '..\studio', 'import site') | Set-Content "$stage/runtime/python312._pth" -Encoding ascii
foreach ($asset in 'studio.py','run.py','cut36','studio_web','briefs','requirements.txt') {
    Copy-Item "$HarnessRoot/$asset" "$stage/studio" -Recurse
}
Copy-Item "$PSScriptRoot/host.py", "$PSScriptRoot/third-party.txt" $stage
$revision = git -C $HarnessRoot rev-parse HEAD
$revision | Set-Content "$stage/studio/REVISION" -Encoding ascii
$csc = "$env:WINDIR/Microsoft.NET/Framework64/v4.0.30319/csc.exe"
& $csc /nologo /target:winexe /platform:x64 /optimize+ /reference:System.Windows.Forms.dll /reference:System.Drawing.dll "/out:$stage/Cut36.exe" "$PSScriptRoot/Launcher.cs"
if ($LASTEXITCODE) { throw 'Desktop launcher did not compile' }
$iscc = "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe"
& $iscc "$PSScriptRoot/Cut36.iss"
if ($LASTEXITCODE) { throw 'Installer did not compile' }
$exe = Join-Path $dist 'Cut36-Windows-x64.exe'
((Get-FileHash $exe).Hash.ToLower() + '  Cut36-Windows-x64.exe') | Set-Content "$dist/Windows-SHA256.txt" -Encoding ascii
