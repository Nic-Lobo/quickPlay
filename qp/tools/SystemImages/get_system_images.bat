@echo off
setlocal
rem QuickPlay tool: system images for the media panel from the ES-DE theme
rem (ESDir in tools\paths.ini). Converts them to PNG (grey background) in
rem <QuickPlay>\images\SysImages and enters them as SysImage in dats\MediaPanelCfg.ini.
rem Needs Python 3 with Pillow (pip install Pillow).
title Get System Images
set "PY="
python -c "import PIL" >nul 2>&1 && set "PY=python"
if not defined PY py -3 -c "import PIL" >nul 2>&1 && set "PY=py -3"
if not defined PY goto :NOPIL
%PY% "%~dp0get_system_images.py" %*
echo.
pause
exit /b 0
:NOPIL
echo Python 3 with Pillow was not found.
echo Install Python 3 and then run:  pip install Pillow
pause
exit /b 1
