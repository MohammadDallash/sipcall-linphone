@echo off
rem sipcall for Windows: runs sipcall.ps1 in Windows PowerShell, which has System.Speech for --say.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0sipcall.ps1" %*
