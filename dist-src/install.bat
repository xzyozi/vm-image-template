@echo off
setlocal
rem Import the VM into VirtualBox and start it
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" -Action install %*
echo.
pause
