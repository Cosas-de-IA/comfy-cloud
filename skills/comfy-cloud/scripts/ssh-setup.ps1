# Paso "Conexion" de comfy-cloud: revisa y prepara SSH en Windows. Compatible con PowerShell 5.1.
# Nunca imprime la llave privada; la publica si (no es secreta).
# Uso (siempre con: powershell -NoProfile -ExecutionPolicy Bypass -File ssh-setup.ps1 ...):
#   -Action Check                              estado completo; ultima linea STATUS=...
#   -Action SetDataDir -Path <carpeta>         guarda la carpeta de perfiles\ e instancias\
#   -Action UseKey -Path <llave privada>       usa una llave existente
#   -Action CreateKey [-Path <llave>]          crea una llave ed25519 SIN passphrase (por defecto <SshDir>/comfy_cloud_ed25519)
#   -SshDir <carpeta>                          donde buscar/crear llaves (por defecto ~/.ssh)
#   -Action CopyPublicKey                      muestra la llave publica y la copia al portapapeles
#   -Action Test -SshCommand '<cmd1>,<cmd2>'   prueba la conexion (una sola cadena; acepta los comandos que da Vast/RunPod)
#   -Action Test -PodHost h -Port p [-User root]
#   -Action SetPreferences -Text '<texto>'     guarda preferencias libres (GPU, disco, presupuesto...)
# Sin parametros posicionales: un argumento suelto (p. ej. un segundo -SshCommand separado) da error en vez de perderse.
[CmdletBinding(PositionalBinding=$false)]
param(
    [ValidateSet('Check','SetDataDir','UseKey','CreateKey','CopyPublicKey','Test','SetPreferences')][string]$Action='Check',
    [string]$Path,
    [string[]]$SshCommand,
    [string]$PodHost,
    [int]$Port = 22,
    [string]$User = 'root',
    [int]$Timeout = 40,
    [string]$Text,
    [string]$SshDir = (Join-Path $env:USERPROFILE '.ssh')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
# Argumento vacio para ssh-keygen: PS 5.1 (y 7.0-7.2) descartan '' al llamar a un exe, asi que se pasa '""';
# PS 7.3+ en modo Standard/Windows si pasa '' y tomaria '""' como passphrase literal.
$EmptyArg = '""'
if ($PSVersionTable.PSVersion -ge [version]'7.3' -and $PSNativeCommandArgumentPassing -ne 'Legacy') { $EmptyArg = '' }

$ssh = Get-CCSshExe 'ssh'
$keygen = Get-CCSshExe 'ssh-keygen'
$sshadd = Get-CCSshExe 'ssh-add'

function Out-KV([string]$k, $v) { Write-Output ($k + '=' + $v) }

# Ejecuta un exe con timeout en un job (evita cuelgues, p. ej. ssh-add sin agente).
function Invoke-Timed([string]$Exe, [string[]]$ArgList, [int]$Seconds = 15) {
    $j = Start-Job -ArgumentList $Exe, $ArgList { param($e, $a) $out = & $e @a 2>&1 | ForEach-Object { "$_" }; [pscustomobject]@{ Code = $LASTEXITCODE; Out = ($out -join "`n") } }
    if (Wait-Job $j -Timeout $Seconds) { $r = Receive-Job $j; Remove-Job $j -Force; return $r }
    Stop-Job $j; Remove-Job $j -Force
    return [pscustomobject]@{ Code = -1; Out = 'TIMEOUT' }
}

function Test-KeyPassphrase([string]$Key) {
    # '""' llega a ssh-keygen como passphrase vacia (PS 5.1 descarta los argumentos '').
    $r = Invoke-Timed $keygen @('-y', '-P', $EmptyArg, '-f', $Key) 10
    return ($r.Code -ne 0)
}

function Get-KeyFingerprint([string]$Key) {
    $pub = $Key + '.pub'
    if (-not (Test-Path -LiteralPath $pub)) { return $null }
    $r = Invoke-Timed $keygen @('-l', '-f', $pub) 10
    if ($r.Code -eq 0 -and $r.Out -match '(SHA256:\S+)') { return $Matches[1] }
    return $null
}

function Get-AgentState {
    $svc = Get-Service ssh-agent -ErrorAction SilentlyContinue
    $state = [pscustomobject]@{ Service = 'MISSING'; StartType = ''; Loaded = @() }
    if (-not $svc) { return $state }
    $state.Service = [string]$svc.Status
    try { $state.StartType = [string](Get-CimInstance Win32_Service -Filter "Name='ssh-agent'").StartMode } catch {}
    if ($svc.Status -eq 'Running' -and $sshadd) {
        $r = Invoke-Timed $sshadd @('-l') 10
        if ($r.Code -eq 0) { $state.Loaded = @([regex]::Matches($r.Out, 'SHA256:\S+') | ForEach-Object { $_.Value }) }
    }
    return $state
}

function Get-KeyInfo([string]$Key, $Agent) {
    $fp = Get-KeyFingerprint $Key
    $pass = Test-KeyPassphrase $Key
    $inAgent = ($fp -and ($Agent.Loaded -contains $fp))
    $usable = ((-not $pass) -or $inAgent) -and [bool]$fp
    return [pscustomobject]@{ Key = $Key; Fingerprint = $fp; Passphrase = $pass; InAgent = $inAgent; Usable = $usable }
}

function Show-PublicKey([string]$Key) {
    $pub = $Key + '.pub'
    if (-not (Test-Path -LiteralPath $pub)) { throw ('No existe la llave publica ' + $pub) }
    $text = (Get-Content -LiteralPath $pub -Raw).Trim()
    try { Set-Clipboard -Value $text; Out-KV 'clipboard' 'copied' } catch { Out-KV 'clipboard' 'failed' }
    Out-KV 'public_key' $text
}

if (-not $ssh -and $Action -notin @('SetDataDir','SetPreferences')) {
    Out-KV 'ssh_client' 'MISSING'
    Write-Output 'HINT=Activar "Cliente OpenSSH" en Configuracion > Aplicaciones > Caracteristicas opcionales (o, como administrador: Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0).'
    Write-Output 'STATUS=NO_SSH_CLIENT'
    exit 0
}

switch ($Action) {
'SetDataDir' {
    if (-not $Path) { throw 'Falta -Path' }
    foreach ($d in @($Path, (Join-Path $Path 'perfiles'), (Join-Path $Path 'instancias'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    }
    Set-CCConfigValue 'data_dir' ((Resolve-Path -LiteralPath $Path).Path)
    # Plantilla de perfil para empezar (la documentacion la menciona en perfiles\plantilla).
    $tpl = Join-Path (Join-Path $Path 'perfiles') 'plantilla'
    $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\profile-template.json'
    if (-not (Test-Path -LiteralPath $tpl) -and (Test-Path -LiteralPath $src)) {
        New-Item -ItemType Directory -Path (Join-Path $tpl 'workflows') -Force | Out-Null
        Copy-Item -LiteralPath $src -Destination (Join-Path $tpl 'profile.json')
        Out-KV 'template' (Join-Path $tpl 'profile.json')
    }
    Out-KV 'data_dir' (Get-CCValue 'data_dir'); Out-KV 'config' (Get-CCConfigPath)
}
'SetPreferences' {
    if ($null -eq $Text) { throw 'Falta -Text' }
    Set-CCConfigValue 'preferences' $Text
    Out-KV 'preferences' (Get-CCValue 'preferences')
}
'UseKey' {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { throw 'Falta -Path o no existe la llave' }
    $full = (Resolve-Path -LiteralPath $Path).Path
    if (-not (Test-Path -LiteralPath ($full + '.pub'))) { throw ('Falta ' + $full + '.pub') }
    Set-CCConfigValue 'ssh_key' $full
    $info = Get-KeyInfo $full (Get-AgentState)
    Out-KV 'ssh_key' $full; Out-KV 'fingerprint' $info.Fingerprint; Out-KV 'passphrase' $info.Passphrase; Out-KV 'in_agent' $info.InAgent
    if ($info.Usable) { Write-Output 'STATUS=READY' } else { Write-Output 'STATUS=NEEDS_AGENT' }
}
'CreateKey' {
    if (-not $Path) { $Path = Join-Path $SshDir 'comfy_cloud_ed25519' }
    if (Test-Path -LiteralPath $Path) {
        Out-KV 'note' 'La llave ya existia; no se sobrescribe.'
    } else {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
        $r = Invoke-Timed $keygen @('-t', 'ed25519', '-N', $EmptyArg, '-C', 'comfy-cloud', '-f', $Path, '-q') 20
        if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $Path)) { throw ('ssh-keygen fallo: ' + $r.Out) }
        Out-KV 'created' $Path
    }
    Set-CCConfigValue 'ssh_key' ((Resolve-Path -LiteralPath $Path).Path)
    Out-KV 'fingerprint' (Get-KeyFingerprint $Path)
    Show-PublicKey $Path
    Write-Output 'STATUS=READY'
}
'CopyPublicKey' {
    $k = Resolve-CCKey $Path
    if (-not $k) { throw 'No hay llave configurada; usar -Action Check' }
    Show-PublicKey $k
}
'Test' {
    $targets = @()
    # Con -File, 'cmd1','cmd2' llega como UNA cadena "cmd1,cmd2": separar por coma o salto de linea antes de cada "ssh ".
    if ($SshCommand) { foreach ($c in $SshCommand) { foreach ($part in ($c -split '(?:,|\r?\n)\s*(?=ssh\s)')) { if ($part.Trim()) { $targets += (ConvertFrom-CCSshCommand $part.Trim().TrimEnd(',')) } } } }
    elseif ($PodHost) { $targets += [pscustomobject]@{ Host = $PodHost; Port = $Port; User = $User } }
    else { throw 'Falta -SshCommand o -PodHost' }
    $key = Resolve-CCKey $null
    $opts = Get-CCSshOptions $null
    $ok = $null
    foreach ($t in $targets) {
        $r = Invoke-Timed $ssh ($opts + @('-p', [string]$t.Port, ($t.User + '@' + $t.Host), 'echo COMFY_CLOUD_OK')) $Timeout
        $label = $t.User + '@' + $t.Host + ':' + $t.Port
        if ($r.Out -match 'COMFY_CLOUD_OK') { Out-KV 'ok' $label; $ok = $t; break }
        $d = Get-CCSshDiagnosis $r.Out
        if ($r.Out -eq 'TIMEOUT') { $d = @('UNREACHABLE', 'Sin respuesta dentro del tiempo limite.') }
        if ($d[0] -eq 'KEY_NOT_AUTHORIZED' -and $key) {
            $info = Get-KeyInfo $key (Get-AgentState)
            if ($info.Passphrase -and -not $info.InAgent) { $d = @('KEY_NEEDS_AGENT', 'La llave tiene passphrase y no esta cargada en el ssh-agent de Windows: el usuario debe ejecutar ssh-add en su terminal.') }
        }
        Out-KV 'fail' ($label + ' ' + $d[0]); Out-KV 'hint' $d[1]
    }
    if ($ok) {
        Out-KV 'host' $ok.Host; Out-KV 'port' $ok.Port; Out-KV 'user' $ok.User
        Write-Output 'STATUS=CONNECTED'
    } else { Write-Output 'STATUS=FAILED' }
}
'Check' {
    Out-KV 'ssh_client' $ssh
    Out-KV 'config' (Get-CCConfigPath)
    $dd = Get-CCValue 'data_dir'
    if ($dd -and (Test-Path -LiteralPath $dd)) { Out-KV 'data_dir' $dd } else { Out-KV 'data_dir' 'MISSING' }
    # Preferencias (no secretas) y si hay API key de RunPod guardada (solo si existe, nunca su contenido).
    $pref = Get-CCValue 'preferences'
    if ($pref) { Out-KV 'preferences' (($pref -replace '\s+', ' ').Trim()) } else { Out-KV 'preferences' 'NONE' }
    if (Test-Path -LiteralPath (Get-CCRunPodKeyFile)) { Out-KV 'runpod_key' 'SAVED' } else { Out-KV 'runpod_key' 'NONE' }
    $agent = Get-AgentState
    Out-KV 'agent' ($agent.Service + ' ' + $agent.StartType + ' loaded=' + $agent.Loaded.Count)
    $cfgKey = Get-CCValue 'ssh_key'
    $status = $null
    if ($cfgKey -and (Test-Path -LiteralPath $cfgKey)) {
        $i = Get-KeyInfo $cfgKey $agent
        Out-KV 'ssh_key' $cfgKey; Out-KV 'fingerprint' $i.Fingerprint; Out-KV 'passphrase' $i.Passphrase; Out-KV 'in_agent' $i.InAgent
        if ($i.Usable) { $status = 'READY' } else { $status = 'NEEDS_AGENT' }
    } else {
        if ($cfgKey) { Out-KV 'ssh_key_missing' $cfgKey }
        $cands = @()
        if (Test-Path -LiteralPath $SshDir) {
            Get-ChildItem -LiteralPath $SshDir -File | Where-Object { $_.Extension -eq '.pub' } | ForEach-Object {
                $priv = Join-Path $SshDir $_.BaseName
                if (Test-Path -LiteralPath $priv) { $cands += (Get-KeyInfo $priv $agent) }
            }
        }
        foreach ($c in $cands) { Out-KV 'candidate' ($c.Key + ' fingerprint=' + $c.Fingerprint + ' passphrase=' + $c.Passphrase + ' in_agent=' + $c.InAgent + ' usable=' + $c.Usable) }
        $usable = @($cands | Where-Object { $_.Usable })
        if ($cands.Count -eq 0) { $status = 'NEEDS_KEY' }
        elseif ($usable.Count -eq 0) { $status = 'NEEDS_AGENT' }
        elseif ($usable.Count -eq 1) { $status = 'KEY_FOUND'; Out-KV 'suggested_key' $usable[0].Key }
        else { $status = 'NEEDS_CHOICE' }
    }
    if ($dd -and -not (Test-Path -LiteralPath $dd)) { Out-KV 'data_dir_missing' $dd }
    if (-not $dd -or -not (Test-Path -LiteralPath $dd)) { Out-KV 'data_dir_default' (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ComfyUI-Cloud') }
    Write-Output ('STATUS=' + $status)
}
}
