#!/usr/bin/env python3
"""Saca UNA fila de un registro real de Claude Code y la deja publicable: mismos campos y mismo orden, sin texto ajeno.
   capturar-fila.py <registro.jsonl> <renglón> [<texto>]
Se conservan números, banderas y los textos de los campos de FIJOS; un identificador se cambia por uno de relleno (el mismo
siempre que se repite), las listas se cortan a tres elementos y todo lo demás queda en "…". <texto> es lo que dice el mensaje: va donde estaba el texto real."""
import json, re, sys, itertools
FIJOS = {"type", "kind", "role", "userType", "entrypoint", "version", "promptSource", "permissionMode", "commandMode", "turnOrigin",
         "rowSource", "sessionKind", "renderedRole", "timestamp", "producer", "fromMode", "status", "stop_reason", "agentType", "requestShape"}
ruta, renglon, texto = sys.argv[1], int(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else None
fila = json.loads(next(itertools.islice(open(ruta, "rb"), renglon - 1, None)))
origen = fila.get("origin") or (fila.get("attachment") or {}).get("origin") or {}
real = origen.get("handbackReportText") or origen.get("body")
if not origen: real = next((b["input"].get("message") for b in (fila.get("message") or {}).get("content") or [] if isinstance(b, dict) and b.get("name") == "SendMessage"), None)
vistos = {}
def id_de_relleno(v):
    n = lambda: vistos.setdefault(v, len(vistos) + 1)
    if re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", v): return "%08d-0000-4000-8000-000000000000" % n()
    if re.fullmatch(r"a[0-9a-f]{16}", v): return "a%016d" % n()
    if re.fullmatch(r"(toolu|msg|req)_\w+", v): return v.split("_")[0] + "_%024d" % n()
def limpia(v, llave=""):
    if isinstance(v, dict): return {id_de_relleno(k) or k: limpia(x, k) for k, x in v.items()}
    if isinstance(v, list): return [limpia(x, llave) for x in v[:3]]
    if not isinstance(v, str) or llave in FIJOS: return v
    if llave == "name" and v in ("Skill", "Agent", "SendMessage", "AskUserQuestion"): return v
    if llave == "skill": return v
    if id_de_relleno(v): return id_de_relleno(v)
    if texto is not None and real and real in v: return texto if llave in ("body", "handbackReportText", "message") else "…\n" + texto + "\n…"
    return "/Users/ana/repo" if llave == "cwd" else "…"
print(json.dumps(limpia(fila), ensure_ascii=False, separators=(",", ":")))
