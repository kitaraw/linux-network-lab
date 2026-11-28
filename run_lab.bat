@echo off
setlocal
chcp 65001 >nul

cd /d "%~dp0"

echo ================================================
echo   DO2 LinuxNetwork - lab launcher
echo ================================================
echo.
echo Starting lab.ps1. The first run may take some time:
echo Ubuntu box will be downloaded and virtual machines will be created.
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0lab.ps1" %*

if errorlevel 1 (
    echo.
    echo [ERROR] Lab finished with an error.
    echo Check the output above and press any key to exit.
    pause >nul
    endlocal
    exit /b 1
)

echo.
echo [OK] Lab finished.
echo Report: src\report.md
echo Screenshots: src\images\partN\*.png
echo.
pause
endlocal
