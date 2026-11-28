@echo off
setlocal

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0package-windows.ps1" %*
set "package_exit_code=%ERRORLEVEL%"

if not "%package_exit_code%"=="0" (
    echo.
    echo Packaging failed with exit code %package_exit_code%.
    pause >nul
)

exit /b %package_exit_code%
