"""Instalador generico de perfiles ComfyUI para pods en la nube (RunPod, Vast.ai...).

Se ejecuta DENTRO del pod. Uso:
  python3 install.py --list-catalog                              # paquetes predefinidos (catalog/ junto al script)
  python3 install.py --include krea2-t2i --include moss-image-t2i --plan   # sin perfil
  python3 install.py --workflow /ruta/mi_workflow.json --plan    # modelos que declara un workflow
  python3 install.py --profile /workspace/comfy-cloud/<perfil>/profile.json --plan
  python3 install.py --profile ... --check       # torch/CUDA + acceso a fuentes privadas, sin descargar
  python3 install.py --profile ...               # instala (nodos, modelos, LLMs, workflows)
  python3 install.py --profile ... --validate    # tras reiniciar ComfyUI: archivos + object_info

Variables opcionales: COMFY (ruta de ComfyUI), PY (python del entorno de ComfyUI),
COMFY_PORT (puerto local de ComfyUI para --validate). Sin COMFY/COMFY_PORT se usan la carpeta y el
puerto del ComfyUI que esta corriendo (algunas imagenes traen varias copias de ComfyUI).
--validate comprueba tambien lo que ve la interfaz (API) y deja la URL publica en report.json;
el enlace con token (Vast) va a comfyui-url.txt y nunca se imprime.
report.json, comfyui-url.txt y runtime-constraints.txt se escriben SIEMPRE junto a install.py
(/workspace/comfy-cloud/), uses --profile, --include o --workflow.
Nunca imprime valores de tokens. Conserva Torch/Transformers ya instalados.
Seguridad: los destinos deben quedar dentro de <ComfyUI>/models/; los modelos que declara un workflow
solo se descargan por https de hosts conocidos; un token solo se envia al dominio de su servicio.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path, PurePosixPath

HERE = Path(__file__).resolve().parent  # salida fija: report.json, comfyui-url.txt, runtime-constraints.txt
TOKEN_ALIASES = {
    'HF_TOKEN': ['HF_TOKEN', 'HUGG_TOKEN', 'HUGGING_FACE_HUB_TOKEN'],
    'CIVITAI_TOKEN': ['CIVITAI_TOKEN', 'CIVITAI_API_KEY'],
}
# Un token solo viaja a su dominio (o subdominios). Evita que un perfil o workflow ajeno lo filtre.
TOKEN_HOSTS = {'HF_TOKEN': ('huggingface.co', 'hf.co'), 'CIVITAI_TOKEN': ('civitai.com',)}
PYTHON_CANDIDATES = ['.venv-cu128/bin/python', '.venv/bin/python', 'venv/bin/python', '/venv/main/bin/python']
SAFE_NAME = re.compile(r'^[\w.\- ()+\[\]]+$')


def host_of(url):
    return (urllib.parse.urlparse(url).hostname or '').lower()


def host_in(url, domains):
    h = host_of(url)
    return any(h == d or h.endswith('.' + d) for d in domains)


def safe_target(target, what):
    """Ruta relativa a ComfyUI, dentro de models/, sin '..' ni rutas absolutas."""
    p = PurePosixPath(str(target).replace('\\', '/'))
    if p.is_absolute() or '..' in p.parts or len(p.parts) < 3 or p.parts[0] != 'models':
        raise RuntimeError('%s: destino no permitido %r (debe ser models/<carpeta>/<archivo>, sin "..")' % (what, str(target)))
    return str(p)


def inside(base, path):
    """Comprueba (ya resuelto) que path cae dentro de base: ultima defensa contra enlaces o '..'."""
    base, path = Path(base).resolve(), Path(path).resolve()
    if path != base and base not in path.parents:
        raise RuntimeError('Ruta fuera de %s: %s' % (base, path))
    return path


def read_json(path, what):
    """Lee JSON aceptando BOM (Notepad, PowerShell 5.1) y con un error claro en vez de un traceback."""
    path = Path(path)
    if not path.is_file():
        raise RuntimeError('No existe %s: %s' % (what, path))
    try:
        return json.loads(path.read_text(encoding='utf-8-sig'))
    except (ValueError, UnicodeDecodeError) as error:
        raise RuntimeError('%s no es un JSON valido (%s): %s' % (what, path.name, error)) from None


def check_profile(profile, source):
    """Valida el perfil antes de tocar nada; mensajes pensados para quien no programa."""
    if not isinstance(profile, dict):
        raise RuntimeError('El perfil debe ser un objeto JSON: ' + str(source))
    profile.setdefault('id', Path(source).parent.name or 'perfil')
    for i, m in enumerate(profile.get('models', []) or []):
        label = 'models[%d] (%s)' % (i, m.get('name', '?') if isinstance(m, dict) else '?')
        if not isinstance(m, dict) or not m.get('name') or not m.get('target'):
            raise RuntimeError(label + ': faltan "name" o "target"')
        if not m.get('manual') and not str(m.get('url', '')).startswith(('https://', 'http://')):
            raise RuntimeError(label + ': falta "url" (o marca "manual": true si lo subes a mano)')
        m['target'] = safe_target(m['target'], label)
    for i, x in enumerate(profile.get('llm', []) or []):
        if not isinstance(x, dict) or not x.get('name') or not x.get('repo') or not x.get('target'):
            raise RuntimeError('llm[%d]: faltan "name", "repo" o "target"' % i)
        safe_target(str(x['target']).rstrip('/') + '/x', 'llm[%d]' % i)
    for i, n in enumerate(profile.get('nodes', []) or []):
        if not isinstance(n, dict) or not n.get('repo') or not SAFE_NAME.match(str(n.get('folder', ''))):
            raise RuntimeError('nodes[%d]: faltan "repo" o "folder", o "folder" no es un nombre simple' % i)
    for i, n in enumerate(profile.get('local_nodes', []) or []):
        if not SAFE_NAME.match(str(n.get('folder', ''))) or '..' in PurePosixPath(str(n.get('source', ''))).parts:
            raise RuntimeError('local_nodes[%d]: "folder" o "source" no validos' % i)
    for w in profile.get('workflows', []) or []:
        if not SAFE_NAME.match(str(w)):
            raise RuntimeError('workflows: %r debe ser solo un nombre de archivo dentro de workflows/' % w)
    return profile


class SafeRedirect(urllib.request.HTTPRedirectHandler):
    """Quita Authorization al redirigir a otro host (p. ej. HF -> CDN)."""
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        result = super().redirect_request(req, fp, code, msg, headers, newurl)
        if result is not None and urllib.parse.urlparse(req.full_url).netloc != urllib.parse.urlparse(newurl).netloc:
            result.remove_header('Authorization')
        return result


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Para comprobar acceso: la primera respuesta basta (302 = acceso; 401/403 = gated/privado).
    Seguir la redireccion al CDN con HEAD puede colgarse."""
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def check_access(url, headers):
    opener = urllib.request.build_opener(NoRedirect())
    request = urllib.request.Request(url, method='HEAD', headers=headers)
    try:
        with opener.open(request, timeout=30) as response:
            return response.status
    except urllib.error.HTTPError as error:
        if 300 <= error.code < 400:
            return error.code
        raise


