@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

set "VM=%~1"
if "%VM%"=="" set "VM=ws1"

echo Подключение к VM %VM%...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0lab.ps1" attach "%VM%"

endlocal
