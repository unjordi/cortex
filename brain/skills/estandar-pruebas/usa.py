#!/usr/bin/env python3
"""usa.py — de lo que se vio al correr cada unidad de pruebas, qué archivos del repo usa. La llaman los rastreos, parados en la raíz del repo.

Entrada, un renglón por unidad:  <unidad> TAB <traza de strace -f -y, .gz> TAB <cobertura.xml o -> TAB <archivo de la unidad si dijo SKIP, o ->
Salida, un renglón por unidad:   <unidad> TAB <archivos separados por espacio>
  ruta      lo ejecuta, o lo lee y no es un programa: lo defiende
  ~ruta     solo lo lee o lo copia: si cambia se vuelve a correr, pero no lo defiende
  carpeta/  usa todo lo que hay en ella (./ es el repo entero)
  @carpeta  la lista: le importa qué archivos hay ahí, aunque no los abra. @carpeta/ es con todas las de adentro
  ?         hay algo que no se pudo ver, y la prueba se corre siempre: omitió casos en esta máquina, o se conectó a la red
De una unidad que omitió casos cuentan también los archivos que nombra.
Un espacio en una ruta sale como %20.
"""
import collections
import gzip
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

RAIZ = os.path.realpath('.') + '/'
REPO = [f for f in subprocess.run(['git', '-c', 'core.quotepath=off', 'ls-files'], capture_output=True, text=True, check=True).stdout.split('\n') if f]
ESTAN = set(REPO)
POR_NOMBRE = collections.defaultdict(list)
CARPETA = collections.defaultdict(set)
for f in REPO:
    POR_NOMBRE[f.rsplit('/', 1)[-1]].append(f)
    p = f.split('/')
    for i in range(len(p)):
        CARPETA['/'.join(p[:i])].add(f)

SH = r'(ba|da|z)?sh'
PY = r'python3?[.\d]*'
# Un compilado (.cs) se abre al construir, no al correr: solo lo defiende la cobertura.
INTERPRETE = {'sh': SH, 'js': 'node', 'mjs': 'node', 'cjs': 'node', 'ts': 'node', 'py': PY, 'pl': 'perl', 'ps1': 'pwsh',
              'swift': 'swift', 'cs': 'compilado', 'razor': 'compilado', 'cshtml': 'compilado', 'qml': 'qml'}
COPIA = re.compile(r'(cp|tar|git.*|install|ln|mv|rm|sha\d+sum|shasum|cksum|cmp|stat|find|touch|chmod|ls|gzip|du|rsync)$')
_interprete = {}


def interprete(f):
    """El programa que ejecuta este archivo; None si no es un programa."""
    if f not in _interprete:
        nombre = f.rsplit('/', 1)[-1]
        r = INTERPRETE.get(nombre.rsplit('.', 1)[1]) if '.' in nombre else None
        if '.' not in nombre and os.path.isfile(f):
            with open(f, errors='replace') as h:
                l = h.readline()
            if l.startswith('#!'):
                r = SH if re.search(r'\b(ba|da|z)?sh\b', l) else 'node' if 'node' in l else PY if 'python' in l else None
        _interprete[f] = r
    return _interprete[f]


def original(ruta):
    """De qué archivo del repo es copia una ruta de afuera; None si no se sabe."""
    c = POR_NOMBRE.get(ruta.rsplit('/', 1)[-1], [])
    if len(c) < 2:
        return c[0] if c else None
    igual = lambda f: next((i for i, (x, y) in enumerate(zip(f.split('/')[::-1], ruta.split('/')[::-1])) if x != y), 99)
    m = max(map(igual, c))
    c = [f for f in c if igual(f) == m]
    return c[0] if len(c) == 1 and m > 1 else None


def de_la_traza(ruta):
    defiende, abre, cargados, listadas, exe, revisa, red = set(), set(), set(), set(), {}, set(), False
    with gzip.open(ruta, 'rt', errors='replace') as h:
        for l in h:
            pid = l.split(None, 1)[0]
            m = re.match(r'\d+\s+execve\("([^"]*)", \[(.*)', l)
            if m:
                exe[pid] = m[1].rsplit('/', 1)[-1]
                # bash -n y node --check leen el programa sin correrlo
                (revisa.add if re.match(r'"[^"]*", "(-n|--check)"', m[2]) else revisa.discard)(pid)
                continue
            m = re.match(r'\d+\s+(?:(?:clone3?|v?fork)\(|<\.\.\. (?:clone3?|v?fork) resumed>).*= (\d+)(?:<[^>]*>)?\s*$', l)
            if m:
                exe.setdefault(m[1], exe.get(pid, 'bash'))
                (revisa.add if pid in revisa else revisa.discard)(m[1])
                continue
            if re.match(r'\d+\s+connect\(', l):
                red = red or bool(re.search(r'sin6?_(?:port|addr)', l)) and not re.search(r'inet_addr\("127\.|"::1"|"::ffff:127\.', l)
                continue
            m = re.match(r'\d+\s+(?:open(?:at)?\(|<\.\.\. open(?:at)? resumed>).*= \d+<([^>]*)>', l)
            if not m or 'O_WRONLY' in l:
                continue
            p = m[1]
            if p.endswith('.dll'):
                cargados.add(p.rsplit('/', 1)[-1][:-4])
            if p == RAIZ + '.git/index':
                listadas |= set(CARPETA)      # preguntó a git qué archivos hay
            if (p + '/').startswith(RAIZ) and p[len(RAIZ):] in CARPETA and 'O_DIRECTORY' in l:
                listadas.add(p[len(RAIZ):])
            dentro = p.startswith(RAIZ) and p[len(RAIZ):] in ESTAN
            f = p[len(RAIZ):] if dentro else None if '/.git/' in p else original(p)
            if not f:
                continue
            quien, q = exe.get(pid, 'bash'), interprete(f)
            if dentro:
                abre.add(f)
            if (re.fullmatch(q, quien) and pid not in revisa) if q else not COPIA.match(quien):
                defiende.add(f)
    return defiende, abre, cargados, listadas, red


