@echo off
rem HarfScan over the internet: a Cloudflare quick tunnel to the server on
rem this PC (http://localhost:8000). It waits for the server, opens the
rem tunnel over HTTP/2, retries by itself and shows the https address.
rem
rem The https://...trycloudflare.com address is NEW every time the tunnel
rem starts: type it in the app under Settings > Server address > Save & test.
rem On the same Wi-Fi the app finds the laptop by itself, without the tunnel.
rem Anyone who has the address can use this server (and its Gemini quota),
rem so share it only with people you trust. Close this window to stop it.
title HarfScan tunnel (close this window to stop it)
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_tunnel.ps1"
echo.
pause
