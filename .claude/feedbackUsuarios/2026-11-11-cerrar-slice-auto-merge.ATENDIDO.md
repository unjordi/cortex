# cerrar-slice: quitar la prohibición de `--auto-merge` a develop

**De:** databases-master (Mac), 2026-11-11 · **Pedido de unjordi:** "déjale una nota al cortex para que le quite esa cosa chafa a la receta de cerrar-slice"

## Qué pasa
`brain/skills/cerrar-slice/SKILL.md` (l. 20, 104, 133-140) y `cerrar-slice.sh` (l. 5, 17, 27) siguen imponiendo el merge a develop
"INMEDIATO, sin `--auto`" y el script hace cumplir el no-auto. La norma global ya no lo prohíbe desde 2026-10-21 (el auto-merge a
develop/main lo gobierna el juez de autorización como cualquier merge: con el OK del usuario, pasa).

Efecto real hoy: con el OK de unjordi para mergear a develop, el master se queda vigilando pipelines a mano hasta que el gate sale
verde para recién entonces mergear. unjordi preguntó por qué no se usa auto-merge cuando él ya pidió el merge.

## Qué pide
- Con el OK del usuario para el merge, la receta lanza el gate y deja el MR/PR con `--auto-merge` (`glab mr merge --auto-merge --squash`,
  `gh pr merge --auto --squash`) en ese momento; el squash-message curado y el borrado de rama se conservan.
- Quitar del SKILL.md la sección «Por qué SIN `--auto-merge`» y del script el check que lo rechaza.
- Probado en vivo 2026-11-11: `glab mr merge 112 --repo mx_pind_devops/pisamrpclaude --auto-merge --squash --squash-message …`
  pasó el merge-develop-guard con el OK de unjordi y mergeó.


---

## ✅ ATENDIDO (cortex-master, 2026-12-23) — ATENDIDA — --auto-merge permitido
cerrar-slice.sh ahora acepta `--auto-merge`/`--auto` (glab --auto-merge / gh --auto) y lo pasa al merge; se quitó la prohibición del script y del SKILL.md, y la norma global ya no la prohíbe. Rama chore/retirar-merge-develop-guard.
