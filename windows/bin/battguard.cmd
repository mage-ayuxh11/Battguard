@echo off
if "%~1"=="" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\status.ps1"
    exit /b %ERRORLEVEL%
)
if /I "%~1"=="status" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\status.ps1"
    exit /b %ERRORLEVEL%
)
if /I "%~1"=="report" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\report.ps1" %2 %3 %4 %5 %6 %7 %8 %9
    exit /b %ERRORLEVEL%
)
echo Usage: battguard [status ^| report [--open] [--out PATH] [--json]]
exit /b 1
