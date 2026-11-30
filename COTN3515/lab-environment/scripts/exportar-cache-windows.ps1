<#
.SYNOPSIS
  Exporta las imagenes Docker del laboratorio COTN3515 a la carpeta compartida del NAS (cache).
  Equivale a "cache-imagenes.py export" pero prepara todo lo necesario en Windows.

.DESCRIPTION
  Ejecutar en una computadora Windows con Docker Desktop funcionando, en PowerShell (no hace falta administrador).
  1. Verifica Docker, Git y Python (py).
  2. Clona o actualiza el material en C:\COTN3515\labs.
  3. Baja 'crane' (respaldo para imagenes que 'docker save' no puede guardar) si falta.
  4. Conecta la carpeta compartida del NAS (pide la contrasena; nunca se pasa por parametro).
  5. Ejecuta: py scripts\cache-imagenes.py export <Destino>

  Se puede repetir: lo ya exportado y sin cambios se reutiliza. Duracion: depende de la conexion (~6 GB).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File exportar-cache-windows.ps1
  powershell -ExecutionPolicy Bypass -File exportar-cache-windows.ps1 -Usuario samuel -Destino \\10.0.0.200\COTN3515\imagenes
#>
param(
    [string]$Destino = '\\10.0.0.200\COTN3515\imagenes',
    [string]$Usuario = '',
    [string]$Rama = 'main'
)
$ErrorActionPreference = 'Stop'
$RepoDir = 'C:\COTN3515\labs'
$LabDir  = Join-Path $RepoDir 'COTN3515\lab-environment'
$BinDir  = 'C:\COTN3515\bin'

function Paso($t) { Write-Host ""; Write-Host "== $t" -ForegroundColor Cyan }
function Falla($t) { Write-Host "ERROR: $t" -ForegroundColor Red; exit 1 }

# --- 1. Requisitos ---
Paso 'Requisitos'
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Falla 'No se encuentra docker. Instale/inicie Docker Desktop.' }
$ErrorActionPreference = 'Continue'   # en PowerShell 5.1 el error de un programa externo no debe abortar antes del mensaje
cmd /c 'docker info >nul 2>&1'
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 0) { Falla 'Docker no esta corriendo. Abra Docker Desktop (con sesion iniciada en Windows), espere a que diga "Engine running" y repita.' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Falla 'No se encuentra git. Instale Git for Windows (winget install Git.Git) y abra una ventana nueva.' }
$py = $null
foreach ($c in 'py', 'python') { if (Get-Command $c -ErrorAction SilentlyContinue) { $py = $c; break } }
if (-not $py) { Falla 'No se encuentra Python (py). Instale Python 3 (winget install Python.Python.3.12) y abra una ventana nueva.' }
Write-Host "Docker, Git y Python ($py) disponibles."

# --- 2. Material ---
Paso 'Material del laboratorio'
if (Test-Path (Join-Path $RepoDir '.git')) {
    git -C $RepoDir pull --ff-only
    if ($LASTEXITCODE -ne 0) { Write-Host 'Aviso: no se pudo actualizar; se usa la copia existente.' -ForegroundColor Yellow }
} else {
    if (Test-Path $RepoDir) { Falla "$RepoDir existe pero no es el repositorio. Renombrelo y repita." }
    New-Item -ItemType Directory -Force -Path (Split-Path $RepoDir -Parent) | Out-Null
    git clone --depth 1 --branch $Rama https://github.com/InterCOTN/labs.git $RepoDir
    if ($LASTEXITCODE -ne 0) { Falla 'No se pudo clonar https://github.com/InterCOTN/labs.git' }
}
if (-not (Test-Path (Join-Path $LabDir 'scripts\cache-imagenes.py'))) { Falla "No se encuentra scripts\cache-imagenes.py en $LabDir" }

# --- 3. crane ---
Paso 'crane (respaldo de docker save)'
if (Test-Path (Join-Path $BinDir 'crane.exe')) { $env:Path = "$BinDir;$env:Path" }
if (-not (Get-Command crane -ErrorAction SilentlyContinue)) {
    try {
        New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
        $tgz = Join-Path $env:TEMP 'crane.tar.gz'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/google/go-containerregistry/releases/latest/download/go-containerregistry_Windows_x86_64.tar.gz' -OutFile $tgz
        tar -xzf $tgz -C $BinDir crane.exe
        Remove-Item $tgz -Force -ErrorAction SilentlyContinue
        $env:Path = "$BinDir;$env:Path"
        Write-Host "crane instalado en $BinDir"
    } catch {
        Write-Host "Aviso: no se pudo bajar crane ($($_.Exception.Message))." -ForegroundColor Yellow
        Write-Host 'Se continua; si alguna imagen falla con docker save, el script lo indicara.' -ForegroundColor Yellow
    }
} else { Write-Host 'crane disponible.' }

# --- 4. Conectar el NAS ---
Paso 'Conexion al NAS'
if ($Destino -notmatch '^\\\\([^\\]+)\\([^\\]+)') { Falla "Destino invalido: $Destino (use \\SERVIDOR\recurso\carpeta)" }
$share = "\\$($Matches[1])\$($Matches[2])"
if (-not (Test-Path -LiteralPath $share)) {
    if (-not $Usuario) { $Usuario = Read-Host "Usuario con permiso de escritura en $share" }
    Write-Host "Se pedira la contrasena de $Usuario (no se muestra ni se guarda en el registro)."
    net use $share /user:$Usuario * /persistent:no
    if ($LASTEXITCODE -ne 0) { Falla "No se pudo conectar a $share. Verifique usuario, contrasena y que el NAS responda (ping)." }
}
if (-not (Test-Path -LiteralPath $share)) { Falla "No se puede leer $share" }
New-Item -ItemType Directory -Force -Path $Destino | Out-Null
$probe = Join-Path $Destino '.prueba-escritura'
try { Set-Content -LiteralPath $probe -Value 'ok' -ErrorAction Stop; Remove-Item -LiteralPath $probe -Force }
catch { Falla "No hay permiso de escritura en $Destino. Use una cuenta con escritura (no la de solo lectura)." }
Write-Host "Escritura verificada en $Destino"

# --- 5. Exportar ---
Paso "Exportando imagenes a $Destino (puede tardar)"
Push-Location $LabDir
try {
    & $py -u 'scripts\cache-imagenes.py' export $Destino
    $rc = $LASTEXITCODE
} finally { Pop-Location }

Write-Host ""
if ($rc -eq 0) {
    Write-Host 'CACHE EXPORTADA. En las computadoras del laboratorio use el instalador con:' -ForegroundColor Green
    Write-Host "  -Cache $Destino"
} else {
    Write-Host 'La exportacion termino con errores (ver arriba). Puede repetir este script: lo ya guardado se reutiliza.' -ForegroundColor Red
}
exit $rc
