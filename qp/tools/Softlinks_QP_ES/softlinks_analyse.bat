@echo off
rem Analyses all ROMData.dat and writes softlinks_analysis.csv. Changes nothing.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0create_softlinks.ps1" -AnalyseAll %*
pause
