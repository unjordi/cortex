-- =====================================================================
--  filtro-diagramas.lua  —  filtro Lua de pandoc para la skill md-a-tex-pdf
--  ---------------------------------------------------------------------
--  Renderiza bloques de código de DIAGRAMA a una imagen embebida, para
--  que el .md lleve diagramas EDITABLES sin escribir TikZ a mano:
--
--      ```mermaid                 ```dot   (o ```graphviz)
--      graph TD                   digraph { a -> b }
--        A --> B                  ```
--      ```
--
--  mermaid -> PNG con mermaid-cli (mmdc, o `npx @mermaid-js/mermaid-cli`)
--  dot     -> PDF vectorial con graphviz (dot)
--  La imagen se escribe en MD2TEXPDF_ASSETDIR (junto al .tex, para que
--  tectonic la encuentre) y se sustituye por un Image centrado.
--
--  Si falta la herramienta o el render falla: NO muere mudo — deja un
--  recuadro de aviso visible en el PDF y escribe un WARN en stderr.
-- =====================================================================
local OUTDIR = os.getenv("MD2TEXPDF_ASSETDIR") or "."
local STEM   = os.getenv("MD2TEXPDF_STEM") or "doc"
local n = 0

-- shell-quote robusto: envuelve en comillas simples y neutraliza cualquier
-- apóstrofo interno con el idiom '\'' → un ' en la ruta ya no rompe el quoting
-- (ni abre superficie de inyección). Se aplica a TODA ruta que va a os.execute.
local function shq(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function tiene(cmd)
  return os.execute("command -v " .. shq(cmd) .. " >/dev/null 2>&1") and true or false
end

local function existe(path)
  local f = io.open(path, "r")
  if f then f:close(); return true end
  return false
end

local function escribe(path, contenido)
  local f = assert(io.open(path, "w"))
  f:write(contenido); f:close()
end

local function warn(msg)
  io.stderr:write("[filtro-diagramas] " .. msg .. "\n")
end

-- recuadro de aviso in-situ cuando no se pudo renderizar
local function aviso(texto)
  return pandoc.Div(
    { pandoc.Para({ pandoc.Strong(pandoc.Str("[diagrama no renderizado] ")),
                    pandoc.Str(texto) }) },
    pandoc.Attr("", { "aviso" }, {}))
end

local function imagen(path)
  local img = pandoc.Image({}, path)
  img.attributes["width"] = "100%"     -- \pandocbounded lo acota a \linewidth
  return pandoc.Para({ img })
end

local function render_dot(code)
  n = n + 1
  local base = OUTDIR .. "/" .. STEM .. "-diag-" .. n
  escribe(base .. ".dot", code)
  if not tiene("dot") then
    warn("falta graphviz (dot); no puedo renderizar el bloque ```dot```. Instala: brew install graphviz")
    return aviso("falta graphviz (dot) — instala: brew install graphviz")
  end
  os.execute("dot -Tpdf " .. shq(base .. ".dot") .. " -o " .. shq(base .. ".pdf") .. " 2>/dev/null")
  if existe(base .. ".pdf") then return imagen(base .. ".pdf") end
  warn("dot falló al renderizar el diagrama #" .. n)
  return aviso("graphviz (dot) falló al renderizar este diagrama")
end

local function render_mermaid(code)
  n = n + 1
  local base = OUTDIR .. "/" .. STEM .. "-diag-" .. n
  escribe(base .. ".mmd", code)
  -- config puppeteer sin sandbox (headless robusto en CI/servidores)
  local pptr = OUTDIR .. "/.pptr.json"
  if not existe(pptr) then
    escribe(pptr, '{ "args": ["--no-sandbox", "--disable-setuid-sandbox"] }')
  end
  local base_cmd
  if tiene("mmdc") then
    base_cmd = "mmdc"
  elseif tiene("npx") then
    base_cmd = "npx -y @mermaid-js/mermaid-cli"
  else
    warn("falta mermaid-cli (mmdc) y npx; no puedo renderizar ```mermaid```. Instala Node/npx o `npm i -g @mermaid-js/mermaid-cli`")
    return aviso("falta mermaid-cli (mmdc) — instala Node + `npm i -g @mermaid-js/mermaid-cli`")
  end
  local cmd = base_cmd .. " -i " .. shq(base .. ".mmd") .. " -o " .. shq(base .. ".png")
           .. " -p " .. shq(pptr) .. " -b white -s 3 >/dev/null 2>&1"
  os.execute(cmd)
  if existe(base .. ".png") then return imagen(base .. ".png") end
  warn("mermaid-cli falló al renderizar el diagrama #" .. n
       .. " (la 1a vez descarga Chromium; puede tardar). Cmd: " .. base_cmd)
  return aviso("mermaid-cli falló al renderizar este diagrama")
end

function CodeBlock(el)
  for _, cls in ipairs(el.classes) do
    if cls == "mermaid" then return render_mermaid(el.text) end
    if cls == "dot" or cls == "graphviz" then return render_dot(el.text) end
  end
  return nil
end
