# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "== (e) sin referencias circulares NUEVAS entre elementos del cerebro =="
# Allowlist de pares bidireccionales BENIGNOS conocidos (skill<->hook enforcement / lib<->consumidor /
# hooks-hermanos). Un par NUEVO fuera de aqui = posible referencia circular -> revisalo (peor que una
# contradiccion). El test COMPUTA los pares en cada corrida, no depende de contarlos a mano.
CE_ALLOW="cerrar-slice|estandar-pruebas
estandar-pruebas|forzar-revision
cerrar-slice|dod-verificar
delegacion-comun|delegacion-gate
delegacion-comun|delegacion-registrar
delegacion-gate|limite-gasto
cerrar-slice|checkpoint
cerrar-slice|rehidratar-hilo
checkpoint|rehidratar-hilo
checkpoint|reconstruir-contexto
reconstruir-contexto|rehidratar-hilo
checkpoint|to-do
aviso-contexto|rehidratar-hilo
aviso-contexto|checkpoint
aviso-drift-cerebro|barrer-ramas
aviso-drift-cerebro|drift-cerebro-comun
proteger-fuente-cerebro|verificar-cerebro
aviso-drift-cerebro|verificar-cerebro
auditar-coherencia-cerebro|auditar-proceso-algoritmo
auditar-coherencia-cerebro|auditar-suficiencia-operativa
canonizar-cerebro|desinflar-memorias
canonizar-cerebro|reubicar-master
auditar-coherencia-cerebro|canonizar-cerebro
auditar-suficiencia-operativa|canonizar-cerebro
desinflar-memorias|positivar-doc
drift-cerebro-comun|exportar-sesion-master
drift-cerebro-comun|proteger-fuente-cerebro
drift-cerebro-comun|verificar-cerebro
checkpoint|checkpoint-mecanico
checkpoint|contrato-hilo
analizar-comando-git|proteger-arbol
proteger-arbol|ramas-zombie
aviso-contexto|checkpoint-mecanico-comun
aviso-contexto|checkpoint-mecanico
aviso-contexto|estado-cerebro-comun
estado-cerebro-comun|limpiar-impl-ramas
checkpoint-mecanico|checkpoint-mecanico-comun
limpiar|limpiar-impl-ramas
limpiar|limpiar-impl-worktrees
limpiar|limpiar-impl-residuo
recordar-cosechar|sincronizar-tasklist
recordar-cosechar|to-do
sincronizar-tasklist|to-do
aviso-contexto|medir-contexto
forzar-checkpoint|medir-contexto
aviso-contexto|forzar-checkpoint
checkpoint|forzar-checkpoint
merge-develop-guard|turno-nocturno"
# auditar-coherencia-cerebro|auditar-proceso-algoritmo: FAMILIA declarada, no ciclo — proceso-algoritmo
# es la METODOLOGÍA y apunta a secciones CONCRETAS de coherencia-cerebro (que es su modo-cerebro
# empaquetado) donde vive el detalle; el contenido está en los dos lados, así que el lector no da vueltas.
# Fusión de skills: consolidar-cerebro, unificar-cerebro, cosechar-sesion,
# claude-proyecto-autocontenido y revisar-entregables-agentes se retiraron como skills separados — su
# contenido se absorbió en canonizar-cerebro (modos consolidar/reconciliar/sembrar) y cerrar-slice §5
# (cosecha) / orquestar-fanout (bucle de verificación). Nuevos pares FAMILIA, no ciclo:
# canonizar-cerebro|desinflar-memorias: canonizar (Familia) apunta a desinflar-memorias como higiene de
# CONTENIDO ortogonal a su ESTRUCTURA; desinflar-memorias (modo reconciliar, antes citaba a
# unificar-cerebro) apunta de vuelta a canonizar-cerebro por el mismo dato — mismo handshake documentado
# que ya existía entre los 3 skills fusionados, ahora con el nombre único.
# canonizar-cerebro|reubicar-master: canonizar (modo sembrar, Familia) declara DÓNDE vive el cerebro;
# reubicar-master lo MUEVE de casa y cita a canonizar-cerebro como su hermana (antes citaba a
# claude-proyecto-autocontenido, ya fusionado) — mismo handshake de subordinación que
# canonizar-cerebro|auditar-suficiencia-operativa (definición vive en un lado, el otro solo apunta).
# recordar-unificar-cerebro (SessionStart, puramente advisory) se RETIRÓ —
# su regla subió a norma en global-claude-md.md § "Modelo MINI-DEVELOP"; canonizar-cerebro (modo
# reconciliar) ya no tiene un disparador hook, queda a disciplina (ver MANIFEST tier retirado).
# auditar-coherencia-cerebro|canonizar-cerebro y auditar-suficiencia-operativa|canonizar-cerebro: MISMO
# handshake de subordinación que ya vivía entre estos 2 auditores y consolidar-cerebro (ahora modo
# consolidar de canonizar-cerebro) — la convención CLAUDE.md+MEMORY.md se define UNA vez en
# canonizar-cerebro; cada auditor solo la CITA como su destino de migración. La definición vive en un
# lado, el lector no rebota.
# Los 3 pares de arriba (OLA1): exportar-sesion-master, proteger-fuente-cerebro y verificar-cerebro
# ahora SOURCEAN drift-cerebro-comun.sh para reusar su resolve_brain_dir() — es lib<->consumidor
# (igual que delegacion-comun|delegacion-gate arriba), no una dependencia circular real.
# checkpoint|checkpoint-mecanico: el SKILL.md documenta que debe LEER/FUSIONAR
# el andamio que escribe el hook checkpoint-mecanico.sh, y el hook menciona la skill "checkpoint" en su
# propio encabezado (contexto de por qué existe) — es la misma relación consumidor<->productor documentada
# de un par de arriba, no un ciclo.
# checkpoint|forzar-checkpoint: skill<->hook ENFORCEMENT (igual que el patrón de arriba). El hook
# forzar-checkpoint EXIGE la skill checkpoint (trigger 2: no entregar /compact sin checkpoint reciente), y el
# SKILL.md de checkpoint documenta que ese orden está forzado por el hook — definición en un lado, apunte en el
# otro, no un ciclo.
# merge-squash-guard + confirmar-merge-develop se fusionaron en
# merge-develop-guard — sus pares con analizar-comando-git (lib<->consumidor), git-branch-guard (hooks
# hermanos, ambos sobre acg), juez-comun (lib<->consumidor) y cerrar-slice (skill<->guard, como los demás
# pares de cerrar-slice de arriba) son la MISMA relación benigna de siempre, solo con el nombre nuevo.
# checkpoint|contrato-hilo: la lib es el CONTRATO del footer del hilo — la skill la
# corre al volcar (fail-loud) y la lib documenta a su consumidor. Es lib<->consumidor, como los 3
# pares de drift-cerebro-comun de arriba; el contenido no rebota entre los dos.
# analizar-comando-git|proteger-arbol: proteger-arbol sourcea la lib (si viviera fuera del candado común,
# quedaría ciego a -C/git.exe/cross-repo) — es lib<->consumidor, como
# delegacion-comun|delegacion-gate. La lib solo MENCIONA a proteger-arbol en un comentario (por qué el
# heredoc-aware reemplaza su viejo filtro propio); no hay un source de vuelta ni contenido que rebote.
# proteger-arbol|ramas-zombie: proteger-arbol USA bz_es_zombie (su carril B1 decide el riesgo de un `branch
# -D` por rama) — consumidor→lib; ramas-zombie solo MENCIONA a proteger-arbol en un comentario (por qué la
# señal (p) NO corre ahí: proteger-arbol pregunta por commits orfanados, no por contenido). Sin source de vuelta.
# analizar-comando-git|limpiar-residuo: acg__cache_confiable usa
# CLAUDE_RESIDUO_DIAS_TMP como fallback de TTL para que ambos compartan la MISMA política declarada (7 días)
# sobre la MISMA familia de archivos (acg-mrdest-*) — limpiar-residuo YA mencionaba a analizar-comando-git
# (los barre); ahora la lib menciona a limpiar-residuo EN UN COMENTARIO para explicar de dónde sale el
# default. Ninguno sourcea al otro ni hay contenido que rebote — es acuerdo de POLÍTICA, no dependencia.
# aviso-contexto|checkpoint-mecanico-comun, aviso-contexto|checkpoint-mecanico y
# checkpoint-mecanico|checkpoint-mecanico-comun: el lanzador del
# andamio se FACTORIZÓ a la lib checkpoint-mecanico-comun.sh; aviso-contexto.sh (umbral) y
# checkpoint-mecanico.sh (PreCompact) la SOURCEAN (lib<->consumidor) y son hooks HERMANOS que se mencionan
# en sus encabezados (contexto de por qué existen). No es ciclo — la mecánica vive UNA vez, en la lib.
# limpiar|limpiar-impl-{ramas,worktrees,residuo}: los 3
# ejecutables sueltos limpiar-ramas.sh/limpiar-worktrees.sh/limpiar-residuo.sh
# se renombraron (git mv, misma lógica) a limpiar-impl-*.sh y quedaron RETIRADOS como nombres públicos
# (ver MANIFEST); el dispatcher limpiar.sh es el único punto de entrada. Es dispatcher<->implementación
# (el dispatcher exec-ea cada impl por nombre; cada impl documenta en su cabecera que se invoca vía
# `limpiar.sh <subcomando>`, no un ciclo de contenido — la lógica de cada barrido vive UNA vez, en su impl.
# recordar-cosechar|sincronizar-tasklist, recordar-cosechar|to-do, sincronizar-tasklist|to-do: la
# maquinaria del espejo/sembrado vive UNA vez en la lib
# sincronizar-tasklist.sh; el hook recordar-cosechar.sh la SOURCEA (lib<->consumidor) y el skill to-do la
# EJECUTA para el sentido inverso. Hook y skill se mencionan en sus cabeceras (dos disparadores de la MISMA
# lógica: Stop→durable / /to-do→HUD). No es ciclo — la lógica no rebota, vive en la lib.
# cerrar-slice|estandar-pruebas: la regla de pruebas vive UNA vez en estandar-pruebas; cerrar-slice es su punto
# de ejecución (corre la pasada y trae contraprueba.sh) y el estándar lo nombra como el lugar donde corre. Es
# regla<->punto de ejecución; el contenido no rebota.
# estandar-pruebas|forzar-revision: el hook manda invocar el estándar y el estándar dice qué lo hace cumplir; la regla vive en el estándar.
# checkpoint|reconstruir-contexto y reconstruir-contexto|rehidratar-hilo: la red de emergencia es HERMANA
# del par checkpoint/rehidratar-hilo (como
# checkpoint|rehidratar-hilo arriba) — cada hermana enruta a reconstruir-contexto para el caso en que el
# checkpoint quedó pobre, y reconstruir-contexto cierra el lazo apuntando de vuelta a ambas (excava →
# re-vuelca con checkpoint). Es el MISMO handshake "Qué NO es / punto de entrada" de los demás pares de
# continuidad; el contenido no rebota — cada skill define SU rol y cita al otro como destino.
ce_els=()
for d in "$SCRIPT_DIR"/skills/*/; do [ -d "$d" ] && ce_els+=("$(basename "$d")"); done
for h in "$HOOKS"/*.sh; do [ -e "$h" ] && ce_els+=("$(basename "$h" .sh)"); done
ce_fileof() { if [ -f "$SCRIPT_DIR/skills/$1/SKILL.md" ]; then echo "$SCRIPT_DIR/skills/$1/SKILL.md"; elif [ -f "$HOOKS/$1.sh" ]; then echo "$HOOKS/$1.sh"; fi; }
ce_new=0
for x in "${ce_els[@]}"; do
  fx="$(ce_fileof "$x")"; [ -z "$fx" ] && continue
  for y in "${ce_els[@]}"; do
    [[ "$x" < "$y" ]] || continue
    fy="$(ce_fileof "$y")"; [ -z "$fy" ] && continue
    if grep -qw "$y" "$fx" 2>/dev/null && grep -qw "$x" "$fy" 2>/dev/null; then
      if ! printf '%s\n' "$CE_ALLOW" | grep -qxF "$x|$y"; then
        bad "ref bidireccional NUEVA (¿circular?): $x <-> $y — revísala (o agrégala al allowlist si es benigna)"; ce_new=1
      fi
    fi
  done
done
[ "$ce_new" = 0 ] && ok "sin referencias circulares nuevas (los pares bidireccionales presentes son los benignos del allowlist)"
