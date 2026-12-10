# Funciones comunes de la skill comfy-cloud. Compatible con Windows PowerShell 5.1.
# Se carga con: . (Join-Path $PSScriptRoot 'common.ps1')
# Configuracion por usuario: %USERPROFILE%\.comfy-cloud\config.json (nada de rutas fijas en la skill).
#   data_dir            carpeta de perfiles\ e instancias\ (reportes)
#   ssh_key             llave privada SSH que usa la skill
#   runpod_api_key_file API key de RunPod cifrada con DPAPI (Export-Clixml)
#   preferences         texto libre con preferencias del usuario (GPU, discos, etc.)

# Los .ps1 de la skill dependen de Windows (OpenSSH de System32, DPAPI). Fallar claro en otro sistema.
if ($env:OS -ne 'Windows_NT') { throw 'Los scripts .ps1 de comfy-cloud solo funcionan en Windows.' }

# COMFY_CLOUD_CONFIG permite otra ruta (pruebas, varios usuarios en un PC).
if ($env:COMFY_CLOUD_CONFIG) { $script:ConfigPath = $env:COMFY_CLOUD_CONFIG }
else { $script:ConfigPath = Join-Path (Join-Path $env:USERPROFILE '.comfy-cloud') 'config.json' }
$script:ConfigDir = Split-Path -Parent $script:ConfigPath

function Get-CCConfigPath { return $script:ConfigPath }

