@echo off
rem sipcall for Windows: runs the internal script in Windows PowerShell, which has System.Speech for --say.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0sipcall-core.ps1" %*
