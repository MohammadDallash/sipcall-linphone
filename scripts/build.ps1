# Build the patched libre + baresip on Windows (x64, MSVC).
#
#   powershell -ExecutionPolicy Bypass -File scripts\build.ps1
#
# Builds a static baresip.exe (all modules compiled in, as upstream does on Windows) with Opus,
# into build\win\out. Follows baresip's own Windows CI: MSVC + Ninja, libre next to baresip,
# OpenSSL from the Shining Light installer. Needs, once:
#   winget install Microsoft.VisualStudio.2022.BuildTools --override "--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
#   winget install Git.Git
#   winget install ShiningLight.OpenSSL.Dev
# The patches were made for 4.12.0.
$ErrorActionPreference = 'Stop'

$Version = if ($env:VERSION) { $env:VERSION } else { '4.12.0' }
$OpusVersion = '1.5.2'
$Root = Split-Path -Parent $PSScriptRoot
$Work = Join-Path $Root 'build\win'
$Out = Join-Path $Work 'out'

function Fail([string]$msg) { Write-Host "build.ps1: $msg" -ForegroundColor Red; exit 1 }
function Run([string]$exe) {
	& $exe @args
	if ($LASTEXITCODE -ne 0) { Fail "$exe $($args -join ' ') failed (exit $LASTEXITCODE)" }
}

# MSVC environment: import what vcvars64.bat sets into this PowerShell session.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { Fail 'Visual Studio Build Tools are missing (see the top of this script)' }
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { Fail 'Visual Studio has no C++ tools; add the "Desktop development with C++" workload' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
cmd /c "`"$vcvars`" >nul && set" | ForEach-Object {
	if ($_ -match '^([^=]+)=(.*)$') { Set-Item -Path "env:$($Matches[1])" -Value $Matches[2] }
}

foreach ($tool in 'cl', 'cmake', 'ninja', 'git', 'curl.exe', 'tar') {
	if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
		Fail "$tool is missing. cmake and ninja come with the C++ workload's recommended components; git: winget install Git.Git"
	}
}

$OpenSSL = if ($env:OPENSSL_ROOT_DIR) { $env:OPENSSL_ROOT_DIR } else { Join-Path $env:ProgramFiles 'OpenSSL-Win64' }
if (-not (Test-Path (Join-Path $OpenSSL 'include\openssl\ssl.h'))) {
	Fail "OpenSSL development files not found in $OpenSSL (winget install ShiningLight.OpenSSL.Dev, or set OPENSSL_ROOT_DIR)"
}

New-Item -ItemType Directory -Force -Path $Work | Out-Null
Set-Location $Work

function Fetch([string]$url, [string]$dir) { # -> fresh .\<dir>
	if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
	$tgz = "$dir.tar.gz"
	Run curl.exe -fsSL $url -o $tgz
	$top = (tar -tzf $tgz | Select-Object -First 1).Split('/')[0]
	if (Test-Path $top) { Remove-Item -Recurse -Force $top }
	Run tar -xzf $tgz
	Remove-Item $tgz
	if ($top -ne $dir) { Rename-Item $top $dir }
}

function Patch([string]$dir, [string]$prefix) {
	# Its own repository, so git apply works on it even inside this project's checkout.
	Run git -C $dir init -q
	foreach ($p in Get-ChildItem (Join-Path $Root "patches\$prefix-*.patch")) {
		Write-Host "== applying $($p.Name)"
		Run git -C $dir apply --ignore-whitespace -p1 $p.FullName
	}
}

# baresip's CMake finds libre in ..\re, as in its CI.
Fetch "https://github.com/baresip/re/archive/refs/tags/v$Version.tar.gz" 're'
Patch 're' 'libre'
Fetch "https://github.com/baresip/baresip/archive/refs/tags/v$Version.tar.gz" 'baresip'
Patch 'baresip' 'baresip'
Fetch "https://downloads.xiph.org/releases/opus/opus-$OpusVersion.tar.gz" 'opus'

$common = @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', "-DOPENSSL_ROOT_DIR=$OpenSSL")

Write-Host '== building opus'
$opusPrefix = Join-Path $Work 'opus-install'
Run cmake -S opus -B opus\build @common -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_PROGRAMS=OFF `
	-DOPUS_BUILD_TESTING=OFF "-DCMAKE_INSTALL_PREFIX=$opusPrefix"
Run cmake --build opus\build
Run cmake --install opus\build

Write-Host '== building libre'
Run cmake -S re -B re\build @common
Run cmake --build re\build --target re

Write-Host '== building baresip'
$reDir = Join-Path $Work 're'
Push-Location baresip
# The module list comes out on stderr; with 'Stop', Windows PowerShell would treat that as an error.
$ErrorActionPreference = 'Continue'
$cfg = cmake -S . -B build @common "-Dre_DIR=$reDir\cmake" "-DRE_INCLUDE_DIR=$reDir\include" `
	"-DRE_LIBRARY=$reDir\build\re-static.lib" "-DOPUS_HINTS=$opusPrefix" 2>&1 | ForEach-Object { "$_" }
$ErrorActionPreference = 'Stop'
$cfg | Write-Host
if ($LASTEXITCODE -ne 0) { Pop-Location; Fail 'configuring baresip failed' }
Run cmake --build build --target baresip_exe
Pop-Location

# Static build: the modules are inside baresip.exe, so check what CMake compiled in.
$detected = ($cfg | Select-String 'MODULES_DETECTED=(.*)').Matches.Groups[1].Value -split ';'
foreach ($m in 'opus', 'ice', 'srtp', 'aufile', 'ctrl_tcp', 'rtcpsummary', 'wasapi', 'wincons') {
	if ($detected -notcontains $m) { Fail "module $m was not built" }
}

if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
New-Item -ItemType Directory -Path $Out | Out-Null
Copy-Item baresip\build\baresip.exe $Out
# Shining Light's OpenSSL is a DLL build; ship its DLLs next to baresip.exe.
Copy-Item (Join-Path $OpenSSL 'bin\libssl-*.dll'), (Join-Path $OpenSSL 'bin\libcrypto-*.dll') $Out

Write-Host "== done: $Out"
Get-ChildItem $Out | Format-Table Name, Length
