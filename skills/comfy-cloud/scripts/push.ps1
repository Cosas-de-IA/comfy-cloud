# Copia archivos o carpetas locales a la instancia por scp (recursivo). Compatible con PowerShell 5.1.
# Usa siempre el OpenSSH de Windows (ve el ssh-agent) y la llave de config.json (ver ssh-setup.ps1).
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File push.ps1 -SshCommand 'ssh -p 12345 root@1.2.3.4' -Source 'C:\a\install.py,C:\a\catalog' -Dest /workspace/comfy-cloud/
#      (con -File, varias rutas van en UNA cadena separadas por comas; tambien acepta -PodHost/-Port)
#      Llamar desde PowerShell. Desde Git Bash, anteponer MSYS_NO_PATHCONV=1 (si no, -Dest llega convertido a C:/...).
# Para modelos grandes subir un archivo por llamada y luego verificar sha256 en la instancia con remote.ps1.
# Sale con 1 si falla (PUSH_FAILED o TIMEOUT).
[CmdletBinding(PositionalBinding=$false)]
param([string]$PodHost,
      [int]$Port = 22,
      [Parameter(Mandatory=$true)][string[]]$Source,
      [Parameter(Mandatory=$true)][string]$Dest,
      [string]$SshCommand,
      [string]$User = 'root',
      [string]$Key,
      [int]$Timeout = 600)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
if ($SshCommand) { $c = ConvertFrom-CCSshCommand $SshCommand; $PodHost = $c.Host; $Port = $c.Port; $User = $c.User }
if (-not $PodHost) { throw 'Falta -PodHost o -SshCommand' }
Assert-CCRemotePath $Dest 'Dest'
if ($Dest -match "'") { throw '-Dest no puede llevar comillas simples' }
# -File entrega 'a,b' como una sola cadena: separarla.
$Source = @($Source | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($s in $Source) { if (-not (Test-Path -LiteralPath $s)) { throw ('No existe: ' + $s) } }
$ssh = Get-CCSshExe 'ssh'; $scp = Get-CCSshExe 'scp'
if (-not $ssh -or -not $scp) { throw 'Falta el cliente OpenSSH de Windows: ejecutar ssh-setup.ps1 -Action Check' }
$o = Get-CCSshOptions $Key
$target = $User + '@' + $PodHost
$j = Start-Job -ArgumentList $Source, $Dest, $target, $Port, $o, $ssh, $scp {
  param($src, $d, $t, $p, $opts, $sshExe, $scpExe)
  & $sshExe @opts -p $p $t ('mkdir -p ''' + $d + '''') 2>&1 | Out-Null
  & $scpExe -q -r @opts -P $p @src ($t + ':' + $d) 2>&1
  if ($LASTEXITCODE -eq 0) { 'PUSH_OK' } else { 'PUSH_FAILED exit ' + $LASTEXITCODE }
}
$ok = $false
if (Wait-Job $j -Timeout $Timeout) {
  $out = @(Receive-Job $j | ForEach-Object { "$_" } | Where-Object { $_ -notmatch '^(Welcome to vast\.ai|Have fun!|AI agents: READ /etc/vast-agents-guide)' })
  $out
  $ok = ($out -contains 'PUSH_OK')
} else { 'TIMEOUT (scp puede seguir corriendo)'; Stop-Job $j }
Remove-Job $j -Force
if (-not $ok) { exit 1 }