def env_names_present():
    names = set(os.environ)
    if Path('/proc/1/environ').exists():
        try:
            for entry in Path('/proc/1/environ').read_bytes().split(b'\0'):
                key, sep, _ = entry.partition(b'=')
                if sep:
                    names.add(key.decode(errors='replace'))
        except OSError:
            pass
    return names


def auth_headers(item):
    """Cabeceras de descarga. El token solo se anade si la URL es https y del dominio de ese token."""
    headers = {'User-Agent': 'ComfyCloudSetup/1.0'}
    name = item.get('token_env')
    if name:
        url = item['url']
        if not url.startswith('https://') or (name in TOKEN_HOSTS and not host_in(url, TOKEN_HOSTS[name])):
            raise RuntimeError('%s: no se envia %s a %s (solo por https a %s)' % (
                item['name'], name, host_of(url) or url, ', '.join(TOKEN_HOSTS.get(name, ('su dominio',)))))
        headers['Authorization'] = 'Bearer ' + get_token(name)
    return headers


def get_token(name):
    names = TOKEN_ALIASES.get(name, [name])
    found = {}
    if Path('/proc/1/environ').exists():
        try:
            for entry in Path('/proc/1/environ').read_bytes().split(b'\0'):
                key, sep, value = entry.partition(b'=')
                if sep and key.decode(errors='replace') in names:
                    found[key.decode()] = value.decode()
        except OSError:
            pass
    value = next((os.environ.get(k) or found.get(k) for k in names if os.environ.get(k) or found.get(k)), None)
    if not value or '{{' in value:
        raise RuntimeError('Falta o no se resolvio la variable: ' + name + ' (alias: ' + ', '.join(names) + ')')
    return value


