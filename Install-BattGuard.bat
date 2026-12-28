@echo off
title BattGuard Installer (v2.0.2)
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
echo Installing BattGuard v2.0.2 (SHA256 integrity-verified)...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:BATTGUARD_REF='v2.0.2'; irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/install.ps1 | iex"
echo.
pause
