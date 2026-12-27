#!/usr/bin/env bash
# Corre el QuotaModel REAL del widget de macOS con el state.json que deja cortex-fetch cuando no puede refrescar:
# la última lectura se muestra con su cuenta y su antigüedad; "error" solo cuando no hay ningún número.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/../Sources/Cortex" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'SW'
import Foundation
func modelo(_ json: String) -> QuotaModel {
    let m = QuotaModel(); m.snapshot = try! JSONDecoder().decode(Snapshot.self, from: json.data(using: .utf8)!); return m
}
var pass = 0, fail = 0
func es(_ que: String, _ ok: Bool, _ got: String) { if ok { pass += 1 } else { fail += 1; print("  ✗ \(que): [\(got)]") } }
let vieja = modelo(#"{"updated_at":"2026-01-01T00:00:00Z","basis":"oauth","status":"warn","stale":true,"error":"sin red","account_email":"a@b.c","five_hour":{"percent":55},"weekly":{"percent":30}}"#)
es("lectura vieja: el pie abre con el aviso y trae la cuenta", vieja.footerText.hasPrefix("⏳ sin refrescar") && vieja.footerText.contains("a@b.c"), vieja.footerText)
es("lectura vieja: conserva su estado", vieja.statusKey == "warn", vieja.statusKey)
es("lectura vieja: el tooltip trae los números", vieja.tooltip.contains("55%"), vieja.tooltip)
let nada = modelo(#"{"updated_at":"2026-01-01T00:00:00Z","status":"error","stale":true,"error":"sin red","five_hour":null,"weekly":null}"#)
es("sin lectura: dice el error", nada.footerText == "error: sin red" && nada.statusKey == "error", nada.footerText)
let fresca = modelo(#"{"updated_at":"2026-01-01T00:00:00Z","basis":"oauth","status":"ok","stale":false,"error":null,"account_email":"a@b.c","five_hour":{"percent":5}}"#)
es("lectura fresca: sin aviso", !fresca.footerText.contains("sin refrescar") && fresca.statusKey == "ok", fresca.footerText)
print("PASS=\(pass) FAIL=\(fail)"); exit(fail == 0 ? 0 : 1)
SW
swiftc -o "$T/p" "$SRC/QuotaModel.swift" "$T/main.swift" 2> "$T/err" || { echo "no compiló:"; head -5 "$T/err"; exit 2; }
"$T/p"
