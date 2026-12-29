@echo off
setlocal
set "SCRIPT_DIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%push.ps1" %*
if not "%ERRORLEVEL%"=="0" (
    echo.
    echo [!] Push exited with code %ERRORLEVEL%.
    pause
)
endlocal