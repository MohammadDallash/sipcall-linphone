# Install sipcall plus the patched baresip on Windows, into %LOCALAPPDATA%\sipcall.
#
#   powershell -ExecutionPolicy Bypass -File scripts\install.ps1      (after scripts\build.ps1)
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$Src = Join-Path $Root 'build\win\out'
$Dest = Join-Path $env:LOCALAPPDATA 'sipcall'
$Bin = Join-Path $Dest 'bin'
$BaresipDir = Join-Path $Dest 'baresip'
$BaseConf = Join-Path $env:USERPROFILE '.baresip'

if (-not (Test-Path (Join-Path $Src 'baresip.exe'))) {
	Write-Host 'install.ps1: run scripts\build.ps1 first' -ForegroundColor Red
	exit 1
}
Write-Host "== installing from $Src"

if (Test-Path $BaresipDir) { Remove-Item -Recurse -Force $BaresipDir }
New-Item -ItemType Directory -Force -Path $BaresipDir, $Bin | Out-Null
Copy-Item (Join-Path $Src '*') $BaresipDir
Copy-Item (Join-Path $Root 'bin\sipcall.ps1'), (Join-Path $Root 'bin\sipcall.cmd') $Bin
# Files copied from another computer or a download are blocked from running; these are ours.
Get-ChildItem $Bin, $BaresipDir | Unblock-File

# baresip writes a default config on its first run; sipcall starts from that.
if (-not (Test-Path (Join-Path $BaseConf 'config'))) {
	Write-Host "== creating $BaseConf\config"
	$hadAccounts = Test-Path (Join-Path $BaseConf 'accounts')
	& (Join-Path $BaresipDir 'baresip.exe') -f $BaseConf -t 1 *> $null
	# Drop the template accounts file it writes: sipcall takes the password from Credential Manager.
	if (-not $hadAccounts) { Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $BaseConf 'accounts') }
}

# Edit the registry value directly: [Environment]::SetEnvironmentVariable would turn the user's
# PATH into a plain string and stop entries like %USERPROFILE%\... from expanding.
$envKey = Get-Item 'HKCU:\Environment'
$userPath = [string]$envKey.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
if (($userPath -split ';') -notcontains $Bin) {
	$newPath = (@($userPath.TrimEnd(';'), $Bin) | Where-Object { $_ }) -join ';'
	Set-ItemProperty -Path 'HKCU:\Environment' -Name Path -Value $newPath -Type ExpandString
	# Setting any user variable this way tells Explorer to reload the environment for new terminals.
	[Environment]::SetEnvironmentVariable('SIPCALL_INSTALL', '1', 'User')
	[Environment]::SetEnvironmentVariable('SIPCALL_INSTALL', $null, 'User')
	Write-Host "== added $Bin to your PATH (open a new terminal to use it)"
}

Write-Host '== installed:'
Write-Host "   $Bin\sipcall.cmd"
Write-Host "   $BaresipDir"
