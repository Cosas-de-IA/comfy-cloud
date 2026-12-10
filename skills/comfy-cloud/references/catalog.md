# Catálogo de paquetes (`assets/catalog/`)

Paquetes predefinidos. Todos son **públicos**: no piden token ni aceptar términos (verificado el 2026-12-08). Cada uno es `assets/catalog/<id>/package.json` y trae el workflow oficial de ComfyUI ([Comfy-Org/workflow_templates](https://github.com/Comfy-Org/workflow_templates), commit `3e3621bf`). Se usan con `"include": [...]` en el perfil o con `--include <id>`.

| id | Qué es | Descarga | ComfyUI | Repos (todos públicos) |
|---|---|---|---|---|
| `krea2-t2i` | Krea 2 Turbo fp8, texto a imagen (incluye el LoRA de estilo darkbrush que usa la plantilla) | 19.1 GB | (sin mínimo conocido) | Comfy-Org/Krea-2 |
| `moss-image-t2i` | MOSS-Image SFT int8, texto a imagen (Apache 2.0) | 13.0 GB | ≥ 0.42.0 | Comfy-Org/MOSS-Image |
| `flux1-dev-uso-ref` | FLUX.1 Dev fp8 + USO: imagen a partir de una imagen de referencia de personaje o estilo (LoadImage → USO Character Reference) | 18.6 GB | (sin mínimo conocido) | Comfy-Org/Flux-1-Dev, Comfy-Org/sigclip_vision_384, Comfy-Org/USO-1.0 |

`python3 install.py --list-catalog` lista los paquetes; `--plan` muestra sus `notes`.

Avisos:
- **FLUX.1 [dev]** tiene licencia **no comercial** (FLUX.1 [dev] Non-Commercial License). La copia de Comfy-Org no pide aceptarla, pero la licencia sigue aplicando: avisar al usuario.
- Los repos `Comfy-Org/flux1-dev` y `Comfy-Org/USO_1.0_Repackaged` se renombraron a `Flux-1-Dev` y `USO-1.0`. La plantilla trae los enlaces viejos, que redirigen. El paquete usa los nuevos y el instalador no duplica descargas (mismo destino).

## Modelos de otros repos protegidos (gated) en Hugging Face (workflows o perfiles del usuario)
- Un repo con acceso restringido («gated», p. ej. los originales de black-forest-labs) exige aceptar su licencia **una vez** en la web de HF con la cuenta dueña del `HF_TOKEN`. Sin eso, la descarga da 401/403 aunque haya token.
- La skill **no** acepta licencias por el usuario: le muestra el enlace del repo y espera a que confirme. `--check` marca el 401/403 con esa pista.
- Si existe una copia pública en Comfy-Org, preferirla (como con FLUX.1 Dev).
- HF no publica el sha256 de un repo gated sin login: esos modelos se verifican por tamaño (`bytes`) y por la cabecera safetensors.

## Paquetes solo de API (si algún día se añaden)
`api_only: true` → no se descarga nada, solo se copia el workflow. Los nodos de API (partner nodes) exigen sesión en comfy.org y créditos. La skill nunca inicia sesión ni compra créditos por el usuario.

## Añadir un paquete
1. Buscar la plantilla oficial en `templates/` de Comfy-Org/workflow_templates (o un workflow de confianza que traiga `properties.models`).
2. Sacar tamaños y sha256 de `https://huggingface.co/api/models/<repo>/tree/main?recursive=1` (`lfs.oid` = sha256) y si es gated de `https://huggingface.co/api/models/<repo>` (`gated`). Usar `curl -L`: los repos renombrados redirigen.
3. Crear `assets/catalog/<id>/package.json` (`id`, `title`, `min_comfyui`, `notes`, `source`, `total_gb`, `models`, `nodes`, `workflows`) y copiar el workflow a `workflows/`.
4. Probar con `--include <id> --plan`.
