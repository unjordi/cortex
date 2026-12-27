# CLAUDE_GIT_GUARD_SEED: solo en repo vacío

De claudio-master, 2026-11-23. Decisión de unjordi.

Hoy `merge-develop-guard.sh` (PASO 0, ~L376) deja pasar un push directo a main/develop con `CLAUDE_GIT_GUARD_SEED=1` sin mirar si el repo tiene historia: el escape de siembra es un bypass general.

Decidido: el escape vale SOLO si el repo no tiene commits; en un repo con historia, el push a base se frena igual con o sin SEED.

Prueba que lo fija (falla contra el código actual): SEED=1 + `git push origin main` en un repo con un commit → deny; SEED=1 en repo vacío → pasa.
Origen: auditoría de test-brain (N2), `~/.claude/projects/-Users-unjordi/memory/auditoria-pruebas-test-brain.md`.


---

## ✅ ATENDIDO (cortex-master, 2026-12-23) — SIN OBJETO con el retiro de merge-develop-guard
El escape `CLAUDE_GIT_GUARD_SEED` vivía en merge-develop-guard, que se RETIRÓ como freno el 2026-12-23 (nota 2026-12-23-retirar-merge-develop-guard-como-freno). El push directo a base lo gobiernan ahora las ramas protegidas del servidor + el clasificador auto-mode; no hay seed-escape que afinar.