def de_la_cobertura(ruta, cargados):
    """Lo que corrió, y los archivos de los ensamblados que se cargaron sin que la cobertura traiga nada de ellos. Cada uno guarda sus
    datos al terminar el proceso y los puede perder: no se sabe qué corrió ahí, así que cuentan como leídos."""
    corrio, sin_dato = set(), set()
    x = ET.parse(ruta).getroot()
    raices = [(s.text or '').rstrip('/') + '/' for s in x.iter('source')] + ['']

    def del_repo(n):
        for b in raices:
            p = os.path.normpath(b + n.replace('\\', '/'))
            p = p[len(RAIZ):] if p.startswith(RAIZ) else p[3:] if p.startswith('/_/') else p
            if p in ESTAN:
                return p
        return None
    for e in x.iter('package'):
        todos = {}
        for c in e.iter('class'):
            f = del_repo(c.get('filename', ''))
            if f:
                todos[f] = todos.get(f, False) or any(int(l.get('hits', 0)) > 0 for l in c.iter('line'))
        corrio |= {f for f, si in todos.items() if si}
        if not any(todos.values()) and e.get('name') in cargados:
            sin_dato |= set(todos)
    return corrio, sin_dato


def junta(archivos, marca):
    """Una carpeta usada completa sale como la carpeta: si le llega un archivo nuevo, también cuenta."""
    o = []

    def baja(d):
        h = CARPETA[d]
        if h <= archivos and len(h) > 2:
            o.append(marca + (d + '/' if d else './'))
            return
        n = len(d.split('/')) if d else 0
        for x in sorted({'/'.join(f.split('/')[:n + 1]) for f in h & archivos}):
            baja(x) if x in CARPETA else o.append(marca + x)
    baja('')
    return [x.replace(' ', '%20') for x in o]


def junta_listadas(listadas, defiende, lee):
    """Sobran las que están dentro de una carpeta que ya usa completa."""
    completas = {d for d in CARPETA if len(CARPETA[d]) > 2 and (CARPETA[d] <= defiende or CARPETA[d] <= lee)}
    dentro = lambda d, de: any(d == x or not x or d.startswith(x + '/') for x in de)
    abajo = {d: [x for x in CARPETA if x != d and (not d or x.startswith(d + '/'))] for d in listadas}
    todas = {d for d in listadas if abajo[d] and all(x in listadas for x in abajo[d])}
    o = []
    for d in sorted(listadas):
        arriba = {d[:i] for i, c in enumerate(d) if c == '/'} | ({''} if d else set())
        if dentro(d, completas) or arriba & todas:
            continue
        o.append('@' + (d or '.') + ('/' if d in todas else ''))
    return [x.replace(' ', '%20') for x in o]


for renglon in sys.stdin:
    unidad, traza, cobertura, omitio = renglon.rstrip('\n').split('\t')
    defiende, abre, cargados, listadas, red = de_la_traza(traza) if traza != '-' else (set(), set(), set(), set(), False)
    if cobertura != '-':
        corrio, sin_dato = de_la_cobertura(cobertura, cargados)
        defiende |= corrio
        abre |= sin_dato
    if omitio != '-':
        with open(omitio, errors='replace') as h:
            t = h.read()
        defiende |= {c[0] for n, c in POR_NOMBRE.items() if len(c) == 1 and re.search(r'(?<![\w.-])' + re.escape(n) + r'(?![\w-])', t)}
    leidos = {f for f in defiende if f.endswith('.md')}   # la documentación no pide prueba, pero si cambia se vuelve a correr
    defiende -= leidos
    abre |= leidos
    print(unidad + '\t' + ' '.join(junta(defiende, '') + junta(abre - defiende, '~') + junta_listadas(listadas, defiende, abre - defiende) + ['?'] * (red or omitio != '-')))
