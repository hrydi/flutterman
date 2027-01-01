# Mengemas build release Windows menjadi zip (dipakai auto-update) dan installer.
# Menyertakan runtime Visual C++ supaya berjalan di PC yang belum memasangnya.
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
New-Item -ItemType Directory -Force $Output | Out-Null

# Isi zip harus tetap di tingkat teratas: auto-update versi lama mengharapkannya.
Compress-Archive -Path "$release/*" -DestinationPath "$Output/flutterman-windows-x64.zip" -Force

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6", "${env:ProgramFiles(x86)}\Inno Setup 6") |
    ForEach-Object { Join-Path $_ 'ISCC.exe' } | Where-Object { Test-Path $_ } |
    Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 belum terpasang.' }
$version = (Select-String -Path pubspec.yaml -Pattern '^version: *([0-9.]+)').Matches[0].Groups[1].Value
& $iscc /Qp "/DAppVersion=$version" "/O$((Resolve-Path $Output).Path)" installer/flutterman.iss
if ($LASTEXITCODE -ne 0) { throw 'Installer gagal dibuat.' }
