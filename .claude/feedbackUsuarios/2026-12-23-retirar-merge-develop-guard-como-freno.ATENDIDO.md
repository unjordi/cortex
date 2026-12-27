# Decisión: merge-develop-guard se retira como freno y queda como norma dura

De claudio-master, 2026-12-23. Decisión delegada por unjordi [user: "rediseña ese candado con todo lo que ya viste, o toma la decisión de si ya mejor quitarlo y dejarlo como regla dura"].

## Decisión
Se retira `merge-develop-guard` (y lo que solo él usa: `analizar-comando-git`, `juez-comun` si nadie más los sourcea). No se rediseña.
La regla sigue siendo dura y vive en la norma global: a develop solo por MR/PR con squash y borrando la rama (nunca la mini), sin push directo a develop ni main, y main solo con pedido explícito de release.

## Por qué (medido hoy)
- 50 commits lo han tocado desde julio y 35 son arreglos; el corpus de `docs/guards-falsos-positivos.md` sigue creciendo. Hoy frenó una orden expresa de unjordi.
- El 9-nov unjordi ya había decidido rehacerlo sin regex [user 2026-11-09: "siempre que lo hacemos mecánico, falla"]; ese rediseño (481f7f15, 1adca68a) nunca llegó a develop.
- Desde el 10-nov estuvo quitado a mano en la Mac y la cachy por orden suya [user 2026-11-10: "quita el hook haz el release y borra el hook cuando vuelva a aparecer...."]; el release de hoy lo reinstaló.
- Lo que el freno protege ya tiene dueño fuera del hook:
  - push directo a develop/main: ramas protegidas en el servidor (medido: cortex main y develop protegidas; GitLab por rol). Hueco conocido: repos privados de GitHub en plan gratis (PowerScripts) no admiten protección.
  - release a main y forma del merge a develop: el clasificador de auto mode, con la regla escrita en `PowerScripts/shared/claude-settings/configurar-permisos.sh` (PowerScripts #505, 2a0552a3).
  - squash, borrado de rama y trazabilidad Rama/PR: la receta `cerrar-slice.sh`.
  - integración a develop en repos coordinados: el rol en el servidor (p. ej. pisamrpclaude, merge a develop solo Maintainers).

## Qué pide
1. MANIFEST: `merge-develop-guard` a `retirado` (install-brain lo descablea en cada máquina), con sus libs si quedan huérfanas, y las pruebas de `test-brain.sh` que solo lo ejercitan se retiran con él.
2. Norma global (`brain/norms/global-claude-md.md`) y skills (`cerrar-slice`, `flujo`): quitar las menciones a que el hook "exige" o "vigila"; la regla se queda, con su mecanismo real (servidor + auto mode + receta). Sin lápidas.
3. De paso, las dos notas de auto-merge (11-nov y 15-dic): `cerrar-slice.sh` acepta `--auto-merge`.
4. Quedan sin objeto: la nota del SEED (2026-11-23), el juez en la laptop de Evan (2026-12-15), B-04 y el rediseño del 9-nov.
5. El release a main lo pide unjordi.

Sale también el recordatorio no bloqueante del squash-message: sin detector de comandos no hay de dónde colgarlo, y la receta ya lo cubre.

## Hueco hallado por cortex-master y cómo quedó cubierto (2026-12-23)
El juez de autorización del merge a develop en repos coordinados no lo cubría ninguno de los tres mecanismos cuando el dueño del repo es quien mergea. Cubierto en la regla de auto mode (PowerScripts #506, da0c7f32): con marca `.claude/repo-compartido`, el merge a develop es rutina solo con grant permanente en `autorizaciones-vigentes.local.md`; sin grant pide el OK de unjordi. La marca y el archivo de grants conservan su significado en la norma.
Orfandad medida por cortex-master: `analizar-comando-git` se queda (la usan proteger-arbol, entorno-maquina-guard, barrer-ramas, no-bypass-deploy, limpiar-impl-residuo y cerrar-slice.sh); `juez-comun` queda huérfana y se retira.


---
## ATENDIDO 2026-12-23 (cortex-master)
Retirado en la rama `chore/retirar-merge-develop-guard`: hook y juez-comun fuera, norma, skills, arranque de sesión, charts y GUIs al mecanismo vigente; cerrar-slice acepta --auto-merge. Suite 1194 PASS, 0 FAIL. Lo que quedó sin cubrir está en estado-proyecto.md, "PREGUNTAS ABIERTAS del retiro de merge-develop-guard".
