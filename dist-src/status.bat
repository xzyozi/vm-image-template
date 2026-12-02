@echo off
setlocal
rem Show the VM status
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" -Action status %*
echo.
pause
