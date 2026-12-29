@echo off
rem Instala Stickers WhatsApp. Haz doble clic en este archivo.
rem Este archivo basta: si no encuentra al lado el resto del programa, lo descarga.
chcp 65001 >nul
title Instalar Stickers WhatsApp
setlocal
set "GUION=%~dp0instaladores\windows.ps1"
set "TEMPORAL="
if exist "%GUION%" goto instalar

echo Descargando el programa...
set "TEMPORAL=%TEMP%\stickers-%RANDOM%%RANDOM%"
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol='Tls12'; $d=$env:TEMPORAL; New-Item -ItemType Directory $d | Out-Null; Invoke-WebRequest -UseBasicParsing 'https://github.com/Metlxero/stickers-whatsapp/archive/refs/heads/pagina-local.zip' -OutFile ($d + '\programa.zip'); Expand-Archive ($d + '\programa.zip') $d"
set "GUION=%TEMPORAL%\stickers-whatsapp-pagina-local\instaladores\windows.ps1"
if exist "%GUION%" goto instalar
echo No se pudo descargar el programa. Revisa la conexion a internet y vuelve a intentarlo.
set "CODIGO=1"
goto fin

:instalar
powershell -NoProfile -ExecutionPolicy Bypass -File "%GUION%" %*
set "CODIGO=%ERRORLEVEL%"

:fin
if defined TEMPORAL rd /s /q "%TEMPORAL%" 2>nul
pause
exit /b %CODIGO%
