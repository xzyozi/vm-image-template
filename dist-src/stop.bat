@echo off
setlocal
rem Stop the VM
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" -Action stop %*
echo.
pause
