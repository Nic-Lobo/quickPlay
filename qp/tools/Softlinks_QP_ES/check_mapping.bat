@echo off
rem Compares system_name_mapping.csv with <QuickPlay>\dats\systems.dat
rem and lists systems that do not match (e.g. after renaming a system). Changes nothing.
title Check mapping
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check_mapping.ps1" %*
echo.
pause
