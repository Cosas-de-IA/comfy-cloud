# Conexión SSH (paso 0 del procedimiento)

Todo se hace con `scripts/ssh-setup.ps1`, llamado así:
`powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\scripts\ssh-setup.ps1 -Action <acción> ...`

## Explicar al usuario nuevo (con estas palabras o parecidas)
SSH es la forma de que su PC le mande órdenes a la máquina rentada. Usa una **llave de dos partes**:
- **Llave pública** (`.pub`): es como un candado. Se pega en Vast o RunPod. No es secreta.
- **Llave privada** (el archivo sin extensión): es la llave que abre ese candado. Se queda en su PC y **nunca** se comparte ni se pega en ningún lado.

Esto se configura una sola vez. Después la skill lo recuerda en `%USERPROFILE%\.comfy-cloud\config.json`.

## Flujo
1. `-Action Check`: lee el estado y termina en `STATUS=`:

| STATUS | Qué hacer |
|---|---|
| `READY` | Seguir. Ya hay llave configurada y usable. |
| `KEY_FOUND` | Hay una sola llave usable (`suggested_key`). **No usarla sin preguntar**: con AskUserQuestion, mostrar su ruta y fingerprint y ofrecer «Usar esta llave» o «Crear una llave nueva». Luego `-Action UseKey -Path <suggested_key>` o `-Action CreateKey`. |
| `NEEDS_CHOICE` | Hay varias llaves usables. Preguntar cuál usar con AskUserQuestion (ruta y fingerprint de cada una, más la opción de crear una nueva) → `UseKey` o `CreateKey`. |
| `NEEDS_KEY` | No hay llaves. Explicar lo de arriba y preguntar: «¿Creo una llave para tus instancias?». Con un sí → `-Action CreateKey`, que crea `~\.ssh\comfy_cloud_ed25519` **sin passphrase**: así no hace falta configurar el ssh-agent, que requiere permisos de administrador. |
| `NEEDS_AGENT` | Las llaves tienen passphrase y no están cargadas en el ssh-agent. Ofrecer dos opciones: (a) el usuario ejecuta `ssh-add <llave>` en **su** terminal y escribe ahí la passphrase (nunca en el chat); si el servicio `ssh-agent` está detenido o deshabilitado, activarlo requiere PowerShell como administrador: `Set-Service ssh-agent -StartupType Automatic; Start-Service ssh-agent`; (b) crear una llave nueva sin passphrase con `CreateKey`. |
| `NO_SSH_CLIENT` | Falta el cliente OpenSSH de Windows. Dar la pista del `HINT`: requiere administrador, así que lo hace el usuario. |

   Si sale `data_dir=MISSING`, preguntar dónde guardar perfiles y reportes (proponer `data_dir_default`, que es `Documentos\ComfyUI-Cloud`) → `-Action SetDataDir -Path <carpeta>` (crea `perfiles\`, `instancias\` y `perfiles\plantilla\`).

   `Check` también muestra `preferences=` (texto libre del usuario, o `NONE`) y `runpod_key=SAVED|NONE` (solo si existe, nunca su contenido). Si el usuario cuenta preferencias que valga la pena recordar (GPU, nube, presupuesto), ofrecer guardarlas: `-Action SetPreferences -Text '<texto>'`.

2. **Dar de alta la llave pública** en el proveedor. `-Action CopyPublicKey` la muestra y la copia al portapapeles. Indicar dónde pegarla:
   - **Vast.ai**: *Account → Keys → New* (vale para las instancias que se renten después). Si la instancia **ya existe**, además: *Instances →* ícono de llave de esa tarjeta → pegar → guardar. Tarda unos 10–30 s en aplicarse.
   - **RunPod**: *Settings → SSH Public Keys*. Solo la toman los pods que se creen o reinicien después. Un pod ya encendido no la recibe; en ese caso el usuario puede añadirla desde la terminal web del pod (`echo '<pub>' >> ~/.ssh/authorized_keys`), pero solo si quiere.
   - Si el usuario lo pide y Claude in Chrome está conectado con su sesión abierta, Claude puede pegarla en la web (es un cambio de cuenta: confirmar antes).

3. **Datos de la instancia**:
   - Vast: el usuario pega las líneas de *Connect* («Direct ssh connect» y/o «Proxy ssh connect»).
   - RunPod: basta el ID del pod; `get-pod.ps1` da host y puerto (`ssh.direct`).

4. **Probar**: `-Action Test -SshCommand '<directo>,<proxy>'` (una sola cadena, o `-PodHost -Port`). Prueba cada uno y se queda con el primero que conecta (`STATUS=CONNECTED`, con `host=`, `port=` y `user=`). Después, `remote.ps1` y `push.ps1` reciben `-SshCommand '<el que funcionó>'` o `-PodHost/-Port`.

## Errores de `Test` (`fail=... CÓDIGO` + `hint=`)
| Código | Causa probable | Qué decir o hacer |
|---|---|---|
| `KEY_NOT_AUTHORIZED` | La pública no está en esa instancia. | Repetir el paso 2 (en Vast, el ícono de llave de la instancia). Esperar 30 s y reintentar. |
| `KEY_NEEDS_AGENT` | La llave tiene passphrase y no está cargada. | Ver `NEEDS_AGENT`. |
| `UNREACHABLE` | La instancia está apagada o arrancando, o el puerto es incorrecto. | Esperar 1–2 min; probar el comando proxy; confirmar en la web que está *Running*. |
| `CLOSED` | La instancia todavía está arrancando. | Reintentar en 30–60 s. |
| `HOST_KEY_CHANGED` | Esa IP o puerto se usó antes con otra máquina. | Pedir permiso y ejecutar `ssh-keygen -R "[host]:puerto"`. |
| `BAD_HOST` | El comando se copió mal. | Pedirlo de nuevo. |

## Detalles técnicos (por qué está así)
- Siempre se usa `C:\Windows\System32\OpenSSH\ssh.exe`. El `ssh` de Git Bash **no** ve el ssh-agent de Windows y da `Permission denied` aunque la llave sea correcta.
- Los `.ps1` se llaman con `powershell -NoProfile -ExecutionPolicy Bypass -File ...`. Muchos Windows bloquean scripts por defecto, y el Bypass aplica solo a ese proceso, sin cambiar la política del sistema.
- Con `-File`, una lista va en **una** cadena separada por comas (`push.ps1 -Source 'a,b'`, `-SshCommand 'cmd1,cmd2'`). Los scripts no aceptan argumentos posicionales: si un valor llega suelto, fallan en vez de ignorarlo.
- Llamarlos desde PowerShell. Desde Git Bash, las rutas que empiezan por `/` se convierten en rutas de Windows (`/workspace/x` → `C:/Program Files/Git/workspace/x`) y scp copia a `/root/C:/...`; si no hay otra opción, anteponer `MSYS_NO_PATHCONV=1`. `push.ps1` y `fetch-url.ps1` rechazan una ruta remota convertida.
- `config.json` se lee como UTF-8: las rutas con acentos (`C:\Users\José`) funcionan.
- `ssh-add -l` se ejecuta con timeout dentro del script: si se llama directo puede colgarse cuando el agente no responde.
- `COMFY_CLOUD_CONFIG=<ruta>` y `-SshDir <carpeta>` permiten probar el flujo de usuario nuevo sin tocar la configuración real.
