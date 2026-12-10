# RunPod

## Credenciales locales
- API key cifrada con DPAPI en `runpod_api_key_file` de config.json (por defecto `%USERPROFILE%\.comfy-cloud\runpod-api-key.xml`, junto a config.json; si ya existía en `%LOCALAPPDATA%\comfy-cloud\` se sigue usando esa). Nunca imprimirla. Si falta, el usuario la crea en *Settings → API Keys* de RunPod y ejecuta en **su** terminal `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\scripts\set-runpod-key.ps1` (nunca pegarla en el chat). La usan `scripts/get-pod.ps1` (GET de un pod) y `scripts/runpod-api.ps1` (GET de pods/templates/catalog). Ninguno crea, para ni termina pods: eso lo hace el usuario en la web de RunPod.
- Llave SSH: la de `ssh_key` en config.json (paso 0, [ssh.md](ssh.md)).
- Secrets de RunPod: guardar un secret no lo inyecta en todos los pods; verificar desde el pod (solo nombres). Si falta `HF_TOKEN`, el usuario lo añade al pod en la web de RunPod. Pedir el nombre (nunca el valor) de los secrets.

## API
- Docs: https://docs.runpod.io/api-v2/. `get-pod.ps1` prueba `https://api.runpod.io/v2` y luego `https://rest.runpod.io/v1`.
- `ssh.direct` trae host/puerto/usuario y permite SCP. `ssh.proxy` (ssh.runpod.io) requiere PTY y no admite SCP: transferir solo archivos pequeños en base64 por fragmentos, sin secretos, o pedir SSH directo.
- Esperas de ≤60 s con avances; si en 10 min no arranca o no conecta, parar y consultar.

## Plantilla `runpod/comfyui` 2.x
- ComfyUI: `/workspace/runpod-slim/ComfyUI`; Python: `.venv-cu128/bin/python` (verificar la versión real de Torch/CUDA, no reinstalar). El `python` del venv es un enlace a `/usr/bin/python3.12`, así que `readlink /proc/<pid>/exe` muestra el del sistema: es normal.
- Sin `supervisorctl`. ComfyUI es hijo de `/start.sh`, que mantiene vivo el contenedor aunque ComfyUI salga y **no** lo relanza solo. Reiniciar solo ComfyUI con un .sh por `remote.ps1` (probado en `runpod/comfyui:2.1.0`, ComfyUI 0.35.0, el 2026-12-09; vuelve en ~7 s y la sesión SSH queda libre):
  ```bash
  PID=$(pgrep -f 'python.*main.py' | head -1)
  DIR=$(readlink /proc/$PID/cwd)
  ARGS=$(ps -o args= -p $PID | sed -E 's/^[^ ]*python[0-9.]* +main\.py//')   # argumentos reales
  kill -TERM "$PID"
  for i in $(seq 1 15); do kill -0 "$PID" 2>/dev/null || break; sleep 1; done
  cd "$DIR"
  source .venv-cu128/bin/activate
  setsid nohup python main.py $ARGS > /workspace/comfyui.log 2>&1 < /dev/null &
  for i in $(seq 1 60); do [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8188/)" = 200 ] && break; sleep 1; done
  ```
  Matar solo ese PID, nunca por globs amplios. El `cd` va en su propia línea: con `cd ... && setsid nohup ... &` la sesión SSH se queda esperando hasta el TIMEOUT. El log nuevo de ComfyUI queda en `/workspace/comfyui.log`.
- URL: `https://<pod-id>-8188.proxy.runpod.net`; comprobar HTTP 200 antes de entregar.
- Pod sin Network Volume: avisar que terminarlo borra todo lo instalado. Si además `/workspace` no es un punto de montaje propio (`mount | grep ' /workspace '` vacío, `mounts` vacío en `get-pod.ps1`), está en el disco del contenedor y pararlo también lo borra.
- Civicomfy y KJNodes suelen venir en la plantilla (commits distintos al perfil): conservarlos.
