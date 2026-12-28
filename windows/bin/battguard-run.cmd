@echo off
setlocal EnableDelayedExpansion
if "%~1"=="" (
    echo Usage: battguard-run [--force] ^<command^>
    exit /b 1
)
if /i "%~1"=="--force" (
    shift
    if "%~1"=="" (
        echo Usage: battguard-run [--force] ^<command^>
        exit /b 1
    )
    set "ARGS="
    :loop
    if "%~1"=="" goto :run_forced
    set "ARGS=!ARGS! %1"
    shift
    goto :loop
    :run_forced
    !ARGS!
    exit /b %ERRORLEVEL%
)
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\check-ac.ps1"
if errorlevel 1 exit /b 1
%*
exit /b %ERRORLEVEL%
