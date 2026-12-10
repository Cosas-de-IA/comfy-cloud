# Helper de la API de RunPod (solo lectura), compatible con Windows PowerShell 5.1.
# GET: /pods, /pods/<id>, /templates, /templates/<id>, /catalog/gpus. Nunca imprime valores de env ni la API key.
# No crea, para ni termina pods: eso lo hace el usuario en la web de RunPod. Billing queda fuera.
# CmdletBinding: un parametro desconocido (p. ej. -Method POST) da error en vez de ignorarse.
# Ejemplo:
#   & runpod-api.ps1 -Path /pods/abc123
[CmdletBinding(PositionalBinding=$false)]
param(
    [Parameter(Mandatory=$true)][string]$Path,
    [string]$KeyFile
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
if (-not $KeyFile) { $KeyFile = Get-CCRunPodKeyFile }
if (-not (Test-Path -LiteralPath $KeyFile)) { throw ('No hay API key de RunPod guardada (' + $KeyFile + '). El usuario debe ejecutar en su terminal: set-runpod-key.ps1') }
if ($Path -notmatch '^/(pods|templates|catalog/gpus)(/[A-Za-z0-9%._-]+)?(\?[A-Za-z0-9=&_%-]+)?$') {
    throw 'Endpoint fuera del alcance permitido (GET de pods/templates/catalog).'
}
function Hide-Env($o) {
    if ($o -and $o.PSObject.Properties['env'] -and $o.env) {
        $names = ($o.env.PSObject.Properties | ForEach-Object { $_.Name }) -join ', '
        $o.env = "[redacted; names: $names]"
    }
}
$pointer=[IntPtr]::Zero
try {
    $secure=Import-Clixml -LiteralPath $KeyFile
    $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    $parameters=@{Uri=('https://api.runpod.io/v2'+$Path);Method='GET';Headers=@{Authorization=('Bearer '+$token)};TimeoutSec=60}
    $response=Invoke-RestMethod @parameters
    Hide-Env $response
    if ($response.PSObject.Properties['pods']) { foreach ($pod in $response.pods) { Hide-Env $pod } }
    if ($response -is [array]) { foreach ($pod in $response) { Hide-Env $pod } }
    $response | ConvertTo-Json -Depth 30
} catch {
    Write-Output ('Fallo la peticion a RunPod: '+$_.Exception.GetType().Name)
    if ($_.Exception.Response) { Write-Output ('HTTP: '+[int]$_.Exception.Response.StatusCode) }
    # Los cuerpos de error pueden repetir contenido enviado: nunca imprimirlos.
    exit 1
} finally {
    if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
    Remove-Variable token,secure -ErrorAction SilentlyContinue
}
