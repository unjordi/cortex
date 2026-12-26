#!/usr/bin/env bash
# verificar-arbol-sync.sh — PARITY-CHECK del árbol del cerebro (mecanismo durable anti-drift).
#
# El árbol (familias 🔒/🔔/📜/💡) vive DUPLICADO en varios catálogos y hoy NO se genera desde una
# fuente única (esa decisión está PARQUEADA — generar los brainTiers de los widgets necesita QA visual).
# Mientras tanto, su paridad se VERIFICA aquí: si un catálogo se queda atrás (como pasó — README con 10
# skills mientras brain/skills/ tenía 17), este check FALLA (exit 1) en CI y lo caza.
#
# FASE 1 (este check, exacto y verificable sin build): DOS familias del árbol entre
#   README árbol  ↔  MEMORY.md árbol  ↔  fuente real:
#     · 💡 Skills                      vs  dirnames de brain/skills/
#     · 🔒 Forzosos + 🔔 Automático     vs  brain/hooks/MANIFEST (kind=hook, tier≠retirado)
#   La mitad de HOOKS se agregó tras la auditoría de suficiencia operativa (CRÍTICO-1, 2026-09-18):
#   este mismo checker daba ✅ mientras `.claude/memory/MEMORY.md` listaba DOS guards YA retirados
#   (merge-squash-guard/confirmar-merge-develop) como vivos y ni mencionaba el reemplazo real
#   (merge-develop-guard) — porque hasta entonces esta Fase 1 SOLO miraba Skills. Antídoto: un checker
#   que no puede dar rojo ante un drift real no sirve (ver brain/test-brain.sh, batería "f2").
# GNOME (check 5): la extensión de GNOME NO tiene catálogo propio — lee el brainTiers del main.qml con
#   src/gnome-extension/lib/catalogo-cerebro.js; se verifica que ese parser siga entendiendo el QML (node).
# FASE 2 (TODO — necesita build+QA visual de los widgets): paridad de los 3 brainTiers
#   (src/plasmoid/.../main.qml · macos/.../PopoverView.swift · windows/.../PopupForm.cs).
#
# Uso:  bash docs/flowcharts/verificar-arbol-sync.sh        (exit 0 = paridad; exit 1 = drift)
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || echo "$SCRIPT_DIR/../..")"
cd "$ROOT" || { echo "no pude cd a la raíz del repo ($ROOT)"; exit 2; }

# Allow-list: skill YA documentado en los árboles pero aún NO aterrizado en brain/skills/ (recién anunciado).
# Hoy VACÍO (consolidar-cerebro ya existe). Pon el nombre aquí si vuelve a haber uno pendiente.
KNOWN_PENDING=""

