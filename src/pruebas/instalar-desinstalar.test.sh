#!/usr/bin/env bash
# Alguien del equipo instala cortex con el one-liner del README, ve su cuota, vuelve a correrlo y un día lo
# desinstala. Corre bootstrap.sh → install.sh → uninstall.sh REALES sobre un HOME falso, con el árbol de este
# clon como si fuera lo publicado. Lo que tocaría la máquina (launchctl/systemctl, el panel, la red, los
# gestores de paquetes) va sustituido; launchctl y systemctl sí corren el fetch, como los de verdad.
set -uo pipefail
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
es() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  ✗ $1: [$2] (esperaba [$3])"; fi; }
SO="$(uname)"; H="$T/casa"; S="$T/stubs"; C="$T/cargados"; mkdir -p "$H/.claude/hooks" "$S" "$C" "$T/fuente"

# ── lo publicado: este árbol, en main
(cd "$RAIZ" && git ls-files -co --exclude-standard | while IFS= read -r f; do [ -e "$f" ] && printf '%s\n' "$f"; done | tar -cf - -T -) | tar -xf - -C "$T/fuente"
git -c init.defaultBranch=main init -q "$T/fuente"; git -C "$T/fuente" config gc.auto 0; git -C "$T/fuente" config maintenance.auto false   # que git no reacomode sus objetos mientras se clona
git -C "$T/fuente" add -A; git -C "$T/fuente" -c user.name=t -c user.email=t@t commit -qm publicado
SHA="$(git -C "$T/fuente" rev-parse HEAD)"

# ── la persona: ya usa Claude Code y tiene lo suyo en ~/.claude
printf '[url "%s"]\n\tinsteadOf = https://github.com/unjordi/cortex\n[user]\n\tname = Ana\n\temail = ana@x.mx\n' "$T/fuente" > "$H/.gitconfig"
printf '{"oauthAccount":{"accountUuid":"ana","emailAddress":"ana@x.mx"}}' > "$H/.claude.json"
printf '{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash ~/.claude/hooks/mio.sh"}]}]}}' > "$H/.claude/settings.json"
echo 'exit 0' > "$H/.claude/hooks/mio.sh"; echo '# Mis notas' > "$H/.claude/CLAUDE.md"

stub() { { echo '#!/bin/bash'; cat; } > "$S/$1"; chmod +x "$S/$1"; }
for c in osascript pkill pgrep open brew npm npx ccusage rsvg-convert swift codesign kquitapp6 kstart plasmashell sudo; do echo 'exit 0' | stub "$c"; done
echo 'exit 1' | stub swift
echo '[ "$1 $2" = "auth status" ] || exit 1' | stub claude
# lo que contesta `ccusage daily --json --breakdown --since 20260102 --until 20260102`, con números chicos
stub ccusage <<'EOF'
[ "$1" = daily ] || exit 0
echo '{"daily":[{"agent":"all","cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":7,"metadata":{"agents":["claude"]},"modelBreakdowns":[{"cacheCreationTokens":0,"cacheReadTokens":0,"cost":0.01,"inputTokens":7,"modelName":"claude-opus-5-6","outputTokens":0}],"modelsUsed":["claude-opus-5-6"],"outputTokens":0,"period":"2026-01-02","totalCost":0.01,"totalTokens":7}],"totals":{"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":7,"outputTokens":0,"totalCost":0.01,"totalTokens":7}}'
EOF
if [ "$SO" = Darwin ]; then
  INST=macos/install.sh; UNINST=macos/uninstall.sh; PURGA=--purge; ST="$H/Library/Caches/cortex/state.json"
  WIDGET="$H/Applications/Cortex Widget.app/Contents/MacOS/Cortex"
  mkdir -p "$T/app/Cortex Widget.app/Contents/MacOS"; echo x > "$T/app/Cortex Widget.app/Contents/MacOS/Cortex"
  ditto -c -k --keepParent "$T/app/Cortex Widget.app" "$T/app.zip"
  stub curl <<EOF
for a in "\$@"; do case "\$a" in
  *CortexWidget.app.zip) z=1 ;; *releases/tags/macos-latest) echo '{"body":"build-sha: $SHA"}'; exit 0 ;; -o) o=1 ;; *) [ "\${o:-}" = 1 ] && { d="\$a"; o=; } ;;
esac; done
[ "\${z:-}" = 1 ] && cp "$T/app.zip" "\$d" || exit 1
EOF
  # carga una vez cada agente, falla si ya estaba o si su plist no sirve, y corre el fetch (RunAtLoad)
  stub launchctl <<EOF
