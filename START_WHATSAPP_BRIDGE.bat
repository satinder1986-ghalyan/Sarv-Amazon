@echo off
title SARV Local WhatsApp Bridge (Port 3080)
cd /d "%~dp0"

where node >nul 2>nul
if errorlevel 1 (
    echo [ERROR] Node.js not installed. Download LTS from https://nodejs.org/
    pause
    exit /b 1
)

if exist "C:\Program Files\Google\Chrome\Application\chrome.exe" set PUPPETEER_SKIP_DOWNLOAD=true
if exist "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe" set PUPPETEER_SKIP_DOWNLOAD=true
if exist "%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe" set PUPPETEER_SKIP_DOWNLOAD=true
if exist "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" set PUPPETEER_SKIP_DOWNLOAD=true
if exist "C:\Program Files\Microsoft\Edge\Application\msedge.exe" set PUPPETEER_SKIP_DOWNLOAD=true

if not exist "node_modules" (
    echo Installing WhatsApp bridge packages (first time only)...
    call npm.cmd install --no-audit --no-fund
    if errorlevel 1 (
        echo [ERROR] npm install failed. Check internet connection.
        pause
        exit /b 1
    )
)

echo.
echo Starting SARV Local WhatsApp Bridge on http://127.0.0.1:3080 ...
echo Keep this window minimized while using Barcode Software.
echo.
node server.js
pause
