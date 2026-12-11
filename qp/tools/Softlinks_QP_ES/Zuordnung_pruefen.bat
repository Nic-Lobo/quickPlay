@echo off
rem Compares Systemnamen_Zuordnung.csv with <QuickPlay>\dats\systems.dat
rem and lists systems that do not match (e.g. after renaming a system). Changes nothing.
title Zuordnung pruefen
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Zuordnung_pruefen.ps1" %*
echo.
pause