case "\$1" in
  bootstrap) l="\$(plutil -extract Label raw "\$3")" && [ ! -e "$C/\$l" ] || exit 5; touch "$C/\$l"
     p="\$(plutil -extract ProgramArguments.0 raw "\$3")"; case "\$p" in "$H"/*) "\$p" >/dev/null 2>&1 ;; esac ;;
  bootout) rm "$C/\${2##*/}" 2>/dev/null ;;
  kickstart) [ -e "$C/\${3##*/}" ] ;;
esac
EOF
  CARGADO="io.github.unjordi.cortex io.github.unjordi.cortex.widget"
else
  INST=install.sh; UNINST=uninstall.sh; PURGA=; ST="$H/.cache/cortex/state.json"
  WIDGET="$H/.local/share/plasma/plasmoids/io.github.unjordi.cortex/contents/ui/main.qml"
  echo 'exit 1' | stub curl
  stub systemctl <<EOF
shift; u="$H/.config/systemd/user"; now=; [ "\${2:-}" = --now ] && now=1
case "\$1" in
  enable) for x in "\$@"; do case "\$x" in *.timer) [ -f "\$u/\$x" ] && touch "$C/\$x" ;; esac; done ;;
  disable|stop) for x in "\$@"; do rm -f "$C/\$x"; done ;;
  start) e="\$(sed -n 's/^EnvironmentFile=-*//p' "\$u/\$2")"; e="\${e/\%h/$H}"; [ ! -f "\$e" ] || { set -a; . "\$e"; set +a; }
         p="\$(sed -n 's/^ExecStart=//p' "\$u/\$2")"; "\${p/\%h/$H}" >/dev/null 2>&1 ;;
  is-active) exit 3 ;;
esac
EOF
  stub kpackagetool6 <<EOF
d="$H/.local/share/plasma/plasmoids"; i=io.github.unjordi.cortex
case "\$3" in -l) ls "\$d" 2>/dev/null ;; -i|-u) mkdir -p "\$d/\$i"; cp -R "\$4/." "\$d/\$i/" ;; -r) rm -rf "\$d/\$4" ;; esac
EOF
  CARGADO="cortex.timer"
fi
en_su_compu() {
  env -i HOME="$H" USER=ana TERM=dumb LANG="${LANG:-C.UTF-8}" PATH="$S:$PATH" XDG_CURRENT_DESKTOP=KDE CORTEX_FETCH_HTTP=200 \
    CORTEX_FETCH_CREDS_JSON='{"claudeAiOauth":{"accessToken":"t"}}' \
    CORTEX_FETCH_USAGE_FIXTURE='{"five_hour":{"utilization":42,"resets_at":"2099-01-01T00:00:00Z"},"seven_day":{"utilization":10,"resets_at":"2099-01-01T00:00:00Z"},"limits":[]}' "$@"
}
for c in $( [ "$SO" = Darwin ] && echo launchctl osascript pkill open || echo systemctl kpackagetool6 plasmashell ) curl; do
  [ "$(en_su_compu bash -c "command -v $c")" = "$S/$c" ] || { echo "no se pudo aislar $c"; exit 2; }
done
instalar() { en_su_compu bash -s < "$RAIZ/bootstrap.sh" > "$T/log" 2>&1; }
# sin la carpeta de la nube: es de la persona y su contenido cambia en cada lectura
foto() { (cd "$H" && find . \( -path ./.cortex -o -path "./Google Drive" \) -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do echo "$f $(cksum < "$f")"; done); }

# Ya lo usaba en dos compus, con el nombre anterior del widget: su configuración, y en la nube lo de su otra compu
V="$H/.config/claude-brain"; mkdir -p "$V" "$H/.config/claude-quota" "$H/.config/cortex"; D="$H/Google Drive/claude-brain-sync"; mkdir -p "$D"
printf 'SYNC_DIR=auto\nSYNC_COMBINE_ALL=1\nWARN_PCT=71\n' > "$V/limits.env"; echo esta-compu > "$V/machine-id"; echo mas-vieja > "$H/.config/claude-quota/machine-id"
echo fijada-de-antes > "$V/account"; echo ana > "$H/.config/cortex/account"
printf '{"machine_id":"otra","machine":"La otra","account":"ana","stats":{"days":[{"date":"2026-01-01","tokens":5,"models":[{"model":"claude-opus-5-6","in_tok":5,"out_tok":0,"tokens":5}]}],"summary":{"total_tokens":5}}}' > "$D/otra.json"
mkdir -p "$H/.claude/projects/p"; printf '{"type":"assistant","timestamp":"2026-01-02T09:00:00Z","cwd":"/x/p","message":{"id":"m1","model":"claude-opus","usage":{"input_tokens":7,"output_tokens":0}}}\n' > "$H/.claude/projects/p/s.jsonl"

