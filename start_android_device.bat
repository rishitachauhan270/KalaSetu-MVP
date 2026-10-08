@echo off
setlocal EnableDelayedExpansion
REM ======================================================================
REM  DEVELOPMENT ONLY - run KalaSetu on a physical Android phone (USB).
REM
REM  The phone reaches the backend through an adb reverse tunnel:
REM    phone 127.0.0.1:8000 -> adb reverse -> PC 127.0.0.1:8000 -> Docker
REM  The tunnel lives only as long as the phone's adb connection: it is
REM  silently dropped when the cable is re-plugged, the phone reconnects
REM  or the adb server restarts (login then fails with "Connection
REM  refused ... 127.0.0.1:8000"). This script checks every link of that
REM  path before starting the app, so just run it again in those cases.
REM
REM  Usage:  start_android_device.bat [device-id]
REM          (without a device id, the first connected device is used)
REM ======================================================================
cd /d "%~dp0"

REM --- adb: on PATH, or the default Android SDK location -----------------
where adb >nul 2>nul
if !errorlevel!==0 (
    set "ADB=adb"
) else (
    set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
    if not exist "!ADB!" (
        echo [ERROR] adb not found on PATH or in %LOCALAPPDATA%\Android\Sdk\platform-tools.
        goto :fail
    )
)

REM --- 1. Backend --------------------------------------------------------
echo [1/5] Starting the backend ^(docker compose up -d^)...
docker compose up -d
if errorlevel 1 (
    echo [ERROR] docker compose failed. Is Docker Desktop running?
    goto :fail
)

echo [2/5] Waiting for http://127.0.0.1:8000/api/health ...
set /a TRIES=0
:wait_backend
curl -s -f -m 3 http://127.0.0.1:8000/api/health >nul 2>nul
if not errorlevel 1 goto :backend_ok
set /a TRIES+=1
if !TRIES! geq 60 (
    echo [ERROR] The backend is not answering on port 8000 after 2 minutes.
    echo         Check: docker compose logs backend
    goto :fail
)
timeout /t 2 /nobreak >nul
goto :wait_backend
:backend_ok
echo       Backend is healthy on the PC.

REM --- 2. Phone ----------------------------------------------------------
echo [3/5] Looking for the phone ^(USB debugging must be allowed^)...
"%ADB%" start-server >nul 2>nul
set "DEVICE=%~1"
if not defined DEVICE (
    for /f "usebackq skip=1 tokens=1,2" %%a in (`"%ADB%" devices`) do (
        if "%%b"=="device" if not defined DEVICE set "DEVICE=%%a"
    )
)
if not defined DEVICE (
    echo [ERROR] No authorized Android device found. Connect the phone, unlock it
    echo         and accept the "Allow USB debugging" prompt, then run this again.
    goto :fail
)
echo       Using device %DEVICE%.

REM --- 3. Tunnel ---------------------------------------------------------
echo [4/5] adb reverse tcp:8000 tcp:8000 ...
"%ADB%" -s %DEVICE% reverse tcp:8000 tcp:8000 >nul
"%ADB%" -s %DEVICE% reverse --list | findstr /c:"tcp:8000 tcp:8000" >nul
if errorlevel 1 (
    echo [ERROR] The adb reverse tunnel could not be created on %DEVICE%.
    goto :fail
)
echo       Tunnel active.

REM The decisive check: does the backend answer FROM THE PHONE?
"%ADB%" -s %DEVICE% shell "(printf 'GET /api/health HTTP/1.0\r\n\r\n'; sleep 2) | nc 127.0.0.1 8000" 2>nul | findstr /c:"healthy" >nul
if errorlevel 1 (
    echo [WARN] Could not confirm the backend from the phone itself ^(its shell
    echo        may lack "nc"^). Continuing - the tunnel itself is active.
) else (
    echo       The phone reaches the backend through the tunnel.
)

REM --- 4. App ------------------------------------------------------------
REM Local demo values (git-ignored demo_config.json), if present.
set "DEMO_CONFIG="
if exist "demo_config.json" (
    set "DEMO_CONFIG=--dart-define-from-file=demo_config.json"
) else (
    echo [WARN] demo_config.json not found - the Aadhaar demo login has no number.
    echo        Copy demo_config.example.json to demo_config.json and fill it in.
)
echo [5/5] flutter run -d %DEVICE% --dart-define=USE_ADB_REVERSE=true !DEMO_CONFIG!
echo       ^(If the cable is re-plugged or adb restarts, run this script again.^)
call flutter run -d %DEVICE% --dart-define=USE_ADB_REVERSE=true !DEMO_CONFIG!
goto :eof

:fail
pause
exit /b 1
