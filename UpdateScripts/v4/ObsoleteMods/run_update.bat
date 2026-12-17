@echo off
REM run_update.bat  (Obsolete mod cleanup)
REM Replaces / removes classnames from removed mods and strips their addon dependencies.
title GOL Framework - Obsolete mod cleanup

echo ====================================================================
echo  GOL Framework - Obsolete mod cleanup
echo ====================================================================
echo  1. Enter the mission folder (or a folder with many missions)
echo  2. Choose [R] Report only to preview, or [A] Apply to update
echo  3. Every change is listed on screen and saved to:
echo       %~dp0Logs\   (.log = readable, .csv = Excel)
echo     Changed files are backed up to:
echo       %~dp0Backups\
echo ====================================================================

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Remove-ObsoleteMods.ps1"

echo.
if errorlevel 1 echo Finished with errors - see the newest log in "%~dp0Logs"
if not errorlevel 1 echo Finished.
echo Press any key to exit...
pause >nul
