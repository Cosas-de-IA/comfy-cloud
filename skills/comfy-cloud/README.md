# comfy-cloud: ComfyUI en RunPod o Vast.ai con Claude Code o ChatGPT

Skill para Claude Code (también se instala con ChatGPT; ver «Opción C») que prepara ComfyUI en un pod de GPU que ya tienes rentado (RunPod o Vast.ai): descarga los modelos, sube los workflows, reinicia solo ComfyUI y comprueba que la interfaz los ve. **No genera imágenes** ni renta máquinas por su cuenta.

Qué puede instalar:
- **Paquetes listos**: Krea 2 (texto a imagen), MOSS-Image (texto a imagen) y FLUX.1 Dev + USO (imagen con referencia; licencia **no comercial**). Todos se bajan de repos públicos de Comfy-Org, sin token.
- **Cualquier workflow de ComfyUI** que declare sus modelos (las plantillas oficiales lo hacen).
- **Tu perfil**: un JSON con tus LoRAs, nodos y workflows, para repetir la misma instalación en cada pod.

## Requisitos
- Windows 10 u 11 con el **cliente OpenSSH** (en Windows 11 viene activado; si no: *Configuración → Aplicaciones → Características opcionales → Cliente OpenSSH*).
- Claude Code (app de escritorio o CLI), o ChatGPT (ver «Opción C»).
- Una cuenta en RunPod o Vast.ai con un pod/instancia de la plantilla de ComfyUI.
- Conexión por **SSH** al pod. Si no tienes llave SSH, Claude te ayuda a crear una; si ya tienes, te pregunta cuál usar.
- **Opcional**: Python 3.8 o superior (python.org, marcar «Add python.exe to PATH»). Solo sirve para revisar el plan en tu PC antes de subir nada.

Solo funciona en Windows: los scripts `.ps1` (conexión, subida, API de RunPod) usan el OpenSSH y el cifrado de Windows.

## Instalación
En Claude Code, elige **una** de las opciones A o B (no las dos: tendrías la skill repetida). Con ChatGPT, usa la C.

**Opción A: como plugin, desde GitHub** (recomendada; se puede actualizar; el plugin es solo para Claude Code). En una terminal:
```powershell
claude plugin marketplace add Cosas-de-IA/comfy-cloud
```
```powershell
claude plugin install comfy-cloud@cosas-de-ia
```
O dentro de Claude Code: `/plugin marketplace add Cosas-de-IA/comfy-cloud` y después `/plugin install comfy-cloud@cosas-de-ia`. Para actualizar: `claude plugin update comfy-cloud@cosas-de-ia`.

