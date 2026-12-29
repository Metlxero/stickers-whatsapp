# Instala Stickers WhatsApp para el usuario actual, sin permisos de administrador.
# Todo queda en %LOCALAPPDATA%\Stickers WhatsApp. Para actualizar, ejecútalo otra vez.
param([switch]$SinAbrir)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # con la barra de progreso, las descargas van mucho más lentas
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Origen = Split-Path -Parent $PSScriptRoot
$Destino = Join-Path $env:LOCALAPPDATA 'Stickers WhatsApp'
$Bin = Join-Path $Destino 'herramientas\bin'
$Python = Join-Path $Destino 'herramientas\python'
$Temporal = Join-Path ([IO.Path]::GetTempPath()) ('stickers-instalar-' + [Guid]::NewGuid().ToString('N'))

$PythonUrl = 'https://www.python.org/ftp/python/3.15.3/python-3.15.3-embeddable-amd64.zip'
$PythonSha = '128d515db544b8ed8a94258562479612db6aff4655cf94248fdd7014685bc2d0'
$FfmpegUrl = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
$YtdlpUrl = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download'

function Get-Texto($Url) {
    $r = (Invoke-WebRequest -UseBasicParsing -Uri $Url).Content
    if ($r -is [byte[]]) { $r = [Text.Encoding]::ASCII.GetString($r) }
    return $r
}
function Get-Archivo($Url, $Sha, $Nombre) {
    $ruta = Join-Path $Temporal $Nombre
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $ruta
    if ((Get-FileHash -Algorithm SHA256 -Path $ruta).Hash -ne $Sha.Trim()) {
        throw "La descarga de $Nombre llegó dañada. Vuelve a intentarlo."
    }
    return $ruta
}

try {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Hace falta un Windows de 64 bits.' }
    $arm = (Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture -eq 12
    if ($arm -and [Environment]::OSVersion.Version.Build -lt 22000) {
        throw 'En computadoras con procesador ARM hace falta Windows 11.'
    }
    try {
        $estado = Get-Texto 'http://localhost:8020/api/status'
    } catch { $estado = '' }
    if ($estado -like '*stickers-whatsapp*') { throw 'Stickers WhatsApp está abierto. Cierra su ventana y repite.' }

    New-Item -ItemType Directory -Force -Path $Temporal, $Bin, $Python | Out-Null

    Write-Host '1 de 4  Copiando el programa...'
    Copy-Item -Force -Path (Join-Path $Origen 'sticker.py'), (Join-Path $Origen 'web.py') -Destination $Destino
    Copy-Item -Force -Recurse -Path (Join-Path $Origen 'web') -Destination $Destino
    Copy-Item -Force -Path (Join-Path $PSScriptRoot 'abrir.bat') -Destination $Destino
    # Sin esto, Windows avisaría cada vez que se abre porque vino de internet
    Get-ChildItem -Recurse -File -Path $Destino | Unblock-File

    if (Test-Path (Join-Path $Python 'python.exe')) {
        Write-Host '2 de 4  Python ya estaba.'
    } else {
        Write-Host '2 de 4  Descargando Python...'
        Expand-Archive -Force -Path (Get-Archivo $PythonUrl $PythonSha 'python.zip') -DestinationPath $Python
    }

    if ((Test-Path (Join-Path $Bin 'ffmpeg.exe')) -and (Test-Path (Join-Path $Bin 'ffprobe.exe'))) {
        Write-Host '3 de 4  ffmpeg ya estaba.'
    } else {
        Write-Host '3 de 4  Descargando ffmpeg (unos 120 MB)...'
        $zip = Get-Archivo $FfmpegUrl (Get-Texto "$FfmpegUrl.sha256") 'ffmpeg.zip'
        $carpeta = Join-Path $Temporal 'ffmpeg'
        Expand-Archive -Force -Path $zip -DestinationPath $carpeta
        Get-ChildItem -Recurse -Path $carpeta -Include 'ffmpeg.exe', 'ffprobe.exe' | Copy-Item -Force -Destination $Bin
    }

    Write-Host '4 de 4  Descargando yt-dlp...'
    $linea = (Get-Texto "$YtdlpUrl/SHA2-256SUMS") -split "`n" | Where-Object { $_.Trim() -match '^\S+\s+yt-dlp\.exe$' }
    if (-not $linea) { throw 'No se pudo comprobar la descarga de yt-dlp. Vuelve a intentarlo.' }
    $exe = Get-Archivo "$YtdlpUrl/yt-dlp.exe" ($linea.Trim() -split '\s+')[0] 'yt-dlp.exe'
    Copy-Item -Force -Path $exe -Destination $Bin

    $shell = New-Object -ComObject WScript.Shell
    foreach ($lugar in 'Desktop', 'Programs') {
        $acceso = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath($lugar)) 'Stickers WhatsApp.lnk'))
        $acceso.TargetPath = Join-Path $Destino 'abrir.bat'
        $acceso.WorkingDirectory = $Destino
        $acceso.IconLocation = Join-Path $Destino 'web\icono.ico'
        $acceso.Save()
    }

    Write-Host ''
    Write-Host 'Listo. Abre «Stickers WhatsApp» desde el escritorio.' -ForegroundColor Green
    if (-not $SinAbrir) { Start-Process -FilePath (Join-Path $Destino 'abrir.bat') -WorkingDirectory $Destino }
} catch {
    Write-Host ''
    Write-Host "No se pudo instalar: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if (Test-Path $Temporal) { Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -Path $Temporal }
}
