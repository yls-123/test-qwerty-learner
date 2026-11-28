@echo off
setlocal

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" %*
set "start_exit_code=%ERRORLEVEL%"

if not "%start_exit_code%"=="0" (
    echo.
    echo Startup failed with exit code %start_exit_code%.
    echo Review the messages above, then press any key to close this window.
    pause >nul
)

exit /b %start_exit_code%
