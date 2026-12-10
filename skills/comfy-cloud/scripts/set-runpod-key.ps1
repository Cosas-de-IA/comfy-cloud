# Guarda la API key de RunPod cifrada con DPAPI (solo la puede leer tu usuario de Windows en este PC).
# Lo ejecuta EL USUARIO en su propia terminal; la key nunca se escribe en el chat.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File set-runpod-key.ps1 [-KeyFile <ruta>]
# La key se crea en https://www.runpod.io/console/user/settings (API Keys).
param([string]$KeyFile)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# Por defecto junto a config.json (%USERPROFILE%\.comfy-cloud\): todos los datos del usuario en un sitio,
# fuera de %LOCALAPPDATA% (que las apps empaquetadas como Claude Desktop pueden virtualizar).
if (-not $KeyFile) { $KeyFile = Join-Path (Split-Path -Parent (Get-CCConfigPath)) 'runpod-api-key.xml' }
$dir = Split-Path -Parent $KeyFile
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
$secure = Read-Host -AsSecureString 'Pega tu API key de RunPod (no se mostrara)'
if ($secure.Length -lt 10) { throw 'La key parece vacia o muy corta; no se guardo nada.' }
$secure | Export-Clixml -LiteralPath $KeyFile
Set-CCConfigValue 'runpod_api_key_file' $KeyFile
Write-Output ('Guardada en ' + $KeyFile + ' y registrada en ' + (Get-CCConfigPath))
