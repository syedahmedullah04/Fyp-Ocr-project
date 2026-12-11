@echo off
rem ======================================================================
rem  HarfScan - run all tests with one double-click
rem    1. close OneDrive (it locks frontend_app\build, "flutter test" fails)
rem    2. delete frontend_app\build
rem    3. app tests:    flutter test                         (frontend_app)
rem    4. server tests: python -m unittest ... -v            (backend_api)
rem    5. start OneDrive again
rem    6. summary: App X/X pass, Server Y/Y pass
rem ======================================================================
setlocal
cd /d "%~dp0"
title HarfScan - all tests
set "APPLOG=%TEMP%\harfscan_app_tests.txt"
set "SRVLOG=%TEMP%\harfscan_server_tests.txt"
if exist "%APPLOG%" del /q "%APPLOG%"
if exist "%SRVLOG%" del /q "%SRVLOG%"

echo.
echo [1/5] Closing OneDrive (it locks the build folder) ...
taskkill /f /im OneDrive.exe >nul 2>&1
timeout /t 2 /nobreak >nul

echo [2/5] Deleting frontend_app\build ...
if exist "frontend_app\build" rmdir /s /q "frontend_app\build"

echo [3/5] App tests (flutter test) - this takes 1-2 minutes ...
echo ----------------------------------------------------------------------
pushd frontend_app
powershell -NoProfile -ExecutionPolicy Bypass -Command "cmd /c 'flutter test --reporter expanded 2>&1' | Tee-Object -FilePath $env:APPLOG"
popd

echo.
echo [4/5] Server tests (python unittest) ...
echo ----------------------------------------------------------------------
pushd backend_api
set "PYTHONIOENCODING=utf-8"
venv\Scripts\python -m unittest test_correction test_book_tools test_api_key -v > "%SRVLOG%" 2>&1
type "%SRVLOG%"
popd

echo.
echo [5/5] Starting OneDrive again ...
if exist "%LOCALAPPDATA%\Microsoft\OneDrive\OneDrive.exe" (
  start "" "%LOCALAPPDATA%\Microsoft\OneDrive\OneDrive.exe" /background
) else if exist "%ProgramFiles%\Microsoft OneDrive\OneDrive.exe" (
  start "" "%ProgramFiles%\Microsoft OneDrive\OneDrive.exe" /background
)

rem ---- Summary (counts read from the two logs) ----
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$app = Get-Content $env:APPLOG -ErrorAction SilentlyContinue | Select-String '^\d\d:\d\d \+(\d+)(?: ~\d+)?(?: -(\d+))?:' | Select-Object -Last 1;" ^
  "if ($app) { $p = [int]$app.Matches[0].Groups[1].Value; $f = 0; if ($app.Matches[0].Groups[2].Success) { $f = [int]$app.Matches[0].Groups[2].Value };" ^
  "  $appLine = 'App:    ' + $p + '/' + ($p + $f) + ' pass' } else { $f = 1; $appLine = 'App:    tests could not run (see the output above)' };" ^
  "$srv = Get-Content $env:SRVLOG -Raw -ErrorAction SilentlyContinue; $ran = [regex]::Match([string]$srv, 'Ran (\d+) test');" ^
  "if ($ran.Success) { $t = [int]$ran.Groups[1].Value; $bad = 0; foreach ($m in [regex]::Matches($srv, '(?:failures|errors)=(\d+)')) { $bad += [int]$m.Groups[1].Value };" ^
  "  $srvLine = 'Server: ' + ($t - $bad) + '/' + $t + ' pass' } else { $bad = 1; $srvLine = 'Server: tests could not run (see the output above)' };" ^
  "Write-Host ''; Write-Host '======================================================================';" ^
  "Write-Host '  SUMMARY'; Write-Host ('  ' + $appLine) -ForegroundColor $(if ($f -eq 0) {'Green'} else {'Red'});" ^
  "Write-Host ('  ' + $srvLine) -ForegroundColor $(if ($bad -eq 0) {'Green'} else {'Red'});" ^
  "Write-Host '======================================================================'"

echo.
pause
