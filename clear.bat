@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul
cd /d "%~dp0"

if /I "%~1"=="all" goto delete_all

echo ================================================
echo   DO2 LinuxNetwork - очистка скриншотов
echo ================================================
echo.
echo [1] Удалить только лишние PNG, не указанные в src\report.md
echo [2] Удалить все PNG из src\images
echo.
choice /C 12 /N /M "Выбор: "
if errorlevel 2 goto delete_all
goto delete_unused

:delete_unused
set "COUNT=0"
for /r "%~dp0src\images" %%F in (*.png) do (
    findstr /L /C:"%%~nxF" "%~dp0src\report.md" >nul 2>&1
    if errorlevel 1 (
        del /q "%%~fF" >nul 2>&1
        set /a COUNT+=1
    )
)
echo.
echo Удалено лишних PNG: %COUNT%
echo Файлы, используемые report.md, сохранены.
goto done

:delete_all
echo.
echo ВНИМАНИЕ: будут удалены все PNG внутри src\images.
choice /C YN /N /M "Продолжить? [Y/N]: "
if errorlevel 2 goto cancelled
set "COUNT=0"
for /r "%~dp0src\images" %%F in (*.png) do (
    del /q "%%~fF" >nul 2>&1
    set /a COUNT+=1
)
echo.
echo Удалено PNG: %COUNT%
echo Текстовый отчёт сохранён, но ссылки на изображения будут пустыми.
goto done

:cancelled
echo Очистка отменена.
goto done

:done
echo.
pause
endlocal
