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

if (Test-Path $BaresipDir) {
	$runningBaresip = Get-CimInstance Win32_Process -Filter "Name = 'baresip.exe'" |
		Where-Object { $_.ExecutablePath -and $_.ExecutablePath -ieq (Join-Path $BaresipDir 'baresip.exe') }
	if ($runningBaresip) { throw 'Close sipcall calls before installing; baresip.exe is still running.' }
	Remove-Item -Recurse -Force $BaresipDir
}
New-Item -ItemType Directory -Force -Path $BaresipDir, $Bin | Out-Null
Copy-Item (Join-Path $Src '*') $BaresipDir
Copy-Item (Join-Path $Root 'bin\sipcall-core.ps1'), (Join-Path $Root 'bin\sipcall.cmd') $Bin
# Remove the old script name so PowerShell resolves the .cmd launcher, not sipcall.ps1.
Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $Bin 'sipcall.ps1')
# Files copied from another computer or a download are blocked from running; these are ours.
Get-ChildItem $Bin, $BaresipDir | Unblock-File

# baresip writes the full default config on startup; sipcall customizes a copy for each call.
$configPath = Join-Path $BaseConf 'config'
$placeholderConfig = '# Base config; sipcall generates a separate config for each call.'
$createConfig = -not (Test-Path $configPath)
if (-not $createConfig -and [IO.File]::ReadAllText($configPath).Trim() -eq $placeholderConfig) {
	Remove-Item -Force $configPath
	$createConfig = $true
}
if ($createConfig) {
	Write-Host "== creating $BaseConf\config"
	New-Item -ItemType Directory -Force -Path $BaseConf | Out-Null
	$processInfo = New-Object System.Diagnostics.ProcessStartInfo
	$processInfo.FileName = Join-Path $BaresipDir 'baresip.exe'
	$processInfo.Arguments = '-f "{0}"' -f $BaseConf
	$processInfo.UseShellExecute = $false
	$processInfo.CreateNoWindow = $true
	$process = [System.Diagnostics.Process]::Start($processInfo)
	try {
		$deadline = (Get-Date).AddSeconds(10)
		while ((Get-Date) -lt $deadline) {
			$process.Refresh()
			if ((Test-Path $configPath) -and (Get-Item $configPath).Length -gt 1024) { break }
			if ($process.HasExited) { break }
			Start-Sleep -Milliseconds 100
		}
		if (-not (Test-Path $configPath) -or (Get-Item $configPath).Length -le 1024) {
			throw "baresip did not write its default config to $configPath"
		}
	} finally {
		$process.Refresh()
		if (-not $process.HasExited) {
			$process.Kill()
			$process.WaitForExit()
		}
		$process.Dispose()
	}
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
