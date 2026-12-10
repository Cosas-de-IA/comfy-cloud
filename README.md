# comfy-cloud

Skill para Claude Code (también se instala con ChatGPT; ver abajo) que prepara ComfyUI en un pod de GPU que **ya tienes** en RunPod o Vast.ai. Descarga los modelos, sube los workflows, reinicia solo ComfyUI y comprueba que la interfaz los ve. No genera imágenes y nunca renta, para ni borra pods: eso lo haces tú en la web del proveedor.

Instala paquetes listos (Krea 2, MOSS-Image, FLUX.1 Dev + USO), los modelos que declare cualquier workflow de ComfyUI o tu propio perfil con LoRAs.

**Solo Windows 10/11**, con Claude Code (app de escritorio o CLI) o con ChatGPT. No funciona en claude.ai ni en el celular: usa PowerShell y SSH en tu PC.

## Instalar

### Con Claude Code

Como plugin (recomendado; el plugin es solo para Claude Code):
```powershell
claude plugin marketplace add Cosas-de-IA/comfy-cloud
```
```powershell
claude plugin install comfy-cloud@cosas-de-ia
```
Dentro de Claude Code también puedes escribir `/plugin marketplace add Cosas-de-IA/comfy-cloud` y luego `/plugin install comfy-cloud@cosas-de-ia`.

Sin plugin: descarga `comfy-cloud.zip` de [Releases](https://github.com/Cosas-de-IA/comfy-cloud/releases) y descomprímelo en `%USERPROFILE%\.claude\skills\`:
```powershell
Expand-Archive "$env:USERPROFILE\Downloads\comfy-cloud.zip" "$env:USERPROFILE\.claude\skills" -Force
```

Usa solo una de las dos opciones.

### Con ChatGPT

Pásale a ChatGPT el enlace del repo (https://github.com/Cosas-de-IA/comfy-cloud) y pídele que descargue e instale la skill (la carpeta `skills/comfy-cloud`). Después pídele que la use para preparar tu pod. Por ejemplo:

> Descarga la skill de https://github.com/Cosas-de-IA/comfy-cloud (la carpeta skills/comfy-cloud) e instálala.

Y cuando termine:

> Usa la skill comfy-cloud para preparar mi pod de RunPod con Krea 2.

Probado en: ChatGPT de escritorio y Codex (app). Descarga e instala la skill; después hay que pedirle que la use.

## Usar
Abre Claude Code y escribe, por ejemplo: «Prepara mi pod de RunPod con Krea 2». En ChatGPT, pídele que use la skill comfy-cloud (ver arriba). La primera vez te guía para elegir tu carpeta de datos y tu llave SSH.

Guía completa (requisitos, configuración, perfiles, seguridad): [skills/comfy-cloud/README.md](skills/comfy-cloud/README.md).

## Licencia
MIT ([LICENSE](LICENSE)). Los workflows de `skills/comfy-cloud/assets/catalog/*/workflows/` son de [Comfy-Org/workflow_templates](https://github.com/Comfy-Org/workflow_templates) (MIT, Comfy Org): ver [THIRD_PARTY_NOTICES.md](skills/comfy-cloud/assets/catalog/THIRD_PARTY_NOTICES.md). La skill no incluye modelos, solo sus enlaces; cada modelo tiene su propia licencia (FLUX.1 [dev] es no comercial).