foto > "$T/antes"
rc=0; instalar || rc=$?
es "el one-liner termina bien" "$rc" 0; [ $rc = 0 ] || tail -5 "$T/log"
es "queda el clon de donde se actualiza" "$(git -C "$H/.cortex" rev-parse HEAD 2>/dev/null)" "$SHA"
es "el widget quedó instalado" "$([ -s "$WIDGET" ] && echo si)" si
es "y arranca solo en cada inicio de sesión" "$(ls "$C" | tr '\n' ' ')" "$CARGADO "
es "ya se ve su cuota, a su nombre" "$(jq -r '"\(.account_email) \(.five_hour.percent)%"' "$ST" 2>/dev/null)" "ana@x.mx 42%"
juntas() { jq -r '"\(.machines | length) \(.summary.total_tokens)"' "$(dirname "$ST")/stats-global.json" 2>/dev/null; }
es "sigue viendo el trabajo de sus dos compus" "$(juntas) $(ls "$D" | tr '\n' ' ')" "2 12 esta-compu.json otra.json "
es "con los avisos como los tenía, y la cuenta que ya había fijado en el nuevo" "$(sed -n 's/^WARN_PCT=//p' "$H/.config/cortex/limits.env") $(cat "$H/.config/cortex/account")" "71 ana"
es "y sin las carpetas de los nombres anteriores" "$(ls "$H/.config" | grep claude)" ""
es "una terminal nueva encuentra los comandos" "$(env -i HOME="$H" PATH=/usr/bin:/bin bash -c '. ~/.bashrc; command -v claude-session')" "$H/.local/bin/claude-session"
# abre Claude en un repo: Claude Code corre los hooks tal como quedaron escritos en settings.json
git -c init.defaultBranch=main init -q "$T/repo"
hook="$(jq -r '.hooks.SessionStart[].hooks[].command | select(contains("sesion-inicio"))' "$H/.claude/settings.json")"
es "al abrir Claude en un repo, el cerebro le habla" "$(cd "$T/repo" && echo '{"source":"startup"}' | en_su_compu CLAUDE_PROJECT_DIR="$T/repo" bash -c "$hook" | jq -r '.hookSpecificOutput.additionalContext | contains("NORMA DE GIT")')" true
mio() { jq -r '"\(.model) \([.hooks.Stop[]?.hooks[]? | select(.command|contains("mio.sh"))]|length)"' "$H/.claude/settings.json"; grep -c 'Mis notas' "$H/.claude/CLAUDE.md"; }
es "lo suyo sigue ahí" "$(mio | tr '\n' ' ')" "opus 1 1 "

foto | grep -v 'Caches/cortex\|\.cache/cortex\|brain-version' > "$T/una"; rc=0; instalar || rc=$?
es "correrlo otra vez termina bien" "$rc" 0; [ $rc = 0 ] || tail -5 "$T/log"
es "y no cambia ni duplica nada" "$(foto | grep -v 'Caches/cortex\|\.cache/cortex\|brain-version' | diff "$T/una" - | grep '^[<>]')" ""

rc=0; en_su_compu bash "$H/.cortex/$UNINST" $PURGA > "$T/log" 2>&1 || rc=$?
es "desinstalar termina bien" "$rc" 0; [ $rc = 0 ] || tail -5 "$T/log"
es "ya nada arranca solo" "$(ls "$C")" ""
es "lo suyo sigue ahí después de desinstalar" "$(mio | tr '\n' ' ')" "opus 1 1 "
# Se quedan a propósito: ~/.local/bin en el PATH (ahí vive claude) y las notas que son de la persona.
es "y en la nube sigue el trabajo de sus dos compus" "$(ls "$D" | tr '\n' ' ')" "esta-compu.json otra.json "
es "y no queda nada de cortex" "$(foto | cut -d' ' -f1 | diff <(cut -d' ' -f1 "$T/antes") - | grep '^>' | grep -vE '/(\.zshrc|\.bashrc|\.bash_profile|entorno-maquina\.md|como-trabajar-con-[a-z]+\.md|dashboard_cerebro\.md)$' | tr '\n' ' ')" ""
echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ]
