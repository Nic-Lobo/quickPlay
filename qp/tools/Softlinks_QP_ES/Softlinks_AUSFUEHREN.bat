@echo off
rem Legt die Links an. Vorher ES-DE und QuickPlay schliessen!
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Softlinks_anlegen.ps1" -Ausfuehren %*
pause
