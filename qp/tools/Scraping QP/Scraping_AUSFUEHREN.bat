@echo off
rem Legt Arbeitsordner und die Zurueckkopier-Batch an.
chcp 65001 >nul
set PYTHONUTF8=1
where py >nul 2>&1
if %errorlevel%==0 goto :py
python "%~dp0Scraping_QP.py" --ausfuehren %*
goto :ende
:py
py -3 "%~dp0Scraping_QP.py" --ausfuehren %*
:ende
pause