**Opción B: a mano, con el zip.** Descarga `comfy-cloud.zip` de [Releases](https://github.com/Cosas-de-IA/comfy-cloud/releases) y descomprímelo en `%USERPROFILE%\.claude\skills\`. Tiene que quedar `%USERPROFILE%\.claude\skills\comfy-cloud\SKILL.md` (no `...\comfy-cloud\comfy-cloud\SKILL.md`). Desde PowerShell:
```powershell
Expand-Archive "$env:USERPROFILE\Downloads\comfy-cloud.zip" "$env:USERPROFILE\.claude\skills" -Force
```

**Opción C: con ChatGPT.** Pásale a ChatGPT el enlace del repo (https://github.com/Cosas-de-IA/comfy-cloud) y pídele que descargue e instale la skill (la carpeta `skills/comfy-cloud`). Después pídele que la use para preparar tu pod. Por ejemplo:

> Descarga la skill de https://github.com/Cosas-de-IA/comfy-cloud (la carpeta skills/comfy-cloud) e instálala.

Y cuando termine:

> Usa la skill comfy-cloud para preparar mi pod de RunPod con Krea 2.

Probado en: ChatGPT de escritorio y Codex (app). Descarga e instala la skill; después hay que pedirle que la use.

**Primer uso.** Abre Claude Code y escribe, por ejemplo: «Prepara mi pod de RunPod con Krea 2» (o `/comfy-cloud:comfy-cloud` si la instalaste como plugin, `/comfy-cloud` si fue con el zip). En ChatGPT, pídele que use la skill comfy-cloud, como en la opción C. La primera vez, Claude te guía para:
- elegir la carpeta de tus datos (por defecto `Documentos\ComfyUI-Cloud`);
- crear o elegir tu llave SSH y pegar la parte pública en RunPod o Vast (te explica qué es y dónde va);
- opcional, guardar tu API key de RunPod con `set-runpod-key.ps1`: Claude te da el comando exacto y tú lo ejecutas en tu terminal (la key nunca va en el chat).

## Tu configuración
Todo lo tuyo vive fuera de la skill, en `%USERPROFILE%\.comfy-cloud\`:

| Archivo / campo | Qué es | Quién lo escribe |
|---|---|---|
| `config.json` → `data_dir` | Carpeta con `perfiles\` (qué instalar) e `instancias\` (reportes de cada pod) | Claude, con tu respuesta |
| `config.json` → `ssh_key` | Ruta de tu llave privada SSH | Claude, con tu permiso |
| `config.json` → `runpod_api_key_file` | Ruta de la API key de RunPod cifrada | `set-runpod-key.ps1` |
| `config.json` → `preferences` | Texto libre: GPU preferida, nube, presupuesto... Claude lo respeta | Claude, si se lo pides |
| `runpod-api-key.xml` | API key cifrada con tu usuario de Windows (DPAPI): no sirve en otro PC ni con otro usuario | `set-runpod-key.ps1` |

Ejemplo de `config.json`:
```json
{
  "data_dir": "C:\\Users\\Ana\\Documents\\ComfyUI-Cloud",
  "ssh_key": "C:\\Users\\Ana\\.ssh\\comfy_cloud_ed25519",
  "runpod_api_key_file": "C:\\Users\\Ana\\.comfy-cloud\\runpod-api-key.xml",
  "preferences": "RTX 4090 en Secure Cloud; máximo 1 USD/h; sin Network Volume"
}
```
No hace falta editarlo a mano. Para probar sin tocar tu configuración: variable de entorno `COMFY_CLOUD_CONFIG=<otra ruta>\config.json`.

## Perfiles
Un perfil es una carpeta en `<data_dir>\perfiles\<nombre>\` con `profile.json` y, si quieres, `workflows\`. La skill deja una copia de ejemplo en `perfiles\plantilla\`. Formato: `references/profile-format.md`. También puedes pedir: «crea un perfil con Krea 2 y mi LoRA de Hugging Face <enlace>».

## Seguridad y privacidad
- La skill nunca imprime API keys, tokens ni tu llave privada, y no pide tokens en el chat. Los tokens de Hugging Face o Civitai se configuran en el pod (variables `HF_TOKEN` / `CIVITAI_TOKEN`).
- Un token solo se envía por https a su dominio (Hugging Face o Civitai).
- De un workflow ajeno solo se descargan modelos de Hugging Face, Civitai o GitHub, y siempre dentro de `ComfyUI/models/`.
- Nunca renta, crea, para ni borra pods o instancias: eso lo haces tú en la web de RunPod o Vast.ai. La API de RunPod solo se usa para leer los datos de tu pod.
- En Vast, el acceso directo `Abrir ComfyUI.url` contiene el token de tu instancia: no lo compartas ni lo guardes en una carpeta sincronizada pública.
- Licencias de los modelos: FLUX.1 [dev] es de uso no comercial. Los repos «gated» de Hugging Face exigen que aceptes sus condiciones tú, en la web.

## Licencia
- La skill: MIT (`LICENSE`).
- Los 3 workflows de `assets/catalog/*/workflows/` son de [Comfy-Org/workflow_templates](https://github.com/Comfy-Org/workflow_templates), con licencia MIT de Comfy Org; su aviso está en `assets/catalog/THIRD_PARTY_NOTICES.md`.
- La skill no incluye ni redistribuye modelos, solo sus enlaces de descarga. Cada modelo tiene su propia licencia.

## Desinstalar
Plugin: `claude plugin uninstall comfy-cloud@cosas-de-ia`. Zip: borra `%USERPROFILE%\.claude\skills\comfy-cloud\`. Para borrar también tu configuración, borra `%USERPROFILE%\.comfy-cloud\`. Tu carpeta de datos (`data_dir`) no se toca.

## Contenido
- `SKILL.md`: instrucciones para Claude.
- `references/`: SSH, RunPod, Vast.ai, catálogo y formato de perfil.
- `scripts/`: `install.py` (corre en el pod) y los `.ps1` de Windows.
- `assets/catalog/`: paquetes predefinidos con su workflow oficial de ComfyUI ([Comfy-Org/workflow_templates](https://github.com/Comfy-Org/workflow_templates)).
- `LICENSE`: licencia MIT de la skill.
