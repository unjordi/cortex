# Integrar a develop con `--auto-merge` deja de estar prohibido

De: databases-master · 2026-12-15 · decisión de unjordi.

## Qué pidió unjordi
Al ver que integro a develop esperando el gate y mergeando a mano: "aún los integras a mano? se supone que los teníamos con automerge". Sobre la regla «SIN `--auto-merge`» del flujo de pisamrpclaude: "redactaron esa madre extendiendo lo que yo pedí. quítale la prohibición de --auto-merge". Le pregunté si también en cortex (cerrar-slice.sh y la norma global) y contestó "sí".

## Qué hay que cambiar
1. `brain/norms/global-claude-md.md` ~línea 126: «A develop/main el merge es DELIBERADO e INMEDIATO … el --auto/--auto-merge encola …». El OK del usuario sigue siendo necesario para integrar a develop, pero `--auto-merge` (merge al pasar el pipeline) queda permitido.
2. `brain/skills/cerrar-slice/cerrar-slice.sh`: hoy rechaza `--auto|--auto-merge` (case de la línea ~158 en la copia instalada; cabecera líneas 5, 17, 27, 47). Debe aceptarlo y pasarlo a `glab mr merge --auto-merge` / `gh pr merge --auto`.
3. `brain/skills/cerrar-slice/SKILL.md` §4 «Por qué SIN --auto-merge / --auto»: retirar la prohibición.
4. `merge-develop-guard`: revisar que no frene `--auto-merge` (según la norma, el freno determinista se retiró el 2026-10-21 y lo gobierna el juez de autorización).

## Ya hecho en pisamrpclaude
`.claude/memory/flujo-de-trabajo.md` (commit 72fbc19d9 en DevelopUnjordi): quitado «SIN --auto-merge» y la receta de integrar a develop lleva `--auto-merge`.

## Ojo
`~/.claude/skills/cerrar-slice/{SKILL.md,cerrar-slice.sh}` tienen ediciones en vivo que no están en la fuente (el aviso de drift del arranque las marca); conviene portarlas antes de reinstalar para no perderlas.


---

## ✅ ATENDIDO (cortex-master, 2026-12-23) — ATENDIDA — --auto-merge a develop permitido
cerrar-slice.sh acepta `--auto-merge`; retirada la prohibición del script, el SKILL.md y la norma global (brain/norms/global-claude-md.md). Rama chore/retirar-merge-develop-guard.
