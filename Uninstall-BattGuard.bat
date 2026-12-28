@echo off
title BattGuard Uninstaller (v2.0.2)
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
echo Uninstalling BattGuard v2.0.2...
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/uninstall.ps1 | iex"
echo.
pause
