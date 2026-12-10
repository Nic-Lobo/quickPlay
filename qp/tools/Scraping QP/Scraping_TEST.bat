@echo off
rem Testlauf: zeigt, was angelegt wuerde. Aendert nichts.
chcp 65001 >nul
set PYTHONUTF8=1
where py >nul 2>&1
if %errorlevel%==0 goto :py
python "%~dp0Scraping_QP.py" %*
goto :ende
:py
py -3 "%~dp0Scraping_QP.py" %*
:ende
pause
