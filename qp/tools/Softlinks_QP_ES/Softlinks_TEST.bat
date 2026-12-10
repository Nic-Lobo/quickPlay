@echo off
rem Testlauf: zeigt, welche Links angelegt wuerden. Aendert nichts.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Softlinks_anlegen.ps1" %*
pause