# Extrae los NOMBRES de skill de la familia 💡 de un archivo con el bloque de árbol (README o MEMORY.md).
arbol_skills() {
  # LC_ALL=C + alternación (├|└): un bracket de clase con caracteres multibyte ([├└]) matchea 0 líneas en
  # gawk bajo locale C (LANG vacío, p. ej. ssh no-interactivo en Linux). La alternación byte-exacta corre igual
  # en BSD y GNU awk y en cualquier locale.
  LC_ALL=C awk '
    /💡 Skills/ { s=1; next }
    s && /^```/ { exit }
    s && /^(├|└)─/ {
      line=$0
      sub(/^(├|└)─[[:space:]]*/, "", line)               # quita el conector
      sub(/^[^[:space:]]+[[:space:]]+/, "", line)        # quita el emoji (1er campo)
      split(line, a, /[[:space:]]/); if (a[1] != "") print a[1]   # 1er token = nombre del skill
    }
  ' "$1" | sort -u
}

# Extrae los NOMBRES de hook de las familias 🔒 Forzosos + 🔔 Automático de un archivo con el árbol
# (README o MEMORY.md). Mismo patrón que arbol_skills(), pero: (a) los bullets pueden ir INDENTADOS
# (la sub-lista "📁 por-repo · viajan en el .claude de cada repo" anida con espacios antes del
# conector ├─/└─) → se despoja el espacio inicial ANTES del conector, no solo tras él; (b) el propio
# label "📁 por-repo…" NO es un hook → se descarta explícitamente; (c) para de capturar en "📜 Normas"
# (así una sola pasada cubre 🔒+🔔 sin colarse a Normas/Skills).
arbol_hooks() {
  # LC_ALL=C + alternación (├|└): ver nota en arbol_skills (el bracket multibyte matchea 0 en locale C).
  LC_ALL=C awk '
    /🔒 Hooks Forzosos/ { s=1; next }
    s && /📜 Normas/ { exit }
    s {
      line=$0
      n=sub(/^[[:space:]]*(├|└)─[[:space:]]*/, "", line)   # quita espacio-inicial + conector (indentado o no)
      if (n == 0) next                                    # no era un bullet (encabezado de familia, nota entre paréntesis…)
      if (line ~ /^📁/) next                               # el label "por-repo" no es un hook
      sub(/^[^[:space:]]+[[:space:]]+/, "", line)          # quita el emoji (1er campo)
      split(line, a, /[[:space:]]/); if (a[1] != "") print a[1]   # 1er token = nombre del hook
    }
  ' "$1" | sort -u
}

# basename vía sed (portable BSD+GNU): -printf es GNU-only → en BSD/macOS fallaba y contaba 0 skills
# (drift espurio que además cegaba el parity real). Ver auditoría 2026-08.
B="$(find brain/skills -maxdepth 1 -mindepth 1 -type d | sed 's#.*/##' | sort -u)"
R="$(arbol_skills README.md)"
C="$(arbol_skills .claude/memory/MEMORY.md)"

# hooks REALES vivos: kind=hook, tier≠retirado (una lápida del MANIFEST NO debe seguir en el árbol).
HM="brain/hooks/MANIFEST"
if [ -f "$HM" ]; then
  HB="$(awk '$1!~/^#/ && NF>=3 && $2!="retirado" && $3=="hook"{print $1}' "$HM" | sort -u)"
else
  HB=""
fi
HR="$(arbol_hooks README.md)"
HC="$(arbol_hooks .claude/memory/MEMORY.md)"

fail=0
echo "brain/skills/: $(echo "$B" | grep -c .) · README árbol: $(echo "$R" | grep -c .) · MEMORY árbol: $(echo "$C" | grep -c .)"
echo "brain/hooks/MANIFEST (vivos, kind=hook): $(echo "$HB" | grep -c .) · README árbol: $(echo "$HR" | grep -c .) · MEMORY árbol: $(echo "$HC" | grep -c .)"

# (1) README y MEMORY deben listar EXACTAMENTE el mismo set de skills.
d_rc="$(comm -3 <(echo "$R") <(echo "$C"))"
if [ -n "$d_rc" ]; then
  echo "❌ README y MEMORY.md difieren en la familia 💡 Skills:"
  echo "$d_rc" | sed 's/^\t/   solo en MEMORY: /; s/^\([^ ]\)/   solo en README: \1/'
  fail=1
fi

# (1h) gemelo de (1) para HOOKS (🔒+🔔): README y MEMORY deben listar EXACTAMENTE el mismo set.
d_rch="$(comm -3 <(echo "$HR") <(echo "$HC"))"
if [ -n "$d_rch" ]; then
  echo "❌ README y MEMORY.md difieren en la familia 🔒/🔔 Hooks:"
  echo "$d_rch" | sed 's/^\t/   solo en MEMORY: /; s/^\([^ ]\)/   solo en README: \1/'
  fail=1
fi

# (2) Todo skill REAL (brain/skills/) debe aparecer en ambos árboles.
for s in $B; do
  echo "$R" | grep -qx "$s" || { echo "❌ README árbol NO lista el skill real: $s"; fail=1; }
  echo "$C" | grep -qx "$s" || { echo "❌ MEMORY árbol NO lista el skill real: $s"; fail=1; }
done

# (2h) gemelo de (2) para HOOKS: todo hook VIVO del MANIFEST (kind=hook, tier≠retirado) debe aparecer
# en ambos árboles; un hook RETIRADO (tier=retirado) NUNCA debe seguir apareciendo (esa es la lápida).
for h in $HB; do
  echo "$HR" | grep -qx "$h" || { echo "❌ README árbol NO lista el hook vivo del MANIFEST: $h"; fail=1; }
  echo "$HC" | grep -qx "$h" || { echo "❌ MEMORY árbol NO lista el hook vivo del MANIFEST: $h"; fail=1; }
done
if [ -f "$HM" ]; then
  RETH="$(awk '$1!~/^#/ && NF>=3 && $2=="retirado"{print $1}' "$HM" | sort -u)"
  for h in $RETH; do
    echo "$HR" | grep -qx "$h" && { echo "❌ README árbol sigue listando '$h' — tier retirado en el MANIFEST (lápida), debe salir del árbol"; fail=1; }
    echo "$HC" | grep -qx "$h" && { echo "❌ MEMORY árbol sigue listando '$h' — tier retirado en el MANIFEST (lápida), debe salir del árbol"; fail=1; }
  done
fi

# (3) Skills en el árbol que NO están en brain/skills/ → solo se permite el KNOWN_PENDING.
for s in $R; do
  echo "$B" | grep -qx "$s" && continue
  [ -n "$KNOWN_PENDING" ] && [ "$s" = "$KNOWN_PENDING" ] && { echo "ℹ️  '$s' en el árbol y aún no en brain/skills/ (esperado — allow-list KNOWN_PENDING)."; continue; }
  echo "❌ README árbol lista '$s' que NO existe en brain/skills/ (¿typo o skill borrado?)"; fail=1
done

# (3h) gemelo de (3) para HOOKS: un nombre en el árbol que no sea un hook vivo del MANIFEST → typo/desconocido.
for h in $HR; do
  echo "$HB" | grep -qx "$h" && continue
  echo "❌ README árbol lista '$h' que NO existe en brain/hooks/MANIFEST como hook vivo (¿typo, hook borrado, o falta agregarlo al MANIFEST?)"; fail=1
done

# (4) El árbol del MEMORY.md es CANÓNICO: CERCADO y ATEMPORAL (gradiente de estabilidad — atemporal como main).
# Se inspecciona SOLO el contenido ESTRICTAMENTE entre los marcadores (excluye las propias líneas
# <!-- ARBOL:START/END --> — la de START menciona 'VERIFICADO' como parte del comentario, no del árbol).
INNER="$(awk '/<!-- ARBOL:START/{f=1;next} /<!-- ARBOL:END/{f=0} f' .claude/memory/MEMORY.md)"
if [ -z "$INNER" ]; then
  echo "❌ MEMORY.md: no encontré el bloque <!-- ARBOL:START --> … <!-- ARBOL:END --> (o está vacío)."
  fail=1
else
  # (4a) DEBE ir cercado con ``` (si no, el árbol colapsa a prosa en TODO render — lección games).
  fences="$(printf '%s\n' "$INNER" | grep -c '^```')"
  first="$(printf '%s\n' "$INNER" | grep -m1 -v '^[[:space:]]*$')"
  if [ "$fences" -lt 2 ] || [ "$first" != '```' ]; then
    echo "❌ MEMORY.md: el árbol entre ARBOL:START/END NO está cercado con \`\`\` (colapsa a prosa al renderizar)."
    fail=1
  fi
  # (4b) ATEMPORAL: sin fechas 20XX-XX-XX ni RESUELTO/VERIFICADO (eso vive en las ramitas, no en el canónico).
  temporal="$(printf '%s\n' "$INNER" | grep -nE '20[0-9]{2}-[0-9]{2}-[0-9]{2}|RESUELTO|VERIFICADO' || true)"
  if [ -n "$temporal" ]; then
    echo "❌ MEMORY.md: el árbol es ATEMPORAL (gradiente de estabilidad) — quita fechas/estado de estas líneas:"
    printf '%s\n' "$temporal" | sed 's/^/     /'
    fail=1
  fi
fi

# (5) GNOME: la extensión NO trae catálogo propio — LEE brainTiers del main.qml del plasmoide con
# src/gnome-extension/lib/catalogo-cerebro.js. Si el QML cambia de forma y el parser deja de entenderlo
# (o pierde hojas en silencio), la pestaña Cerebro de GNOME se rompe: aquí se pone rojo. Requiere node.
QML="src/plasmoid/contents/ui/main.qml"
CAT="src/gnome-extension/lib/catalogo-cerebro.js"
if [ ! -f "$QML" ] || [ ! -f "$CAT" ]; then
  : # este árbol no trae el plasmoide y/o la extensión GNOME (sandbox de test, checkout parcial) → el
    # check 5 NO aplica: sin QML no hay forma contra la cual verificar el parser. Se omite en silencio
    # (fail-open; no es drift, y no debe ensuciar el baseline de paridad de README↔MEMORY↔skills).
elif command -v node >/dev/null 2>&1; then
  want="$(awk '/property var brainTiers:/{f=1} f && /^    \]/{exit} f' "$QML" | grep -oE 'name: "[^"]+"' | sed 's/^name: "//; s/"$//' | sort)"
  got="$(node --input-type=module -e "
    import fs from 'fs';
    // como texto y no por ruta: antes de Node 22.7 un .js suelto con export no se carga como módulo
    const C = await import('data:text/javascript,' + encodeURIComponent(fs.readFileSync('$CAT', 'utf8')));
    const cat = C.parseQml(fs.readFileSync('$QML', 'utf8'));
    for (const t of cat.tiers) for (const it of t.items) console.log(it.name);
  " 2>&1 | sort)"
  if [ -z "$want" ] || [ "$got" != "$want" ]; then
    echo "❌ GNOME: lib/catalogo-cerebro.js no lee bien brainTiers de $QML (¿cambió la forma del QML?):"
    comm -3 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | head -10 | sed 's/^/     /'
    fail=1
  fi
else
  echo "ℹ️  sin node: no verifico el parser del catálogo de la extensión GNOME (lib/catalogo-cerebro.js)."
fi

if [ "$fail" -eq 0 ]; then
  echo "✅ parity-check árbol (fase 1): README ↔ MEMORY.md ↔ brain/skills/ ↔ brain/hooks/MANIFEST en paridad · árbol MEMORY.md cercado y atemporal."
else
  echo ""
  echo "⚠️  DRIFT del árbol. Sincroniza las familias 💡 Skills y 🔒/🔔 Hooks en README.md + MEMORY.md con brain/skills/ y brain/hooks/MANIFEST"
  echo "    (o, si el ❌ es de GNOME, ajusta src/gnome-extension/lib/catalogo-cerebro.js a la forma nueva del brainTiers del main.qml)."
fi
exit $fail
