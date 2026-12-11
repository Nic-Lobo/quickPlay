@echo off
rem Test run: shows which links would be created. Changes nothing.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0create_softlinks.ps1" %*
pause
