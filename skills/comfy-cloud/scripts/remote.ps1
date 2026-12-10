# Sube un script .sh local a la instancia por scp y lo ejecuta con bash. Compatible con PowerShell 5.1.
# Evita que PowerShell rompa comillas en argumentos de ssh y corta si ssh/scp se cuelga.
# Usa siempre el OpenSSH de Windows (ve el ssh-agent) y la llave de config.json (ver ssh-setup.ps1).
# Convierte CRLF a LF antes de subir (un .sh con CRLF falla en bash con "$'\r': command not found").
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File remote.ps1 -SshCommand 'ssh -p 12345 root@1.2.3.4' -Script C:\ruta\x.sh
#      powershell -NoProfile -ExecutionPolicy Bypass -File remote.ps1 -PodHost 1.2.3.4 -Port 12345 -Script C:\ruta\x.sh [-User root] [-Timeout 110] [-Key <llave>]
[CmdletBinding(PositionalBinding=$false)]
param([string]$PodHost,
      [int]$Port = 22,
      [Parameter(Mandatory=$true)][string]$Script,
      [string]$SshCommand,
      [string]$User = 'root',
      [string]$Key,
      [int]$Timeout = 110)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
if ($SshCommand) { $c = ConvertFrom-CCSshCommand $SshCommand; $PodHost = $c.Host; $Port = $c.Port; $User = $c.User }
if (-not $PodHost) { throw 'Falta -PodHost o -SshCommand' }
if (-not (Test-Path -LiteralPath $Script)) { throw ('No existe: ' + $Script) }
$ssh = Get-CCSshExe 'ssh'; $scp = Get-CCSshExe 'scp'
if (-not $ssh -or -not $scp) { throw 'Falta el cliente OpenSSH de Windows: ejecutar ssh-setup.ps1 -Action Check' }
$o = Get-CCSshOptions $Key
$target = $User + '@' + $PodHost
# Nombre remoto sin espacios ni caracteres raros; copia local en LF.
$base = ([IO.Path]::GetFileName($Script)) -replace '[^A-Za-z0-9._-]', '_'
$name = '/tmp/claude_' + $base
$lf = Join-Path ([IO.Path]::GetTempPath()) ('cc_' + [guid]::NewGuid().ToString('N') + '_' + $base)
$text = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $Script).Path) -replace "`r`n", "`n"
[IO.File]::WriteAllText($lf, $text, (New-Object Text.UTF8Encoding $false))
try {
  $j = Start-Job -ArgumentList $lf, $name, $target, $Port, $o, $ssh, $scp {
    param($s, $n, $t, $p, $opts, $sshExe, $scpExe)
    & $scpExe -q @opts -P $p $s ($t + ':' + $n) 2>&1
    & $sshExe @opts -p $p $t ('bash ' + $n) 2>&1
  }
  if (Wait-Job $j -Timeout $Timeout) {
    # Quita el banner de bienvenida de Vast (no es salida del script).
    Receive-Job $j | ForEach-Object { "$_" } | Where-Object { $_ -notmatch '^(Welcome to vast\.ai|Have fun!|AI agents: READ /etc/vast-agents-guide)' }
  } else { 'TIMEOUT (el comando puede seguir corriendo en la instancia)'; Stop-Job $j }
  Remove-Job $j -Force
} finally {
  Remove-Item -LiteralPath $lf -Force -ErrorAction SilentlyContinue
}
