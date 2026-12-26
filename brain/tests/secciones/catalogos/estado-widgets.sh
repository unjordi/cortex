# ─────────────────────────────────────────────────────────────────────────────
echo "== (e3b) drift-check STATUS: el clasificador de estado de cada widget resuelve las SKILLS por la FUENTE VIVA (fallthrough a st.skills, SIN lista enumerada) — un retirado no puede colarse ni un vivo salir mal =="
# Un check que exigiera que cada skill estuviera DENTRO de un switch enumerado de StatusOf (o su punto de
# estado saldría rojo en silencio) es frágil. El diseño de RAÍZ elimina ese switch: cualquier nombre que no
# sea hook conocido ni norma se resuelve por su PRESENCIA en los skills instalados (st.skills = los VIVOS
# del MANIFEST tras la poda de install-brain). Con eso NINGUNA skill puede quedar mal clasificada por
# construcción, y un skill RETIRADO no está en st.skills → jamás "installed". El invariante
# (anti-regresión) es doble, sobre la REGIÓN del clasificador (anclas robustas del propio código):
#   (1) el clasificador termina en el FALLTHROUGH a la fuente viva (st.skills / Skills.Contains), y
#   (2) NO enumera nombres de skill (si alguien re-teclea una lista, re-nace el drift que este fix mató).
#   · Swift: `private func status(_ name: String` … primer `^    }`  (PopoverView.swift)
#   · C#   : `public BrainStatus StatusOf(` … primer `^    }`  (BrainInspector.cs)
#   · QML  : `function brainStatus(name)` … primer `^    }`  (main.qml)
ROOT="$SCRIPT_DIR/.."
sk_names=$(for d in "$SCRIPT_DIR"/skills/*/; do [ -f "${d}SKILL.md" ] && basename "$d"; done | sort -u)
status_root() {  # label  region  fallthrough_regex
  printf '%s' "$2" | grep -qE "$3" \
    && ok "drift-status[$1]: el clasificador resuelve las skills por la FUENTE VIVA (fallthrough a los skills instalados)" \
    || bad "drift-status[$1]: NO encuentro el fallthrough a la fuente viva (¿se rompió la derivación de skills?)"
  senum=0
  for n in $sk_names; do
    printf '%s' "$2" | grep -qF "\"$n\"" && { bad "drift-status[$1]: la skill '$n' está ENUMERADA en el clasificador (re-nace la lista drift-prone que el fix eliminó)"; senum=1; }
  done
  [ "$senum" = 0 ] && ok "drift-status[$1]: el clasificador NO enumera nombres de skill (deriva de la fuente viva, sin lista tecleada)"
}
SW="$ROOT/macos/Sources/Cortex/PopoverView.swift"
if [ -f "$SW" ]; then
  status_root mac "$(awk '/private func status\(_ name: String/,/^    }/' "$SW")" 'st\.skills\.contains\(name\)'
else bad "drift-status[mac]: no encuentro PopoverView.swift"; fi
CS="$ROOT/windows/src/Cortex/BrainInspector.cs"
if [ -f "$CS" ]; then
  status_root win "$(awk '/public BrainStatus StatusOf/,/^    }/' "$CS")" 'Skills\.Contains\(name\)'
else bad "drift-status[win]: no encuentro BrainInspector.cs"; fi
QML="$ROOT/src/plasmoid/contents/ui/main.qml"
if [ -f "$QML" ]; then
  # QML es JavaScript: se corre la función real con cada skill instalada y sin instalar.
  if command -v node >/dev/null 2>&1; then
    _qst="$( { echo 'const root={brainState:null,brainGlobalHooks:["un-hook"],brainRepoHooks:[],brainAgentNames:[],brainNormNames:["Una norma"]};'
      grep 'function inArr(' "$QML"; awk '/function brainStatus\(name\)/,/^    }/' "$QML"
      cat <<'JS'
const ns=process.argv.slice(2), st=(o)=>Object.assign({present:[],wired:[],skills:[],hasNorms:false},o), mal=[];
const q=(o,n,w)=>{root.brainState=st(o); const g=brainStatus(n); if(g!==w) mal.push(n+":"+g+"≠"+w)};
for(const n of ns){ q({skills:ns},n,"installed"); q({skills:ns.filter(x=>x!==n)},n,"absent"); }
q({present:["un-hook"],wired:["un-hook"]},"un-hook","installed"); q({present:["un-hook"]},"un-hook","presentNotWired"); q({},"un-hook","absent");
q({hasNorms:true},"Una norma","installed"); q({},"Una norma","absent");
console.log(ns.length>5 && !mal.length ? "BIEN" : "MAL "+ns.length+" "+mal.slice(0,4).join(" "));
JS
      } > "${TMPDIR:-/tmp}/qst.$$.js"; node "${TMPDIR:-/tmp}/qst.$$.js" $sk_names 2>&1 | tail -1; rm -f "${TMPDIR:-/tmp}/qst.$$.js")"
    [ "$_qst" = BIEN ] && ok "drift-status[qml]: cada skill, hook y norma sale con su estado real (instalado, sin cablear o ausente)" \
      || bad "drift-status[qml]: el widget clasifica mal: $_qst"
  else echo "  SKIP drift-status[qml]: sin node"; fi
else bad "drift-status[qml]: no encuentro main.qml"; fi
