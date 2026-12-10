---
name: comfy-cloud
description: Preparar ComfyUI en un pod de GPU en la nube (RunPod o Vast.ai) desde Windows. Instala paquetes predefinidos (Krea 2 y MOSS-Image texto a imagen; FLUX.1 Dev + USO con imagen de referencia), los modelos que declara cualquier workflow de ComfyUI o un perfil JSON propio con LoRAs; sube workflows, reinicia solo ComfyUI y valida lo que ve la interfaz. Usar cuando el usuario pida preparar, instalar o configurar un pod o una instancia de ComfyUI en RunPod o Vast.ai, subir LoRAs o workflows a un pod, o crear o editar un perfil de instalación. No usar para ComfyUI local ni para generar imágenes (eso requiere una petición aparte).
---

# ComfyUI en la nube (RunPod / Vast.ai)

Responder en el idioma del usuario (los scripts imprimen en español). La skill no tiene nada fijo de un personaje: instala lo que pida el usuario, descargado **directo de los enlaces** (HF, Civitai o una URL). Solo los LoRAs propios pueden venir del PC.

`<skill>` = la carpeta de este `SKILL.md`: `${CLAUDE_SKILL_DIR}`. Instalada como plugin queda en `%USERPROFILE%\.claude\plugins\cache\...`; a mano, en `%USERPROFILE%\.claude\skills\comfy-cloud`. Usar siempre la ruta real, sin suponer ninguna de las dos.

