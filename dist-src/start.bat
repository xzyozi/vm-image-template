@echo off
setlocal
rem Start the VM
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" -Action start %*
echo.
pause
