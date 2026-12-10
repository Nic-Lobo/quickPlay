@echo off
rem QuickPlay tool: opens the folder one level above the given folder.
rem Tool dialog: Supports Parameters on, parameter: "%%MEDIADIR:Screenshots%%"
rem (change the tab name as needed).
if "%~1"=="" exit /b 1
for %%I in ("%~1\..") do explorer "%%~fI"
