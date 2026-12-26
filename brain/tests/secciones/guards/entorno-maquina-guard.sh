# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (b2b) entorno-maquina-guard: AVISA (no bloquea) si entra algo machine-specific al .claude/memory/ del repo =="
EMREPO="$(mktemp -d "${TMPDIR:-/tmp}/brain-em.XXXXXX")"
git -C "$EMREPO" init -q >/dev/null 2>&1
git -C "$EMREPO" config user.email t@t >/dev/null 2>&1
git -C "$EMREPO" config user.name  tester >/dev/null 2>&1
mkdir -p "$EMREPO/.claude/memory"
# HOME sin copia global del guard → la dedupe no cede (corre la copia bajo prueba).
emg() { printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$1\"}}" \
        | HOME="$EMREPO" CLAUDE_PROJECT_DIR="$EMREPO" bash "$HOOKS/entorno-maquina-guard.sh"; }
emreset() { git -C "$EMREPO" reset -q >/dev/null 2>&1; rm -f "$EMREPO"/.claude/memory/*.md 2>/dev/null; }
# (1) FILENAME-trampa entorno-maquina.md staged → AVISA (additionalContext, NO deny)
printf 'contenido portable\n' > "$EMREPO/.claude/memory/entorno-maquina.md"
git -C "$EMREPO" add .claude/memory/entorno-maquina.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | jq -e '.hookSpecificOutput.additionalContext' >/dev/null 2>&1 \
  && ! printf '%s' "$o" | grep -q '"deny"' \
  && ok "entorno-maquina-guard: filename-trampa entorno-maquina.md → AVISA (no bloquea)" \
  || bad "entorno-maquina-guard: no avisó (o bloqueó) el filename-trampa; got: $o"
# (2) CONTENIDO machine-specific (alias + ruta de \$HOME + Rosetta sin condicional) → AVISA
emreset
printf 'alias ls=eza\nruta /Users/fulano/code/x\nSQL corre via Rosetta.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' \
  && ok "entorno-maquina-guard: contenido machine-specific → AVISA con detalle" \
  || bad "entorno-maquina-guard: no detectó contenido machine-specific; got: $o"
# (3) contenido PORTABLE/CONDICIONAL → silencio (sin falso positivo)
emreset
printf 'Si estas en Apple Silicon usa platform: linux/amd64 (SQL via Rosetta, condicional).\nEn Windows usa Git Bash.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
[ -z "$o" ] && ok "entorno-maquina-guard: contenido portable/condicional → silencio (sin falso positivo)" || bad "entorno-maquina-guard: falso positivo en contenido condicional; got: $o"
# (4) con contenido que SÍ avisaría ya staged, para que el silencio se deba al comando
emreset
printf 'alias ls=eza\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
# mención entrecomillada de 'git commit' en un grep → silencio
o="$(emg 'grep -r \"git commit\" .')"
[ -z "$o" ] && ok "entorno-maquina-guard: 'git commit' entrecomillado (grep) → silencio" || bad "entorno-maquina-guard: mordió una mención entrecomillada; got: $o"
# (6) archivo machine-specific FUERA de .claude/memory/ → silencio (fuera de alcance)
emreset
printf 'alias ls=eza\n' > "$EMREPO/notas.md"
git -C "$EMREPO" add notas.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
[ -z "$o" ] && ok "entorno-maquina-guard: archivo fuera de .claude/memory/ → silencio (fuera de alcance)" || bad "entorno-maquina-guard: reaccionó fuera de .claude/memory/; got: $o"
# Un commit que corre dentro de `bash -c` también cuenta.
emreset
printf 'alias ls=eza\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg "bash -c 'git commit -m x'")"
printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' \
  && ok "M1: entorno-maquina-guard — 'bash -c \"git commit …\"' ya no evade (unificado con la lib)" \
  || bad "M1: entorno-maquina-guard — 'bash -c' evadió el aviso; got: $o"
# (7) una línea de Rosetta con condicional no tapa a otra sin condicional
emreset
printf 'Si estas en Apple Silicon: Rosetta aplica (condicional).\nSQL corre via Rosetta por defecto.\n' > "$EMREPO/.claude/memory/correr-en-local.md"
git -C "$EMREPO" add .claude/memory/correr-en-local.md >/dev/null 2>&1
o="$(emg 'git commit -m x')"
printf '%s' "$o" | grep -q 'Rosetta sin condicional' \
  && ok "entorno-maquina-guard: una línea Rosetta condicional NO silencia a otra incondicional (per-línea)" \
  || bad "entorno-maquina-guard: la condicional silenció a la línea Rosetta incondicional; got: $o"
# (8) 'git -C <otro-repo> commit': se revisa el repo del commit, no el de la sesión
emreset
EMREPO2="$(mktemp -d "${TMPDIR:-/tmp}/brain-em2.XXXXXX")"
git -C "$EMREPO2" init -q >/dev/null 2>&1; git -C "$EMREPO2" config user.email t@t >/dev/null 2>&1; git -C "$EMREPO2" config user.name t >/dev/null 2>&1
mkdir -p "$EMREPO2/.claude/memory"; printf 'x\n' > "$EMREPO2/.claude/memory/entorno-maquina.md"
git -C "$EMREPO2" add .claude/memory/entorno-maquina.md >/dev/null 2>&1
o="$(emg "git -C $EMREPO2 commit -m x")"   # CLAUDE_PROJECT_DIR=EMREPO (limpio); el commit va a EMREPO2 vía -C
printf '%s' "$o" | grep -q 'FILENAME-trampa' \
  && ok "entorno-maquina-guard: 'git -C <repo> commit' honra el -C (analiza el repo del commit, no el cwd)" \
  || bad "entorno-maquina-guard: ignoró el -C (analizó el cwd en vez del repo del commit); got: $o"
rm -rf "$EMREPO2"
# (9) 'git commit -a' mete lo modificado sin stagear; 'git commit -- <ruta>' deja fuera lo demás aunque esté staged
emreset
printf 'portable\n' > "$EMREPO/.claude/memory/correr-en-local.md"; printf 'x\n' > "$EMREPO/otro.txt"
git -C "$EMREPO" add -A >/dev/null 2>&1; git -C "$EMREPO" commit -q -m base >/dev/null 2>&1
printf 'alias ls=eza\n' >> "$EMREPO/.claude/memory/correr-en-local.md"
o="$(emg 'git commit -am x')"; o2="$(emg 'git commit -m x')"
{ printf '%s' "$o" | grep -q 'CONTENIDO machine-specific' && [ -z "$o2" ]; } \
  && ok "entorno-maquina-guard: 'commit -a' revisa lo modificado sin stagear; sin -a no entra y calla" \
  || bad "entorno-maquina-guard: 'commit -a' no vio lo modificado, o avisó de algo que no entra; got: $o / $o2"
git -C "$EMREPO" add -A >/dev/null 2>&1; printf 'y\n' >> "$EMREPO/otro.txt"
o="$(emg 'git commit -m x -- otro.txt')"; o2="$(emg 'git commit -m x -- .claude/memory')"
{ [ -z "$o" ] && printf '%s' "$o2" | grep -q 'CONTENIDO machine-specific'; } \
  && ok "entorno-maquina-guard: 'commit -- <ruta>' solo revisa esa ruta" \
  || bad "entorno-maquina-guard: 'commit -- <ruta>' revisó de más o de menos; got: $o / $o2"
rm -rf "$EMREPO"
