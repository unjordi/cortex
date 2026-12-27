echo ""
echo "== seed.sh: un master se siembra en la carpeta que tiene su repo en esta compu =="
# seed.sh: la misma carpeta de Drive vive en otra ruta en cada compu → se siembra en la que curó ESTA máquina, aunque
# el archivo de otra vaya antes en orden alfabético; y la ruta de una compu ajena no existe aquí, así que se salta.
if command -v node >/dev/null 2>&1; then
SHF="$(mktemp -d "${TMPDIR:-/tmp}/brain-sh.XXXXXX")"; mkdir -p "$SHF/h/.local/bin" "$SHF/h/Mi unidad/Juegos" "$SHF/d" "$SHF/bin"
printf '#!/bin/sh\necho mimac\n' > "$SHF/bin/hostname"; chmod +x "$SHF/bin/hostname"
echo 'require("fs").appendFileSync(process.env.SHLOG, process.argv.slice(2).join("|")+"\n")' > "$SHF/h/.local/bin/session-import.js"
printf '{"masters":[{"id":"g1","name":"games-master","target":"/run/media/x/Drive/Juegos"},{"id":"g2","name":"solo-cachy-master","target":"/run/media/x/otro"}]}\n' > "$SHF/d/masters-cachy.json"
printf '{"masters":[{"id":"g1","name":"games-master","target":"%s/h/Mi unidad/Juegos"}]}\n' "$SHF" > "$SHF/d/masters-mimac.json"
for _g in g1 g2; do echo x | gzip -c > "$SHF/d/$_g.jsonl.gz"; done; : > "$SHF/log"
SHLOG="$SHF/log" PATH="$SHF/bin:$PATH" HOME="$SHF/h" CLAUDE_SESSIONS_DRIVE="$SHF/d" bash "$SCRIPT_DIR/sesiones-master/seed.sh" >/dev/null 2>&1
{ [ "$(wc -l < "$SHF/log" | tr -d ' ')" = 1 ] && grep -qF -- "--repo|$SHF/h/Mi unidad/Juegos|" "$SHF/log"; } \
  && ok "seed.sh: un master cuyo repo está en otra ruta en cada compu se siembra en la de esta" \
  || bad "seed.sh: no sembró en la ruta de esta máquina; importó: $(tr '\n' ' ' < "$SHF/log")"
rm -rf "$SHF"
else echo "  SKIP seed.sh por máquina: sin node"; fi
