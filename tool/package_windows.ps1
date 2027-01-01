# Mengemas build release Windows menjadi zip, termasuk runtime Visual C++
# supaya berjalan di PC yang belum memasangnya.
param([Parameter(Mandatory)][string]$Output)
$ErrorActionPreference = 'Stop'

$release = 'build/windows/x64/runner/Release'
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -products * -latest -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
    Sort-Object FullName | Select-Object -Last 1
if (-not $crt) { throw 'Runtime Visual C++ tidak ditemukan.' }
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item (Join-Path $crt.FullName $dll) $release
}
Compress-Archive -Path "$release/*" -DestinationPath $Output -Force