## Tres formas de decir qué instalar (combinables)
1. **Paquetes del catálogo**: `assets/catalog/`. Son modelos y workflow oficiales verificados. Predeterminados: `krea2-t2i`, `moss-image-t2i` y `flux1-dev-uso-ref` (licencia no comercial). Todos son públicos y sin token. Detalles y avisos en [references/catalog.md](references/catalog.md).
2. **Desde un workflow**: cualquier `.json` de ComfyUI. El instalador lee los modelos que declara en `properties.models` (las plantillas oficiales y los workflows guardados con versiones recientes los traen) y avisa de los paquetes de nodos personalizados (`cnr_id`/`aux_id`) que no estén en el perfil. Solo acepta descargas por https de Hugging Face, Civitai y GitHub, con destino dentro de `models/`; lo demás sale en `workflow_models_skipped` del plan. Un workflow bajado de internet no es de fiar: si el plan rechaza algo, decírselo al usuario y no forzarlo.
3. **Perfil propio**: `<data_dir>\perfiles\<nombre>\profile.json`, con `include`, sus propios `models` (LoRAs del personaje), `nodes`, `llm` y `workflows/`. Formato en [references/profile-format.md](references/profile-format.md); plantilla en `assets/profile-template.json` (y en `<data_dir>\perfiles\plantilla\`).

**Si el usuario no dice qué instalar**, preguntar con AskUserQuestion:
- Qué paquetes quiere; mostrar el tamaño y la licencia de cada uno.
- Si añade sus LoRAs y por dónde llegan: enlace de HF o Civitai, o archivo en el PC. Pregunta **genérica**: la skill es compartida. Solo ofrecer un LoRA o personaje concreto como opción si está en un perfil del usuario en `<data_dir>\perfiles\`. Nunca sacarlo de la memoria ni de otros proyectos.
- Qué workflows quiere: los suyos, los de los paquetes, o ninguno (ComfyUI trae plantillas en *Workflow → Browse Templates*).

Con las respuestas, crear o actualizar un perfil en `<data_dir>\perfiles\` para reutilizarlo.

Workflows, en orden: los de `perfiles\<nombre>\workflows\` → los de los paquetes incluidos → ninguno.

## Configuración del usuario (la skill no tiene rutas fijas)
`%USERPROFILE%\.comfy-cloud\config.json`. Lo escriben los scripts; no hace falta editarlo a mano (ver [references/ssh.md](references/ssh.md)):
- `data_dir`: carpeta con `perfiles\` e `instancias\` (reportes). Si `Check` da `data_dir=MISSING`, preguntar; por defecto `Documentos\ComfyUI-Cloud` → `ssh-setup.ps1 -Action SetDataDir -Path <carpeta>` (crea también `perfiles\plantilla\`).
- `ssh_key`: llave SSH que usan `remote.ps1` y `push.ps1`.
- `runpod_api_key_file`: API key de RunPod cifrada (la guarda el usuario con `set-runpod-key.ps1` en su terminal).
- `preferences` (opcional): texto libre (GPU, nube, presupuesto, discos). `Check` lo muestra: leerlo y respetarlo. Para guardarlo: `ssh-setup.ps1 -Action SetPreferences -Text '<texto>'`.

Requisitos en el PC: Windows 10/11 con el cliente OpenSSH (viene activado en Windows 11) y una llave SSH (si no tiene, se crea en el paso 0). Python 3.8+ es **opcional**: solo sirve para el plan local; si no hay `python`, saltar el paso 3 y ejecutar `--plan` en el pod tras el paso 4. Si `python` abre la Microsoft Store o no responde, no está instalado.

## Scripts (`scripts/`, Windows PowerShell 5.1; no asumir PowerShell 7)
Llamar **siempre desde la herramienta PowerShell** con `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\scripts\<script>.ps1 ...`: muchos Windows bloquean scripts, y el Bypass aplica solo a ese proceso. Si solo hay Bash, anteponer `MSYS_NO_PATHCONV=1`: Git Bash convierte `/workspace/...` en una ruta de Windows (los scripts lo detectan y paran). Con `-File`, una lista va en **una sola cadena** separada por comas (`'a,b'`); un argumento suelto de más da error.
- `ssh-setup.ps1 -Action Check|SetDataDir|SetPreferences|UseKey|CreateKey|CopyPublicKey|Test`: configuración y conexión; ver [references/ssh.md](references/ssh.md).
- `set-runpod-key.ps1`: lo ejecuta **el usuario** en su terminal para guardar su API key de RunPod (nunca en el chat). Darle el comando completo con la ruta real de `<skill>`.
- `fetch-url.ps1 -SshCommand ... -OutDir <carpeta>`: crea `Abrir ComfyUI.url` con el enlace directo, incluido el token de Vast, sin imprimirlo.
- `get-pod.ps1 -PodId <id>`: GET de un pod de RunPod (oculta los valores de env).
- `runpod-api.ps1 -Path <endpoint>`: solo lectura (GET de pods/templates/catalog).
- `remote.ps1 -SshCommand '<ssh -p ...>'` (o `-PodHost -Port`) `-Script x.sh`: sube un .sh (lo pasa a LF) y lo ejecuta con bash, con timeout. PS 5.1 rompe las comillas al pasarlas a ssh: **siempre** escribir los comandos remotos en un .sh en el scratchpad.
- `push.ps1 -SshCommand ...` (o `-PodHost -Port`) `-Source 'ruta1,ruta2' -Dest <dir>`: scp recursivo con timeout; sale con 1 si falla.
- `install.py` (corre en el pod): `--list-catalog`, `--plan`, `--check`, instalar y `--validate`. Recibe `--profile`, `--include <id>` y/o `--workflow <json>`. Deja `report.json` y `comfyui-url.txt` junto a él (`/workspace/comfy-cloud/`).

## Reglas
- Saber **qué pod** antes de tocar nada. Los IDs de reportes antiguos nunca son un destino implícito.
- La skill solo prepara pods o instancias que el usuario ya tiene. Nunca rentar, crear, parar ni terminar pods ni instancias: el usuario lo hace en la web del proveedor.
- Secretos: no imprimir API keys, tokens, llaves privadas, entornos completos, `/proc/1/environ` ni cuerpos de error. Revisar solo **nombres** de variables. No pedir valores de tokens en el chat, no crear secrets y no aceptar licencias de HF ni iniciar sesión en comfy.org por el usuario. Billing fuera de alcance.
- Conservar el almacenamiento, ComfyUI, Torch/Transformers y los nodos existentes. No apagar ni reiniciar el pod, solo el proceso de ComfyUI.
- **Versión de ComfyUI**: si un paquete pide una versión mayor (`min_comfyui`), el instalador se detiene. Proponer al usuario actualizar ComfyUI (`git pull` + requirements con las versiones de Torch fijadas) o usar una imagen más nueva; no actualizar sin su sí.
- Instalaciones ligeras, sin componentes que nadie pidió. Respetar `preferences`.
- La copia maestra de un perfil no se modifica para un pod: los ajustes van en una copia en el scratchpad.

## Procedimiento
0. **Configuración y conexión** (antes de tocar la instancia): `ssh-setup.ps1 -Action Check` y seguir la tabla de [references/ssh.md](references/ssh.md) hasta tener `data_dir` y `READY`. SSH es obligatorio. La llave **siempre se elige con el usuario**: con `KEY_FOUND` o `NEEDS_CHOICE`, preguntar con AskUserQuestion (ruta y fingerprint, más la opción de crear una nueva) y luego `UseKey` o `CreateKey`; con `NEEDS_KEY`, crearla con su sí. Con usuarios nuevos, explicar la llave pública y la privada en palabras simples y guiarlos paso a paso; no dar por hecho que saben qué es SSH.
1. **Pod**: RunPod → `get-pod.ps1` (ssh host/puerto, GPU, imagen, volumen, nombres de env). Vast → el usuario pega las líneas de *Connect*. `ssh-setup.ps1 -Action Test -SshCommand '<directo>,<proxy>'` (una sola cadena) hasta `STATUS=CONNECTED`; si falla, aplicar la pista del código de error. Luego `remote.ps1` con el comando que funcionó (`echo ok; nvidia-smi --query-gpu=name,memory.total --format=csv`).
2. **Inspección** (un .sh): ruta del ComfyUI **que está corriendo** (`P=$(pgrep -f 'python.*main.py' | head -1); readlink /proc/$P/cwd; ps -o args= -p $P`). Puede haber varias copias, por ejemplo en Vast `/workspace/ComfyUI` (la que corre) y `/opt/workspace-internal/ComfyUI` (el original de la plantilla). Instalar en otra copia deja modelos y workflows invisibles en la interfaz. `install.py` detecta sola la copia y el puerto que corren: **no definir `COMFY`**, salvo que ComfyUI esté apagado. Además: `comfyui_version.py`, Python del venv, torch + cuda real, `df -h /workspace`, `custom_nodes`, cómo se lanza ComfyUI (`ps -o args=` / `supervisorctl status`) y nombres de los tokens presentes.
3. **Plan local**: `python -I <skill>\scripts\install.py --profile ... | --include ... | --workflow ... --plan`. Revisar el tamaño frente al disco libre, `min_comfyui`, `tokens_needed`, las `notes` (licencias, repos gated), `workflow_models_skipped` y `custom_nodes_not_in_profile`. `tokens_present_here` habla del PC, no del pod: la presencia en el pod la dice el paso 2 o `--check`.
   - Repo gated: dar al usuario el enlace para aceptar la licencia con su cuenta de HF y comprobar que el pod tiene `HF_TOKEN`.
   - Nodos personalizados que faltan: proponer añadirlos al perfil (`repo` de GitHub = `aux_id`, o buscar el `cnr_id` en registry.comfy.org) con el commit fijado (`git ls-remote`).
4. **Subir**: `push.ps1 -Source '<skill>\scripts\install.py,<skill>\assets\catalog,<carpeta del perfil y/o workflows>' -Dest /workspace/comfy-cloud/`.
5. **Check** en el pod: `python3 /workspace/comfy-cloud/install.py <args> --check` (el reporte dice `comfy` y `comfy_running`: deben coincidir). Comprueba el acceso a cada URL sin descargar; un 401/403 trae la pista de gated o token. Sale con 0 si todo es accesible: lo que aún no está instalado queda en `pending` (es lo normal). Sale con 2 solo si hay problemas reales, listados en `missing` (acceso, token o versión de ComfyUI).
   - Si falta un token para un LoRA propio: usar `local_assets` del perfil (scp a `<ComfyUI>/<target>`, `sha256sum` en el pod y `manual: true` en la copia). Si no hay archivo, pedir al usuario que lo descargue al PC. Lo que no se resuelva se quita de la copia y se informa.
6. **Instalar** en segundo plano, con el `cd` en su propia línea y la entrada cerrada:
   ```bash
   cd /workspace/comfy-cloud
   setsid nohup python3 install.py <args> > install.log 2>&1 < /dev/null &
   ```
   No usar `cd ... && nohup ... &`: eso manda a segundo plano una subshell que conserva la salida de ssh, y `remote.ps1` se queda esperando hasta el TIMEOUT (la instalación sí arranca). Si `COMFY` apunta a una copia distinta de la que corre, el instalador se detiene. Revisar `tail install.log` en llamadas de ≤60 s. Las descargas incompletas quedan como `.part`. Si ya existe un workflow distinto con el mismo nombre, `--replace-workflow` requiere autorización.
7. **Reiniciar solo ComfyUI** → `--validate`. RunPod sin supervisor: script de [references/runpod.md](references/runpod.md). Vast: `supervisorctl restart comfyui` ([references/vast.md](references/vast.md)). `--validate` comprueba además, por la API del ComfyUI que corre, que **la interfaz** ve los workflows (`/api/userdata`) y los modelos (`/api/models/<carpeta>`). Deja en `report.json` la `public_url`:
   - RunPod: `https://<pod>-8188.proxy.runpod.net`.
   - Vast: el túnel `trycloudflare` de ComfyUI. El enlace con token queda en `/workspace/comfy-cloud/comfyui-url.txt`; traerlo con `fetch-url.ps1 -SshCommand ... -OutDir <data_dir>\instancias\vast-<id>`, que crea `Abrir ComfyUI.url` sin imprimir el token.
8. **Reporte** local sin secretos en `<data_dir>\instancias\<proveedor>-<id>\`: `README.md`, `installation-report.json` (el `report.json` del pod) y `pod-profile.json` (el perfil o los argumentos usados).

## Entrega
Decir qué workflows quedaron y dar el **enlace directo a ComfyUI**: la `public_url` y, en Vast, la ruta del acceso directo `Abrir ComfyUI.url`; nunca escribir el token en el chat. Indicar que los workflows instalados están en el panel **Flujos de trabajo** (Workflows) de ComfyUI. Dar también las comprobaciones y lo pendiente. Distinguir *instalación validada* de *generación probada*: la generación no se prueba salvo petición. Para FLUX.1 Dev recordar que la licencia es no comercial y que el workflow USO necesita una imagen de referencia propia en LoadImage. No apagar el pod (si el usuario quiere pararlo o terminarlo, lo hace en la web del proveedor); mencionar la tarifa y si hay Network Volume (sin él, terminar el pod borra todo). No crear monitoreo recurrente sin petición.
