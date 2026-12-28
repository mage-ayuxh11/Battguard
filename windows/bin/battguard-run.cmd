@echo off
setlocal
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
    set "BG_ARGS="
    :loop
    if "%~1"=="" goto :run_forced
    set BG_ARGS=%BG_ARGS% %1
    shift
    goto :loop
    :run_forced
    %BG_ARGS%
    exit /b %ERRORLEVEL%
)
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\check-ac.ps1"
if errorlevel 1 exit /b 1
%*
exit /b %ERRORLEVEL%
