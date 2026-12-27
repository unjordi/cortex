# El juez del candado de merges no responde en la laptop de Evan

- **Qué pasó (15-dic):** el mrp-master de Evan Barragán reportó que el candado de integraciones «no pudo consultar a su revisor en ninguno de los dos intentos» al integrar a su rama personal; integró desde su copia local, que es la vía permitida para su mini-develop.
- **Qué revisar:** por qué el juez (la consulta del candado `merge-develop-guard`) falla en esa instalación de cortex (red, cuenta, versión del cerebro).
- **Contexto:** ese mismo día se dejó el merge a `develop` de pisamrpclaude solo para Maintainers en GitLab (Evan es Developer), así que el riesgo de una integración a develop sin juez ya lo frena GitLab.


---

## ✅ ATENDIDO (cortex-master, 2026-12-23) — SIN OBJETO con el retiro del juez de merge
El juez de autorización (juez-comun.sh) se RETIRÓ con merge-develop-guard el 2026-12-23 (quedó huérfano). Ya no hay juez que corra en la laptop de Evan ni en ningún lado; la autorización de merge la gobierna el clasificador auto-mode.
