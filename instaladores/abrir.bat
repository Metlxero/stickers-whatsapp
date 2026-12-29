@echo off
rem Abre la pagina. Cierra esta ventana para apagarla.
chcp 65001 >nul
title Stickers WhatsApp - cierra esta ventana para apagarla
cd /d "%~dp0"
"herramientas\python\python.exe" -X utf8 web.py
if errorlevel 1 pause
