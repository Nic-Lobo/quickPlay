@echo off
setlocal
rem QuickPlay tool: creates mix images (snaps + boxes + carts) with miximages.py
rem in the folder one level above the given screenshot folder.
rem Tool dialog: Supports Parameters on, parameter: "%%MEDIADIR:Screenshots%%"
title Create MixImages
if "%~1"=="" goto :NOARG
for %%I in ("%~1\..") do set "BASE=%%~fI"
echo Media folder: "%BASE%"
echo.
if not exist "%BASE%\mix3images\" goto :RUN
echo WARNING: the folder mix3images already exists.
echo Existing images with the same name will be overwritten.
echo.
choice /c YN /m "Continue anyway"
if errorlevel 2 goto :CANCEL
echo.
:RUN
set "PY=python"
where py >nul 2>&1 && set "PY=py -3"
%PY% "%~dp0miximages.py" "%BASE%"
echo.
pause
exit /b 0
:CANCEL
echo Cancelled, nothing was changed.
pause
exit /b 0
:NOARG
echo No folder given. Please start it as a QuickPlay tool
echo with the parameter "%%MEDIADIR:Screenshots%%".
pause
exit /b 1
