@echo off
rem Creates the links. Close ES-DE and QuickPlay first!
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0create_softlinks.ps1" -Run %*
pause
