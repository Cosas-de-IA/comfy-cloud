# Formato de perfil (`profile.json`)

Un perfil es una carpeta en `<data_dir>\perfiles\<nombre>\` (`data_dir` sale de `%USERPROFILE%\.comfy-cloud\config.json`):

```
<nombre>/
  profile.json
  workflows/      # .json de ComfyUI listados en "workflows"
  local_nodes/    # opcional: nodos propios (un __init__.py cada uno)
```

Plantilla: `assets/profile-template.json`. `ssh-setup.ps1 -Action SetDataDir` la copia a `perfiles/plantilla/` si no existe.

`install.py` valida el perfil antes de empezar y explica qué campo falla (también acepta JSON con BOM, como los que guarda el Bloc de notas).

## Campos

| Campo | Uso |
|---|---|
| `id` | Nombre del perfil (va al reporte). Si falta, se usa el nombre de la carpeta. Para una copia por pod: `<id>-<podid>`. |
| `description` | Texto libre. |
| `comfy_default` | Ruta de ComfyUI si no se define `COMFY`. RunPod 2.x: `/workspace/runpod-slim/ComfyUI`; Vast: `/workspace/ComfyUI`. |
| `comfy_port` | Puerto **local** de ComfyUI para `--validate` (RunPod 8188; Vast suele ser 18188 detrás de Caddy). |
| `report_dir` | Opcional. Carpeta local de reportes; por defecto `<data_dir>\instancias`. |
| `include` | Paquetes del catálogo (`krea2-t2i`, `moss-image-t2i`, `flux1-dev-uso-ref`). Aportan modelos, nodos y su workflow oficial. Ver [catalog.md](catalog.md). |
| `models_from_workflows` | `true` (por defecto): añade los modelos que declaran los workflows (`properties.models`: nombre, url, carpeta, hash). `false` para usar solo la lista explícita. |
| `min_comfyui` | Versión mínima propia (se combina con la de los paquetes). |
| `local_assets` | `{ "nombre del modelo": "ruta en el PC" }`. Solo lo usa Claude: si falta el token, sube ese archivo por scp. El instalador lo ignora. |
| `models[]` | `name`, `url`, `target` (relativo a ComfyUI y **dentro de `models/`**, p. ej. `models/loras/x.safetensors`; sin `..`), `sha256` (o null), `token_env` (`HF_TOKEN`, `CIVITAI_TOKEN` o null; **null si el repo es público**: con token, `--check` exige que el pod lo tenga), opcionales `bytes` y `manual: true` (no se descarga, solo se verifica: subido a mano). Un token solo se envía por https a su dominio (`HF_TOKEN` → huggingface.co, `CIVITAI_TOKEN` → civitai.com). |
| `nodes[]` | `repo`, `folder` (nombre simple), `commit` (fijado), opcional `skip_requirements: true`. |
| `llm[]` | Repos de HF descargados con `snapshot_download`: `name`, `repo`, `revision`, `target` (dentro de `models/`), `weights[]` (`file`, `bytes`, `sha256`), `required_files[]`, opcionales `processor_repo`, `ignore_patterns` y `token_env` (repo gated). Necesita `huggingface_hub` en el python que ejecuta `install.py`. |
| `qwenvl_registry` | null, o `{ "folder": "ComfyUI-QwenVL", "node": "AILab_QwenVL" }` para escribir los `llm` en el desplegable de ComfyUI-QwenVL (hace copia `.before-comfy-cloud`). |
| `local_nodes[]` | `folder`, `source` (relativo al perfil), `sha256`. |
| `workflows[]` | Nombres de archivo dentro de `workflows/`. |

**Orden y duplicados**: se toman primero los modelos de los paquetes, luego los del perfil y al final los leídos de los workflows. Si dos apuntan al mismo `target`, gana el primero, porque el catálogo y el perfil traen sha256 y tamaño verificados.

**Modelos leídos de workflows**: solo se aceptan URLs https de huggingface.co, civitai.com, github.com o githubusercontent.com, con nombre y carpeta simples. El resto aparece en `workflow_models_skipped` del `--plan`; si el usuario confía en ese enlace, añadirlo a `models[]` del perfil a mano.

**Mínimo útil**: un perfil puede ser solo `{"id": "mi-perfil", "include": ["krea2-t2i"], "models": [<mi LoRA>]}`. Sin perfil: `install.py --include krea2-t2i --workflow mi.json`.

**En el pod**, `install.py` busca el catálogo en `catalog/`, junto a él. Por eso se suben `install.py` y `assets/catalog` a la misma carpeta (`/workspace/comfy-cloud/`).

En el JSON, las rutas de Windows se escriben con `/` (`D:/ruta/archivo`): una `\` sin escapar rompe el JSON.

## Alias de tokens
El instalador acepta `HF_TOKEN`/`HUGG_TOKEN`/`HUGGING_FACE_HUB_TOKEN` y `CIVITAI_TOKEN`/`CIVITAI_API_KEY`, leídos del entorno o de `/proc/1/environ`. Nunca imprime valores; `--plan` solo dice si están presentes.

## Copia por pod
La copia maestra del perfil no se toca. Para ajustes de un pod (quitar un modelo que aún no está disponible, marcar `manual: true`, cambiar `comfy_default`), crear una copia en el scratchpad y subir esa. Guardarla después como `pod-profile.json` en el reporte.

## Sacar sha256 de un archivo local
```powershell
(Get-FileHash -Algorithm SHA256 'D:\ruta\archivo.safetensors').Hash.ToLower()
```
