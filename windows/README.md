# Cortex Widget — Windows tray app

A native **WinForms tray widget** (.NET 10) that puts your Claude Code
subscription usage in the Windows notification area. It's the Windows port of
the [KDE plasmoid](../README.md) and the [macOS menu-bar app](../macos/README.md),
and renders the same three-tab breakdown.

- **Tray icon:** two stacked mini-bars — top = 5-hour block, bottom = weekly —
  each filled by its % and colored orange (or **red past 90 %**). The bar lengths
  are the glanceable signal; hover for the exact `Claude: 5h N% · 7d M%` tooltip.
- **Left-click → popup** with a vertical tab rail:
  - **Límites** — 5-hour + weekly progress bars, %, resets-in, API-equiv $.
  - **Resumen** — 9 stat cards (sessions, messages, tokens, active days, current
    & longest streak, peak hour, favorite model, API-equiv cost) + a GitHub-style
    daily-activity heatmap.
  - **Modelos** — stacked per-day token chart + a per-model table with in/out
    tokens and %.
  - **Proyectos** — same, grouped by project folder (`~/.claude/projects/<slug>`);
    the slug is mapped back to a readable name via `~/.claude.json`. A project with
    local Claude Code sessions is **expandable** (chevron): click a session to
    resume it in a new terminal (`claude --resume <id>` in its cwd — Windows
    Terminal if present, else `cmd.exe`). **Right-click a project or session row →
    Renombrar…** opens a small dialog to set a custom label (leave it empty to
    restore the original); a *Restaurar original* entry shows when an alias is
    active. Renames persist to `~/.claude/proyectos-alias.json` /
    `sesiones-alias.json` (honoring `CLAUDE_CONFIG_DIR`) and trigger a refetch so the
    list reloads with the new name — the same maps the macOS/Plasma ports read.
  - **Chats** — recent Claude **desktop-app** conversations (read-only): a per-model
    breakdown with %, a list of recents (title + model badge + relative date), and a
    footer showing the summary of the chat under the cursor. **Only shown when local
    chats exist.**
  - **Resumen / Modelos / Proyectos / Chats** each carry a **{hoy · 7d · 30d · ∞}**
    range footer (default ∞); it recomputes tokens, models, projects, the summary
    cards and the chat list over the chosen window (the heatmap stays all-time).
- **Right-click → menu:** Actualizar ahora · Iniciar con Windows (toggle) · Salir.

## Why a rewrite (not a port of the fetch script)

Linux and macOS run a bash `cortex-fetch` script on a systemd/launchd timer
that writes a cache file the UI reads. Windows has no bash/jq/curl by default, so
the always-running tray app **does the fetch itself in C#** every 5 minutes:

**Cortex.exe** (WinForms tray, always on), every 5 min:

1. OAuth `/usage` (HttpClient) -> exact 5h / 7d %, resets.
2. Transcripts `~/.claude/projects/*.jsonl` (System.Text) -> tokens/day+model, sessions, msgs, peak hour.
3. ccusage (if on PATH) -> API-equivalent $.

It writes `%LOCALAPPDATA%\cortex\{state,stats}.json` (`CORTEX_CACHE_DIR` overrides the folder; same schema as Linux/mac), reads them every 10 s tick, and
renders the tray icon + tooltip + popup.

The cache files use the **same schema** the other platforms write, so a snapshot
is inspectable and cross-platform-compatible. The 5-minute floor is preserved
(fetch only fires 5.5 min after the last attempt — failed ones count too — or on demand), keeping the
OAuth polling well under any abuse threshold.

## Data sources

