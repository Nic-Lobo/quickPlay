@echo off
rem QuickPlay tool: which games of the selected list have which media (summary, optional CSV).
rem Tool dialog: Supports Parameters on, parameters: "%%ROMDATADIR%%" "%%MEDIADIR:Screenshots%%"
title Missing Media
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0missing_media.ps1" -List "%~1" -Media "%~2"
echo.
pause
