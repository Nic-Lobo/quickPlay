@echo off
rem QuickPlay tool: starts ES-DE directly in the system of the selected game.
rem Tool dialog: Supports Parameters on, parameter: "%%SYSTEM%%"
rem The QuickPlay system is translated to the ES-DE short name with
rem Systemnamen_Zuordnung.csv (columns QP_neu / QP_alt / ES_name).
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0start_esde.ps1" -System "%~1"
