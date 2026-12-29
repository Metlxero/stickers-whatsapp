@echo off
rem Instala Stickers WhatsApp. Haz doble clic en este archivo.
chcp 65001 >nul
title Instalar Stickers WhatsApp
if not exist "%~dp0instaladores\windows.ps1" (
  echo Primero extrae el ZIP: clic derecho, "Extraer todo", y abre este archivo desde la carpeta nueva.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0instaladores\windows.ps1"
pause
