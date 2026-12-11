@echo off
rem QuickPlay tool: softlinks QuickPlay <-> ES-DE for the list selected in QuickPlay only.
rem Shows the test run first, then asks whether to carry it out.
rem Tool dialog: Supports Parameters on, parameter: "%%ROMDATA%%"
title Softlinks QuickPlay - ES-DE
if "%~1"=="" goto :NOARG
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0create_softlinks.ps1" -Folder "%~1" -Ask
echo.
pause
exit /b 0
:NOARG
echo No list given. Please start it as a QuickPlay tool
echo with the parameter "%%ROMDATA%%".
pause
exit /b 1
