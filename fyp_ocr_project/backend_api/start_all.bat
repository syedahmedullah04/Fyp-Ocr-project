@echo off
rem Starts the HarfScan server and the internet tunnel, each in its own
rem window. On the same Wi-Fi the tunnel is not needed (the app finds the
rem laptop by itself); it is for using the app over mobile data.
cd /d "%~dp0"
start "HarfScan OCR server" "%~dp0start_server.bat"
start "HarfScan tunnel" "%~dp0start_tunnel.bat"