| Figure | Source | Needs |
|---|---|---|
| 5-hour & weekly **%** and reset times | Anthropic OAuth `/usage` endpoint | just the token in `%USERPROFILE%\.claude\.credentials.json` |
| **Tokens** by day & model, days/heatmap | local transcripts, parsed in C# | nothing |
| **Sessions / messages / peak hour** | local transcripts, parsed in C# | nothing |
| API-equivalent **$ cost** | [ccusage](https://github.com/ryoppippi/ccusage) (`ccusage` or `npx ccusage@latest`) | Node.js on `PATH` |
| **Chats** tab + Proyectos **resume** list | bundled `bin\*.js` extractors run via `node` | Node.js on `PATH` |

Without Node/ccusage, everything works **except** the `$` figures (they show `—`),
the **Chats** tab, and the Proyectos **resume** list (all three need Node). The
percentages are exact and come straight from Anthropic; the tokens are parsed from
the same JSONL transcripts ccusage would read, so the Resumen/Modelos tabs are
fully populated on any machine — Node just adds the cost overlay and the two
extractors.

**Chats / sessions extraction.** `chats.json` and `sessions.json` are produced the
same way as Linux/macOS: `install.ps1` copies the bundled `bin\chats-extract.js`
and `bin\sessions-extract.js` next to the exe (`…\Programs\Cortex\bin`), and
each fetch runs them with `node` (fail-open: no Node / no script / an error just
leaves the file absent, so the Chats tab hides and the resume list stays empty).
`chats-extract.js` reads the desktop app's local IndexedDB (no network);
`sessions-extract.js` lists `~/.claude/projects/<slug>/*.jsonl`. They write into
`%LOCALAPPDATA%\cortex` alongside `state.json`/`stats.json`.

The `$` values are **API-equivalent** cost (what pay-per-token would have cost),
labeled "(API equiv local)" — a "how much is my subscription saving me?" signal,
not an invoice. They're local to this machine's transcripts.

## Install

**One command:**

```powershell
irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex
```

`bootstrap.ps1` winget-installs what is missing (Git, for the Git Bash the hooks run on; Node, optional, for the API-equiv
`$` and the Chats tab), downloads `Cortex.exe` from the rolling `windows-latest` release and runs `Cortex.exe --instalar`.
**Nothing is cloned or compiled.** You can also just download the exe and double-click it: it installs itself.

**The exe carries everything** (`src/Cortex/Paquete.targets`): the brain, the node helpers, a `jq` Git Bash can run and the
uninstaller. It unpacks them next to itself in `%LOCALAPPDATA%\Programs\Cortex`, installs the brain from there, sets the
`HKCU\…\Run` autostart entry, the Start menu shortcut and an "Installed apps" entry. When a newer exe opens, it replaces
the unpacked copy and reinstalls the brain by itself. The brain install log is `%LOCALAPPDATA%\cortex\instalar-cerebro.log`.

> The widget measures **Claude Code (the `claude` CLI)** — not the desktop app. The bootstrap also installs the CLI, but
> **you log in**: run `claude` and `/login` once. Your Pro/Max subscription works.

**Developing / QA of a branch** (needs the .NET 10 SDK): `pwsh -File windows\install.ps1 [-NoBrain] [-NoAutostart] [-NoLaunch]`
builds the exe from your clone and installs it the same way. A Debug build carries no package and never installs itself.
`windows/publicar-release.sh` builds and publishes the release exe from a Mac or Linux.

### Gotcha: "running scripts is disabled on this system" (ExecutionPolicy)

En algunas máquinas Windows el instalador **chilla por permisos de ejecución** aunque lo lances con
`iex`. Motivo: `iex` corre una *cadena* (no la frena la policy), pero el instalador de la CLI de Claude Code o el de
una rama en QA pueden correr un **archivo** `.ps1`, y eso **sí** está sujeto a la ExecutionPolicy. Si está en
`Restricted`/`AllSigned`, verás algo como *"... cannot be loaded because running scripts is disabled on
this system"*. Solución (elige una):

```powershell
# A) Permitir scripts SOLO en este proceso y re-lanzar (no cambia tu config global):
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex

# B) O abre PowerShell ya con bypass y corre el one-liner:
#    powershell -ExecutionPolicy Bypass -NoProfile -Command "irm https://raw.githubusercontent.com/unjordi/cortex/main/bootstrap.ps1 | iex"

# C) Persistente para tu usuario (una vez): Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

`-Scope Process` es lo más limpio: aplica solo a esa ventana, no toca la política global de la máquina.

## Autoupdate ligero (winturbo-style)

El paquete del exe trae un `version.json` con el `sha`, la `date` y la versión del commit con que se compiló. Al abrir la
pestaña **Cerebro**, el widget lo compara con el `build-sha` del release `windows-latest` (1×/15 min, **fail-open**: sin red
o sin release no molesta). Si difieren, dibuja el banner **"⬆ Actualizar widget (local → remoto)"**.

Al pulsarlo, un `.ps1` temporal y desprendido baja el exe, comprueba que llegó completo, cierra el widget, cambia el exe y
lo abre; el exe nuevo pone al día el cerebro. Si la descarga falla no se toca nada: la app sigue viva.

## Account guard (opt-in)

Claude Code and the Claude desktop app can share a single OS credential slot, so a
re-login on either can silently switch which account the widget reads. To catch
that, **pin the expected account**: right-click the tray icon → **Fijar esta
cuenta** (writes the active account's UUID to `%LOCALAPPDATA%\cortex\account`).
If the active account ever differs from the pinned one, the footer turns red with a
`⚠ … no es la cuenta fijada` warning and the tooltip shows `⚠ otra cuenta`.
**Quitar cuenta fijada** removes the pin. The file may hold a UUID or an email.

All three platforms share this guard (Linux/macOS read the same pin from
`~/.config/cortex/account`, overridable via `$CLAUDE_BRAIN_ACCOUNT`).

## Sync between machines (opt-in)

Roll up your Claude usage across every computer you use into one **combined view**.
It is **opt-in** — nothing is uploaded unless you point the widget at a cloud folder
your machines already share (Google Drive, etc.). Turn it on by setting the sync
folder in **one** of two ways (the env var wins):

- Env var `CLAUDE_BRAIN_SYNC_DIR`, or
- a plain-text file `%LOCALAPPDATA%\cortex\sync-dir` (same config style as the
  account pin).

The value is either an **explicit path** to the shared folder, or the literal
`auto` to autodetect Google Drive on Windows. `auto` probes, in order:
`%USERPROFILE%\My Drive`, `%USERPROFILE%\Google Drive`, `%USERPROFILE%\Mi unidad`,
`G:\My Drive`, `G:\Mi unidad`, `G:\` — and uses the first that exists, under a
`cortex-sync` subfolder (or the one your machines already share from an older name:
`claude-brain-sync`, `claude-quota-sync`). An explicit path is used **verbatim** (no subfolder
appended), so several machines must point at the *same* folder. Empty/unset = off.

How it works (mirrors the mac/linux `cortex-fetch` bash+jq exactly, so the
files are interchangeable across platforms):

1. After each fetch, this machine writes its own snapshot `<hostname>.json` =
   `{ machine, updated_at, account, stats }` into the sync folder (atomic write).
2. It reads every `*.json` there, keeps only those whose `account` matches this
   machine's (uuid, else email, else `default`), and merges them by day/model/
   project into `%LOCALAPPDATA%\cortex\stats-global.json`.

The combined view drives a toggle in the footer of **Resumen / Modelos / Proyectos**:
**🖥 this machine** vs **☁️ all** (the ☁️ pill shows the machine count when >1). The
toggle appears **only** when `stats-global.json` exists. Chats and per-project
sessions always stay local. Every step is **fail-open**: no cloud folder, a locked
file, or a broken snapshot just leaves the last good state and hides the toggle.

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\Cortex\uninstall.ps1"   # widget + brain
#   -NoBrain    remove only the widget      -KeepCache  keep %LOCALAPPDATA%\cortex
```

Also from Windows Settings → Installed apps → Cortex.

Your Claude Code credentials and transcripts are never touched.

## Development

```powershell
cd windows\src\Cortex
dotnet build                         # compile
dotnet run                           # run from source (framework-dependent)
dotnet run -- --shot ..\..\..\shots  # render the 3 popup tabs + tray icons to PNG
```

The `--shot <dir>` hook fetches once and renders every popup tab (Límites, Resumen,
Modelos, Proyectos, Chats, Cerebro) and the tray icon (at 16/24/32 px) to PNGs —
the headless way to eyeball the UI without clicking the tray. Source layout:

| File | Role |
|---|---|
| `Program.cs` | entry point, tray host, 10 s poll timer, autostart, popup positioning |
| `QuotaService.cs` | the fetch pipeline (OAuth + transcript parse + ccusage), cache I/O |
| `SyncService.cs` | (e) cross-machine sync: writes `<host>.json`, merges → `stats-global.json` |
| `Models.cs` | `state.json` / `stats.json` / `stats-global.json` / OAuth DTOs |
| `Format.cs` | pctColor, `Fmt.*`, `Rel.*`, prettyModel, palette — ports of main.qml |
| `StatsCompute.cs` | streaks, heatmap cells, model colors |
| `TrayIconRenderer.cs` | the two-row tray bitmap → `Icon` |
| `PopupForm.cs` | the owner-drawn 5-tab popover (incl. the Cerebro tab + update banner) |
| `Updater.cs` | lightweight autoupdate: reads `version.json`, checks GitHub, launches the detached ff-merge + reinstall |

## Notes / differences from Linux & macOS

- **No numeric % or ⟳reset in the tray icon.** The Windows notification area
  renders a *square* icon (the macOS status item and KDE panel are
  variable-width), so a bar + 2–3 digit number × 2 rows won't fit legibly at
  16 px. The two bar lengths carry the glance; the exact numbers live in the
  tooltip and the popup.
- **Light/dark theme** follows `AppsUseLightTheme`; the orange accent is fixed.
- **Cost needs Node.** See the table above — this is the one thing that silently
  degrades to `—` on a machine without Node/ccusage.
- **Token de-duplication.** Claude Code writes one JSONL line per content block of
  an assistant turn, each repeating the same `message.id` and the same cumulative
  `usage`. The parser dedupes by `message.id` (Linux/macOS get this for free from
  ccusage); without it the token counts inflate ~2–3×. "Mensajes" is a deliberate
  exception — it counts raw user/assistant lines, matching the other platforms.

## License

MIT (same as the rest of the repo — a fork of
[fuziontech/cortex](https://github.com/fuziontech/cortex)).
See [../LICENSE](../LICENSE).
