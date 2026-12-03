@echo off
setlocal
cd /d "%~dp0"

if not exist "%~dp0WinOma_Scan.ps1" (
    echo [ERROR] WinOma_Scan.ps1 not found.
    echo Right-click the ZIP file and select "Extract All..." before running run.bat.
    echo.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Unblock-File -Path '%~dp0WinOma_Scan.ps1' -ErrorAction SilentlyContinue"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0WinOma_Scan.ps1" %*