function Get-CCConfig {
    if (-not (Test-Path -LiteralPath $script:ConfigPath)) { return $null }
    # -Encoding UTF8: config.json se escribe en UTF-8 sin BOM y PS 5.1 lo leeria como ANSI,
    # rompiendo rutas con acentos (p. ej. C:\Users\Jose con tilde): data_dir y ssh_key "desaparecen".
    try { return (Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { throw ('config.json invalido: ' + $script:ConfigPath + ' (revisar comas y comillas; las \ van dobles: C:\\ruta)') }
}

# Archivo de la API key de RunPod: el de config.json; si no, junto a config.json;
# si no, la ruta antigua de %LOCALAPPDATA% (compatibilidad con instalaciones previas).
function Get-CCRunPodKeyFile {
    $k = Get-CCValue 'runpod_api_key_file'
    if ($k) { return $k }
    $new = Join-Path $script:ConfigDir 'runpod-api-key.xml'
    $old = Join-Path $env:LOCALAPPDATA 'comfy-cloud\runpod-api-key.xml'
    if (-not (Test-Path -LiteralPath $new) -and (Test-Path -LiteralPath $old)) { return $old }
    return $new
}

# Ruta remota (Linux). Git Bash convierte "/workspace/x" en "C:/Program Files/Git/workspace/x" al llamar
# a powershell.exe, y scp acaba copiando a /root/C:/... Se rechaza con la pista de como llamarlo bien.
function Assert-CCRemotePath([string]$Path, [string]$Name = 'Dest') {
    if ($Path -match '^[A-Za-z]:[\\/]' -or -not $Path.StartsWith('/')) {
        throw ('-' + $Name + ' debe ser una ruta Linux absoluta (/workspace/...), y llego "' + $Path + '". ' +
               'Si se llamo desde Git Bash, este convirtio la ruta: llamar desde PowerShell o anteponer MSYS_NO_PATHCONV=1.')
    }
}

function Set-CCConfigValue([string]$Name, $Value) {
    $cfg = Get-CCConfig
    if (-not $cfg) { $cfg = New-Object PSObject }
    if ($cfg.PSObject.Properties[$Name]) { $cfg.$Name = $Value }
    else { $cfg | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir | Out-Null }
    $json = $cfg | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($script:ConfigPath, $json, (New-Object Text.UTF8Encoding $false))
}

function Get-CCValue([string]$Name) {
    $cfg = Get-CCConfig
    if ($cfg -and $cfg.PSObject.Properties[$Name]) { return $cfg.$Name }
    return $null
}

# Siempre el OpenSSH de Windows: es el que ve el ssh-agent de Windows.
# (El ssh de Git Bash no lo ve y da "Permission denied" con llaves con passphrase.)
function Get-CCSshExe([string]$Name = 'ssh') {
    $p = Join-Path $env:WINDIR ('System32\OpenSSH\' + $Name + '.exe')
    if (Test-Path -LiteralPath $p) { return $p }
    return $null
}

# Llave a usar: la indicada, o la de config.json, o ninguna (ssh prueba las de ~/.ssh y el agente).
function Resolve-CCKey([string]$Key) {
    if ($Key) { return $Key }
    $k = Get-CCValue 'ssh_key'
    if ($k -and (Test-Path -LiteralPath $k)) { return $k }
    return $null
}

function Get-CCSshOptions([string]$Key) {
    $o = @('-o','BatchMode=yes','-o','ConnectTimeout=15','-o','StrictHostKeyChecking=accept-new','-o','ServerAliveInterval=30')
    $k = Resolve-CCKey $Key
    if ($k) { $o += @('-i', $k, '-o', 'IdentitiesOnly=yes') }
    return ,$o
}

# Convierte "ssh -p 24822 root@1.2.3.4 -L 8080:localhost:8080" en host/puerto/usuario.
function ConvertFrom-CCSshCommand([string]$Command) {
    $port = 22; $user = 'root'; $h = $null
    $t = $Command.Trim() -split '\s+'
    for ($i = 0; $i -lt $t.Count; $i++) {
        $x = $t[$i]
        if ($x -eq 'ssh') { continue }
        if ($x -ceq '-p' -and $i + 1 -lt $t.Count) { $port = [int]$t[$i + 1]; $i++; continue }
        if ($x -cin @('-L','-R','-D','-i','-o','-l','-J','-F')) {
            if ($x -ceq '-l' -and $i + 1 -lt $t.Count) { $user = $t[$i + 1] }
            $i++; continue
        }
        if ($x.StartsWith('-')) { continue }
        if (-not $h) {
            if ($x -match '^ssh://(?:([^@]+)@)?([^:/]+)(?::(\d+))?') { if ($Matches[1]) { $user = $Matches[1] }; $h = $Matches[2]; if ($Matches[3]) { $port = [int]$Matches[3] } }
            elseif ($x -match '^([^@]+)@(.+)$') { $user = $Matches[1]; $h = $Matches[2] }
            else { $h = $x }
        }
    }
    if (-not $h) { throw 'No encontre el host en el comando SSH.' }
    return [pscustomobject]@{ Host = $h; Port = $port; User = $user }
}

# Traduce la salida de ssh a un codigo y una explicacion para el usuario.
function Get-CCSshDiagnosis([string]$Output) {
    if ($Output -match 'Permission denied \(publickey') { return @('KEY_NOT_AUTHORIZED', 'La instancia rechazo la llave: la llave publica no esta dada de alta en esa instancia, o la llave tiene passphrase y no esta cargada en el ssh-agent.') }
    if ($Output -match 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED') { return @('HOST_KEY_CHANGED', 'Esa direccion ya se uso con otra maquina (pasa al reutilizar IP/puerto). Hay que borrar la entrada vieja de known_hosts con: ssh-keygen -R "[host]:puerto" (pedir permiso).') }
    if ($Output -match 'Could not resolve hostname') { return @('BAD_HOST', 'El nombre del host no existe: revisar que el comando SSH este bien copiado.') }
    if ($Output -match 'timed out|Connection refused|No route to host|Network is unreachable') { return @('UNREACHABLE', 'El puerto no responde: la instancia puede estar apagada, arrancando (esperar 1-2 min) o el puerto/IP es otro. Probar tambien el comando proxy.') }
    if ($Output -match 'Connection closed|kex_exchange_identification|Connection reset') { return @('CLOSED', 'La conexion se cerro al empezar: suele pasar mientras la instancia arranca. Reintentar en 30-60 s.') }
    if ($Output -match 'passphrase|bad permissions|UNPROTECTED PRIVATE KEY') { return @('KEY_FILE_PROBLEM', 'Problema con el archivo de la llave privada (passphrase sin agente o permisos del archivo).') }
    return @('UNKNOWN', 'Error de SSH no reconocido; revisar la salida.')
}
