# Trae el enlace directo a ComfyUI (Vast: incluye el token de la instancia) y crea un acceso directo
# "Abrir ComfyUI.url" en la carpeta indicada. NUNCA imprime el enlace con token; solo la ruta del acceso.
# Requiere haber corrido install.py --validate (deja /workspace/comfy-cloud/comfyui-url.txt).
# El .url guarda el token en texto plano: no dejar la carpeta en una nube compartida.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File fetch-url.ps1 -SshCommand 'ssh -p ...' -OutDir <data_dir>\instancias\vast-<id>
[CmdletBinding(PositionalBinding=$false)]
param([string]$SshCommand,
      [string]$PodHost,
      [int]$Port = 22,
      [string]$User = 'root',
      [Parameter(Mandatory=$true)][string]$OutDir,
      [string]$Remote = '/workspace/comfy-cloud/comfyui-url.txt',
      [string]$Key)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
if ($SshCommand) { $c = ConvertFrom-CCSshCommand $SshCommand; $PodHost = $c.Host; $Port = $c.Port; $User = $c.User }
if (-not $PodHost) { throw 'Falta -PodHost o -SshCommand' }
Assert-CCRemotePath $Remote 'Remote'
$scp = Get-CCSshExe 'scp'
if (-not $scp) { throw 'Falta el cliente OpenSSH de Windows: ejecutar ssh-setup.ps1 -Action Check' }
$o = Get-CCSshOptions $Key
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ccurl_' + [guid]::NewGuid().ToString('N') + '.txt')
try {
  & $scp -q @o -P $Port ($User + '@' + $PodHost + ':' + $Remote) $tmp 2>&1 | Out-Null
  if (-not (Test-Path -LiteralPath $tmp)) { 'NO_URL (no existe ' + $Remote + ': correr install.py --validate)'; exit 1 }
  $url = (Get-Content -LiteralPath $tmp -Raw).Trim()
  # Una sola linea http(s) sin espacios: evita inyectar otras claves en el .url.
  if ($url -notmatch '^https?://\S+$') { 'NO_URL (contenido inesperado)'; exit 1 }
  if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
  $lnk = Join-Path $OutDir 'Abrir ComfyUI.url'
  [IO.File]::WriteAllText($lnk, "[InternetShortcut]`r`nURL=" + $url + "`r`n", (New-Object Text.UTF8Encoding $false))
  'SHORTCUT=' + $lnk
} finally {
  if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
}
