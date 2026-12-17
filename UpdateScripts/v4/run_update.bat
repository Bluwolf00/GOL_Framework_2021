@echo off
REM run_update.bat  (Framework 4)
REM Full mission update: copy this v4 folder into the mission root and run this file.
title GOL Framework 4 - Mission update

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Master-Update.ps1"

echo.
if errorlevel 1 echo Finished with errors - see the newest log in "%~dp0Logs"
if not errorlevel 1 echo Finished.
echo Press any key to exit...
pause >nul
