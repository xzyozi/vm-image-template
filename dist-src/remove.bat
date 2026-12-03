@echo off
setlocal
rem Delete the VM (asks for confirmation first)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" -Action remove %*
echo.
pause