def sha256_of(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(16 * 1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def verify(path, item):
    if not path.is_file():
        raise RuntimeError('Falta archivo: ' + str(path))
    if item.get('bytes') and path.stat().st_size != item['bytes']:
        raise RuntimeError('Tamano distinto: ' + path.name)
    if item.get('sha256') and sha256_of(path) != item['sha256'].lower():
        raise RuntimeError('Hash distinto: ' + path.name)
    if '.safetensors' in path.suffixes:
        with path.open('rb') as stream:
            length = struct.unpack('<Q', stream.read(8))[0]
            if not 0 < length < 100_000_000:
                raise RuntimeError('Cabecera safetensors invalida: ' + path.name)
            header = json.loads(stream.read(length))
        offsets = [v['data_offsets'][1] for k, v in header.items() if k != '__metadata__']
        if not offsets or max(offsets) + length + 8 != path.stat().st_size:
            raise RuntimeError('Modelo incompleto: ' + path.name)


def copy_preserving(source, target, replace=False):
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists() or replace:
        shutil.copy2(source, target)
    elif source.read_bytes() != target.read_bytes():
        raise RuntimeError('El archivo existente es distinto; conservarlo o autorizar reemplazo: ' + str(target))


def find_python(comfy):
    if os.environ.get('PY'):
        return os.environ['PY']
    for candidate in PYTHON_CANDIDATES:
        path = Path(candidate) if candidate.startswith('/') else comfy / candidate
        if path.is_file():
            return str(path)
    return None


def running_comfy():
    """(carpeta, argumentos) del ComfyUI que esta corriendo, leidos de /proc; None si no hay.
    Importa porque algunas imagenes traen varias copias (Vast: /workspace/ComfyUI y
    /opt/workspace-internal/ComfyUI): solo lo instalado en la copia que corre se ve en la interfaz."""
    proc = Path('/proc')
    if not proc.is_dir():
        return None
    for entry in proc.iterdir():
        if not entry.name.isdigit():
            continue
        try:
            argv = [a.decode(errors='replace') for a in (entry / 'cmdline').read_bytes().split(b'\0') if a]
            if not any(Path(a).name.startswith('python') for a in argv):
                continue
            script = next((a for a in argv if a.endswith('main.py')), None)
            if not script:
                continue
            path = Path(script) if script.startswith('/') else Path(os.readlink(entry / 'cwd')) / script
            if path.is_file() and (path.parent / 'comfy').is_dir():
                return path.parent.resolve(), argv
        except OSError:
            continue
    return None


def arg_value(argv, name):
    for i, a in enumerate(argv):
        if a == name and i + 1 < len(argv):
            return argv[i + 1]
        if a.startswith(name + '='):
            return a.split('=', 1)[1]
    return None


def instance_env(name):
    """Variable del entorno, de /etc/environment (Vast) o de /proc/1/environ (RunPod: las sesiones SSH
    no siempre heredan el entorno del contenedor). Nunca se imprime el valor."""
    if os.environ.get(name):
        return os.environ[name]
    try:
        for line in Path('/etc/environment').read_text(errors='replace').splitlines():
            if line.startswith(name + '='):
                return line.split('=', 1)[1].strip().strip('"').strip("'")
    except OSError:
        pass
    try:
        for entry in Path('/proc/1/environ').read_bytes().split(b'\0'):
            key, sep, value = entry.partition(b'=')
            if sep and key.decode(errors='replace') == name and value:
                return value.decode(errors='replace')
    except OSError:
        pass
    return None


def local_json(url, timeout=10):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            return json.load(response)
    except (urllib.error.URLError, OSError, ValueError):
        return None


def public_urls(local_port):
    """URL publica de ComfyUI: (sin_token, con_token_o_None). Nunca se imprime el token."""
    pod = instance_env('RUNPOD_POD_ID')
    if pod:
        url = 'https://%s-%d.proxy.runpod.net' % (pod, local_port)
        return url, None
    portal = instance_env('PORTAL_CONFIG')
    if not portal and not instance_env('VAST_CONTAINERLABEL'):
        return None, None
    # PORTAL_CONFIG: "host:puerto_externo:puerto_interno:/ruta:Nombre|..." (Caddy publica el externo).
    external = None
    for part in (portal or '').split('|'):
        fields = part.split(':')
        if len(fields) >= 3 and fields[2] == str(local_port):
            external = fields[1]
    external = external or '8188'
    url = None
    tunnels = local_json('http://localhost:11112/get-all-quick-tunnels') or []
    for t in tunnels if isinstance(tunnels, list) else []:
        if str(t.get('targetUrl', '')).rstrip('/').endswith(':' + external) and t.get('tunnelUrl'):
            url = t['tunnelUrl'].rstrip('/')
    if not url:
        ip, mapped = instance_env('PUBLIC_IPADDR'), instance_env('VAST_TCP_PORT_' + external)
        if ip and mapped:
            url = 'http://%s:%s' % (ip, mapped)
    if not url:
        return None, None
    token = instance_env('OPEN_BUTTON_TOKEN')
    return url, (url + '/?token=' + token if token else None)


MODEL_URL_HOSTS = ('huggingface.co', 'civitai.com', 'github.com', 'githubusercontent.com')


def find_catalog(explicit=None):
    here = Path(__file__).resolve().parent
    for candidate in ([Path(explicit)] if explicit else []) + [here / 'catalog', here.parent / 'assets' / 'catalog']:
        if candidate.is_dir():
            return candidate
    return None


def workflow_models(path, skipped=None):
    """Modelos que un workflow de ComfyUI declara en node.properties.models (plantillas oficiales y
    workflows guardados con versiones recientes), y paquetes de nodos no-core (cnr_id / aux_id).
    Un workflow puede venir de internet: solo se aceptan https de MODEL_URL_HOSTS y nombres simples
    (nada de '../'); lo rechazado va a `skipped` para que el plan lo muestre."""
    models, packs = {}, {}
    skipped = skipped if skipped is not None else []
    def walk(o):
        if isinstance(o, dict):
            props = o.get('properties')
            if isinstance(props, dict) and 'type' in o:
                for m in props.get('models', []) or []:
                    if not isinstance(m, dict) or not (m.get('url') and m.get('name') and m.get('directory')):
                        continue
                    url, name, folder = str(m['url']), str(m['name']), str(m['directory'])
                    reason = None
                    if not url.startswith('https://') or not host_in(url, MODEL_URL_HOSTS):
                        reason = 'host no permitido: ' + (host_of(url) or url)
                    elif not SAFE_NAME.match(name) or not all(SAFE_NAME.match(s) for s in folder.split('/')):
                        reason = 'nombre o carpeta no validos'
                    if reason:
                        skipped.append('%s (%s): %s' % (name, path.name, reason))
                        continue
                    target = 'models/%s/%s' % (folder, name)
                    models[target] = {
                        'name': name, 'url': url, 'target': target,
                        'sha256': m.get('hash') if m.get('hash_type', 'sha256') == 'sha256' else None,
                        'token_env': 'HF_TOKEN' if host_in(url, TOKEN_HOSTS['HF_TOKEN']) and m.get('private') else None,
                        'from_workflow': path.name}
                pack = props.get('aux_id') or props.get('cnr_id')
                if pack and pack != 'comfy-core':
                    packs.setdefault(pack, set()).add(o['type'])
            for v in o.values():
                walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)
    walk(read_json(path, 'el workflow'))
    return list(models.values()), {k: sorted(v) for k, v in packs.items()}


def resolve(profile, root, catalog, extra_workflows=()):
    """Une perfil + paquetes del catalogo (include) + workflows sueltos en una sola lista sin duplicados."""
    for key in ['models', 'nodes', 'llm', 'workflows', 'local_nodes', 'include']:
        profile.setdefault(key, [])
    profile['workflow_files'] = [{'name': n, 'path': root / 'workflows' / n} for n in profile['workflows']]
    profile['packages'] = []
    profile['min_comfyui'] = profile.get('min_comfyui')
    own_models, own_nodes = profile['models'], profile['nodes']
    profile['models'], profile['nodes'] = [], []
    for pid in profile['include']:
        if not catalog or not (catalog / pid / 'package.json').is_file():
            raise RuntimeError('Paquete no encontrado en el catalogo: ' + pid)
        pkg = read_json(catalog / pid / 'package.json', 'el paquete ' + pid)
        profile['packages'].append({'id': pid, 'min_comfyui': pkg.get('min_comfyui'), 'total_gb': pkg.get('total_gb'),
                                    'gated': pkg.get('source', {}).get('hf_gated', False), 'api_only': pkg.get('api_only', False),
                                    'notes': pkg.get('notes', [])})
        if pkg.get('min_comfyui') and version_tuple(pkg['min_comfyui']) > version_tuple(profile['min_comfyui'] or '0'):
            profile['min_comfyui'] = pkg['min_comfyui']
        profile['models'] += pkg.get('models', [])
        profile['nodes'] += pkg.get('nodes', [])
        profile['workflow_files'] += [{'name': n, 'path': catalog / pid / 'workflows' / n} for n in pkg.get('workflows', [])]
    profile['models'] += own_models
    profile['nodes'] += own_nodes
    for w in extra_workflows:
        w = Path(w).resolve()
        profile['workflow_files'].append({'name': w.name, 'path': w})
    profile['custom_node_hints'] = {}
    profile['workflow_models_skipped'] = []
    if profile.get('models_from_workflows', True):
        for wf in profile['workflow_files']:
            if not wf['path'].is_file():
                raise RuntimeError('Falta el workflow: ' + str(wf['path']))
            found, packs = workflow_models(wf['path'], profile['workflow_models_skipped'])
            profile['models'] += found
            for pack, types in packs.items():
                profile['custom_node_hints'].setdefault(pack, set()).update(types)
    # Sin duplicados por destino; gana la primera entrada (catalogo/perfil, que traen sha256 verificado).
    seen, models = set(), []
    for m in profile['models']:
        if m['target'] not in seen:
            seen.add(m['target'])
            models.append(m)
    profile['models'] = models
    names = set()
    profile['workflow_files'] = [w for w in profile['workflow_files'] if not (w['name'] in names or names.add(w['name']))]
    profile['custom_node_hints'] = {k: sorted(v) for k, v in profile['custom_node_hints'].items()
                                    if not any(k.rstrip('/').lower().endswith(n['folder'].lower()) or k.lower() in n.get('repo', '').lower() for n in profile['nodes'])}
    return profile


def version_tuple(text):
    parts = []
    for piece in str(text).split('.')[:3]:
        digits = ''.join(ch for ch in piece if ch.isdigit())
        parts.append(int(digits) if digits else 0)
    return tuple(parts + [0] * (3 - len(parts)))


def comfy_version(comfy):
    path = comfy / 'comfyui_version.py'
    if path.is_file():
        for line in path.read_text().splitlines():
            if line.startswith('__version__'):
                return line.split('=', 1)[1].strip().strip('"\'')
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--profile', help='ruta a profile.json (su carpeta contiene workflows/ y local_nodes/)')
    parser.add_argument('--include', action='append', default=[], help='paquete del catalogo (repetible), p. ej. krea2-t2i')
    parser.add_argument('--workflow', action='append', default=[], help='workflow .json suelto (repetible): instala los modelos que declara')
    parser.add_argument('--catalog', help='carpeta del catalogo (por defecto ./catalog junto a install.py)')
    parser.add_argument('--list-catalog', action='store_true')
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--plan', action='store_true')
    modes.add_argument('--check', action='store_true')
    modes.add_argument('--validate', action='store_true')
    parser.add_argument('--replace-workflow', action='store_true', help='solo con autorizacion del usuario')
    parser.add_argument('--port', type=int, help='puerto local de ComfyUI para --validate')
    args = parser.parse_args()

    catalog = find_catalog(args.catalog)
    if args.list_catalog:
        for d in sorted(catalog.iterdir()) if catalog else []:
            if (d / 'package.json').is_file():
                p = read_json(d / 'package.json', 'el paquete ' + d.name)
                print('%-24s %6.1f GB  ComfyUI>=%-8s %s' % (p['id'], p.get('total_gb') or 0, p.get('min_comfyui') or '-', p['title']))
        return
    if args.profile:
        profile_path = Path(args.profile).resolve()
        root = profile_path.parent
        profile = check_profile(read_json(profile_path, 'el perfil'), profile_path)
    elif args.include or args.workflow:
        root = Path(args.workflow[0]).resolve().parent if args.workflow else Path.cwd()
        profile = {'id': 'adhoc-' + '+'.join(args.include + [Path(w).stem for w in args.workflow])}
    else:
        raise RuntimeError('Indica --profile, --include o --workflow')
    profile.setdefault('include', [])
    profile['include'] += [i for i in args.include if i not in profile['include']]
    profile = resolve(profile, root, catalog, args.workflow)

    if args.plan:
        tokens = sorted({m['token_env'] for m in profile['models'] if m.get('token_env') and not m.get('manual')})
        present = env_names_present()
        known = [m.get('bytes') for m in profile['models'] if not m.get('manual')]
        print(json.dumps({
            'profile': profile['id'],
            'packages': profile['packages'],
            'min_comfyui': profile['min_comfyui'],
            'workflows': [w['name'] for w in profile['workflow_files']],
            'models': [m['name'] + (' [manual]' if m.get('manual') else ' [de %s, %s]' % (m['from_workflow'], host_of(m['url'])) if m.get('from_workflow') else '') for m in profile['models']],
            'workflow_models_skipped': profile['workflow_models_skipped'],
            'download_gb_known': round(sum(b for b in known if b) / 1e9, 2),
            'models_without_size': [m['name'] for m in profile['models'] if not m.get('bytes') and not m.get('manual')],
            'llm': [x['name'] for x in profile['llm']],
            'nodes': [x['folder'] for x in profile['nodes']],
            'local_nodes': [x['folder'] for x in profile['local_nodes']],
            'custom_nodes_not_in_profile': profile['custom_node_hints'],
            'tokens_needed': tokens,
            # Presencia en ESTA maquina: en el PC no dice nada del pod; la del pod la comprueba --check.
            'tokens_present_here': {t: any(a in present for a in TOKEN_ALIASES.get(t, [t])) for t in tokens},
        }, indent=2, ensure_ascii=False))
        return

    installing = not args.check and not args.validate
    running = running_comfy()
    # Prioridad: COMFY explicito > el ComfyUI que esta corriendo > comfy_default del perfil.
    if os.environ.get('COMFY'):
        comfy = Path(os.environ['COMFY'])
    elif running:
        comfy = running[0]
    else:
        comfy = Path(profile.get('comfy_default', '/workspace/ComfyUI'))
    python = find_python(comfy)
    if not (comfy / 'main.py').is_file() or not python or not Path(python).is_file():
        raise RuntimeError('Inspecciona la ruta de ComfyUI y define COMFY/PY antes de seguir')
    mismatch = None
    if running and comfy.resolve() != running[0]:
        mismatch = ('COMFY=%s, pero el ComfyUI que esta corriendo es %s: lo instalado ahi no se vera en la interfaz'
                    % (comfy, running[0]))
        if installing:
            raise RuntimeError(mismatch + '. Quitar COMFY (se detecta solo) o usar esa ruta.')
    running_port = arg_value(running[1], '--port') if running else None
    port = args.port or int(os.environ.get('COMFY_PORT') or running_port or profile.get('comfy_port', 8188))
    report = {'profile': profile['id'], 'mode': 'install' if installing else 'validate' if args.validate else 'check',
              'comfy': str(comfy), 'comfy_running': str(running[0]) if running else None, 'comfy_port': port,
              'comfyui_version': comfy_version(comfy), 'python': python, 'missing': [],
              'models': [], 'llm': [], 'nodes': [], 'generation_tested': False}
    if mismatch:
        report['missing'].append(mismatch)
    if args.check:
        # En --check, lo que aun no esta instalado es lo esperado: va a 'pending' y no cuenta como error.
        # 'missing' queda solo para problemas reales (acceso, token, version de ComfyUI).
        report['pending'] = []

    def not_installed(entry):
        report['pending' if args.check else 'missing'].append(entry)
    opener = urllib.request.build_opener(SafeRedirect())

    if profile['min_comfyui']:
        current = report['comfyui_version']
        if not current or version_tuple(current) < version_tuple(profile['min_comfyui']):
            message = 'ComfyUI %s < %s requerido por el perfil: actualizar ComfyUI (con autorizacion) o usar una imagen mas nueva' % (current, profile['min_comfyui'])
            if installing:
                raise RuntimeError(message)
            report['missing'].append(message)

    if not args.validate:
        if subprocess.run([python, '-c', 'import torch; print("torch", torch.__version__); print(torch.ones(1, device="cuda"))']).returncode:
            raise RuntimeError('Torch/CUDA no funciona con %s: revisar la GPU del pod (nvidia-smi) antes de instalar' % python)
        for item in profile['models']:
            if item.get('manual'):
                continue
            try:
                headers = auth_headers(item)
            except RuntimeError as error:
                if installing:
                    raise
                report['missing'].append(item['name'] + ': ' + str(error))
                continue
            try:
                status = check_access(item['url'], headers)
                if status >= 400 or status < 200:
                    raise RuntimeError('Fallo el acceso a: ' + item['name'])
                print('acceso OK (%d): %s' % (status, item['name']), flush=True)
            except urllib.error.HTTPError as error:
                hint = ''
                if error.code in (401, 403):
                    hint = (' -> requiere token' if not item.get('token_env') else ' -> token sin acceso') + \
                           (' (si es un repo "gated" de HF: aceptar las condiciones en la web con tu cuenta y usar HF_TOKEN)' if 'huggingface.co' in item['url'] else '')
                if installing:
                    raise RuntimeError('HTTP %d en %s%s' % (error.code, item['name'], hint))
                report['missing'].append('HTTP %d en %s%s' % (error.code, item['name'], hint))

    for item in profile['nodes']:
        dest = comfy / 'custom_nodes' / item['folder']
        if not dest.exists() and installing:
            subprocess.run(['git', 'clone', item['repo'], str(dest)], check=True)
            if item.get('commit'):
                subprocess.run(['git', '-C', str(dest), 'checkout', item['commit']], check=True)
        if not dest.exists():
            not_installed(str(dest))
            continue
        commit = subprocess.check_output(['git', '-C', str(dest), 'rev-parse', 'HEAD'], text=True).strip()
        report['nodes'].append({'folder': item['folder'], 'commit': commit, 'matches_pinned': commit == item.get('commit', commit)})
        if installing and (dest / 'requirements.txt').exists() and not item.get('skip_requirements'):
            cmd = [python, '-m', 'pip', 'install']
            constraint = Path('/opt/comfyui-runtime-constraints.txt')
            if constraint.exists():
                cmd += ['-c', str(constraint)]
            # Fija las versiones de Torch/Transformers que ya funcionan antes de resolver dependencias.
            working = json.loads(subprocess.check_output([python, '-c',
                'import json,importlib\nv={}\nfor m in ("torch","torchvision","torchaudio","transformers"):\n  try: v[m]=importlib.import_module(m).__version__\n  except Exception: pass\nprint(json.dumps(v))'], text=True))
            lock = HERE / 'runtime-constraints.txt'
            lock.write_text(''.join(k + '==' + v + '\n' for k, v in working.items()))
            subprocess.run(cmd + ['-c', str(lock), '-r', str(dest / 'requirements.txt')], check=True)

    for item in profile['local_nodes']:
        dest = comfy / 'custom_nodes' / item['folder'] / '__init__.py'
        if installing:
            copy_preserving(root / item['source'], dest)
        if not dest.exists():
            not_installed(str(dest))
        else:
            verify(dest, item)

    for item in profile['models']:
        dest = inside(comfy / 'models', comfy / item['target'])
        if not dest.exists() and installing and not item.get('manual'):
            headers = auth_headers(item)
            dest.parent.mkdir(parents=True, exist_ok=True)
            partial = dest.with_suffix(dest.suffix + '.part')
            print('Descargando:', item['name'], flush=True)
            with opener.open(urllib.request.Request(item['url'], headers=headers), timeout=120) as response, partial.open('wb') as stream:
                shutil.copyfileobj(response, stream, 16 * 1024 * 1024)
            verify(partial, item)
            partial.rename(dest)
        if not dest.exists():
            not_installed(str(dest) + (' (manual: subir por scp)' if item.get('manual') else ''))
        else:
            verify(dest, item)
            report['models'].append(item['name'])

    for item in profile['llm']:
        dest = inside(comfy / 'models', comfy / item['target'])
        required = item.get('required_files', [w['file'] for w in item.get('weights', [])] or ['config.json'])
        absent = [n for n in required if not (dest / n).is_file()]
        if absent and installing:
            try:
                from huggingface_hub import snapshot_download, hf_hub_download
            except ImportError:
                raise RuntimeError('Los "llm" del perfil necesitan huggingface_hub en el python que ejecuta install.py: '
                                   'python3 -m pip install huggingface_hub (o ejecutar install.py con el python de ComfyUI)') from None
            # snapshot_download no lee /proc/1/environ: el token (si el repo lo pide) se pasa explicito.
            token = get_token(item['token_env']) if item.get('token_env') else None
            snapshot_download(repo_id=item['repo'], revision=item.get('revision'), local_dir=dest, token=token,
                              ignore_patterns=item.get('ignore_patterns', ['*.md', '.git*', '*.bin', '*.gguf']), max_workers=3)
            if item.get('processor_repo') and not (dest / 'preprocessor_config.json').exists():
                hf_hub_download(repo_id=item['processor_repo'], filename='preprocessor_config.json', local_dir=dest, token=token)
            absent = [n for n in required if not (dest / n).is_file()]
        if absent:
            not_installed(item['name'] + ': ' + ', '.join(absent))
            continue
        for weight in item.get('weights', []):
            verify(dest / weight['file'], weight)
        report['llm'].append(item['name'])

    # Opcional: registra los LLM del perfil en el desplegable de ComfyUI-QwenVL.
    qwen = profile.get('qwenvl_registry')
    if installing and qwen and not report['missing']:
        node = comfy / 'custom_nodes' / qwen.get('folder', 'ComfyUI-QwenVL')
        registry = {'hf_vl_models': {x['name']: {'repo_id': x['repo'], 'default': False, 'quantized': False,
                    'vram_requirement': {'full': 12, '8bit': 7, '4bit': 4}} for x in profile['llm']}, 'hf_text_models': {}}
        for name in qwen.get('files', ['hf_models.json', 'custom_models.json']):
            path = node / name
            backup = node / (name + '.before-comfy-cloud')
            if path.exists() and not backup.exists():
                shutil.copy2(path, backup)
            path.write_text(json.dumps(registry, indent=2))

    user_dir = arg_value(running[1], '--user-directory') if running else None
    workflows_dir = (Path(user_dir) if user_dir else comfy / 'user') / 'default' / 'workflows'
    for wf in profile['workflow_files']:
        dest = workflows_dir / wf['name']
        if installing:
            copy_preserving(wf['path'], dest, args.replace_workflow)
            print('Workflow:', dest, flush=True)
        if args.validate and not dest.exists():
            report['missing'].append(str(dest))
    report['workflows'] = [wf['name'] for wf in profile['workflow_files']]

    if args.validate:
        nodes = local_json('http://127.0.0.1:%d/object_info' % port, timeout=30)
        if not isinstance(nodes, dict):
            raise RuntimeError('ComfyUI no responde en 127.0.0.1:%d (/object_info). Si se acaba de reiniciar, '
                               'esperar y repetir --validate; si escucha en otro puerto, usar --port' % port)
        # Lo que ve la INTERFAZ (no solo el disco): workflows y modelos segun la API del ComfyUI que corre.
        # ui_api deja constancia en el reporte de lo que la interfaz ve (o de que la API no respondio).
        ui_api = {'workflows': None, 'models': {}}
        if profile['workflow_files']:
            listed = local_json('http://127.0.0.1:%d/api/userdata?%s' % (port, urllib.parse.urlencode(
                {'dir': 'workflows', 'recurse': 'true', 'split': 'false'})))
            if not isinstance(listed, list):
                report['missing'].append('La API /api/userdata no respondio: no se pudo comprobar que la interfaz vea los workflows')
                listed = []
            ui_api['workflows'] = sorted(wf['name'] for wf in profile['workflow_files'] if wf['name'] in listed)
            for wf in profile['workflow_files']:
                if wf['name'] not in listed:
                    report['missing'].append('La interfaz no muestra el workflow ' + wf['name'])
        # Los nodos registran sus carpetas con el nombre que quieren (SeedVR2: models/SEEDVR2 en disco,
        # 'seedvr2' en la API): buscar la carpeta de la API sin distinguir mayusculas.
        registered = local_json('http://127.0.0.1:%d/api/models' % port)
        registered = {f.lower(): f for f in registered if isinstance(f, str)} if isinstance(registered, list) else {}
        folders = {}
        for item in profile['models']:
            parts = Path(item['target']).parts
            if len(parts) < 3 or parts[0] != 'models':
                continue
            if parts[1] not in folders:
                api_folder = parts[1] if parts[1] in registered.values() else registered.get(parts[1].lower(), parts[1])
                folders[parts[1]] = local_json('http://127.0.0.1:%d/api/models/%s' % (port, urllib.parse.quote(api_folder)))
                if not isinstance(folders[parts[1]], list):
                    report['missing'].append('La API /api/models/%s no respondio: no se pudo comprobar que la interfaz vea esos modelos' % api_folder)
            visible = folders[parts[1]]
            name = '/'.join(parts[2:])
            if isinstance(visible, list):
                if name in visible:
                    ui_api['models'].setdefault(parts[1], []).append(name)
                else:
                    report['missing'].append('La interfaz no ve el modelo %s en %s' % (name, parts[1]))
        report['ui_api'] = ui_api
        url, url_token = public_urls(port)
        report['public_url'] = url
        if url_token:
            link = HERE / 'comfyui-url.txt'
            link.write_text(url_token + '\n')
            os.chmod(link, 0o600)
            report['public_url_with_token_file'] = str(link)
        for wf in profile['workflow_files']:
            workflow = read_json(wf['path'], 'el workflow')
            graphs = [workflow] + workflow.get('definitions', {}).get('subgraphs', [])
            subgraph_ids = {g.get('id') for g in graphs[1:]}
            types = {n['type'] for g in graphs for n in g.get('nodes', [])
                     if n.get('type') not in ('Note', 'MarkdownNote', 'Reroute', 'PrimitiveNode') and n.get('type') not in subgraph_ids}
            missing = sorted(types - nodes.keys())
            if missing:
                hints = [p for p, t in profile['custom_node_hints'].items() if set(t) & set(missing)]
                report['missing'].append(wf['name'] + ': ' + ', '.join(missing) + (' (paquetes: ' + ', '.join(hints) + ')' if hints else ''))
        if qwen:
            choices = nodes.get(qwen.get('node', 'AILab_QwenVL'), {}).get('input', {}).get('required', {}).get('model_name', [[]])[0]
            if not all(x['name'] in choices for x in profile['llm']):
                report['missing'].append('Opciones de modelo QwenVL')

    (HERE / 'report.json').write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2))
    if report['missing']:
        raise SystemExit(2)
    if args.check:
        print('CHECK_COMPLETE (pendientes de instalar: %d)' % len(report['pending']))
    else:
        print('VALIDATED_NO_GENERATION' if args.validate else 'INSTALL_COMPLETE_RESTART_COMFYUI_THEN_VALIDATE')
        if args.validate and report.get('public_url'):
            print('URL de ComfyUI: ' + report['public_url'])
            if report.get('public_url_with_token_file'):
                print('Enlace con acceso (token) en: ' + report['public_url_with_token_file'])


if __name__ == '__main__':
    try:
        main()
    except urllib.error.HTTPError as error:
        raise SystemExit('Error HTTP de descarga/acceso: ' + str(error.code)) from None
    except urllib.error.URLError:
        raise SystemExit('Fallo la conexion de descarga; no se registraron credenciales') from None
    except RuntimeError as error:
        raise SystemExit(str(error)) from None
    except subprocess.CalledProcessError as error:
        # git clone / pip install. Solo el nombre del comando: una URL de repo podria llevar credenciales.
        cmd = error.cmd if isinstance(error.cmd, list) else [str(error.cmd)]
        raise SystemExit('Fallo el comando %s (codigo %d); ver la salida de arriba' % (' '.join(map(str, cmd[:2])), error.returncode)) from None
