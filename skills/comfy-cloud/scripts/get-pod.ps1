# GET de solo lectura de un pod RunPod. Compatible con Windows PowerShell 5.1.
# Nunca imprime la API key ni valores de env: solo los nombres de variables.
param([Parameter(Mandatory=$true)][ValidatePattern('^[a-z0-9]+$')][string]$PodId,
      [string]$KeyFile)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
if (-not $KeyFile) { $KeyFile = Get-CCRunPodKeyFile }
if (-not (Test-Path -LiteralPath $KeyFile)) { throw ('No hay API key de RunPod guardada (' + $KeyFile + '). El usuario debe ejecutar en su terminal: set-runpod-key.ps1') }
$secure=Import-Clixml -LiteralPath $KeyFile
$p=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($p)
  $h=@{Authorization=('Bearer '+$token)}
  $r=$null
  foreach ($base in @('https://api.runpod.io/v2','https://rest.runpod.io/v1')) {
    try { $r=Invoke-RestMethod -Uri ($base+'/pods/'+$PodId) -Headers $h -Method GET -TimeoutSec 30; Write-Output ('endpoint: '+$base); break }
    catch { $code=0; if ($_.Exception.Response) { $code=[int]$_.Exception.Response.StatusCode }; Write-Output ('fail '+$base+': HTTP '+$code) }
  }
  if ($r) {
    if ($r.PSObject.Properties['env'] -and $r.env) { $names=($r.env.PSObject.Properties | ForEach-Object { $_.Name }) -join ', '; $r.env="[redacted; names: $names]" }
    $r | ConvertTo-Json -Depth 10
  }
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p)
  Remove-Variable token,secure,h -ErrorAction SilentlyContinue
}
