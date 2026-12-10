@echo off
rem Analysiert alle ROMData.dat und schreibt Softlinks_Analyse.csv. Aendert nichts.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Softlinks_anlegen.ps1" -AlleAnalysieren %*
pause
