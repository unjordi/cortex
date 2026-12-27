-- =====================================================================
--  filtro-divs.lua  —  filtro Lua de pandoc para la skill md-a-tex-pdf
--  ---------------------------------------------------------------------
--  Mapea fenced divs SEMÁNTICOS del .md a ENTORNOS LaTeX que el .sty
--  define como tcolorbox. CERO LaTeX en el .md:
--
--      ::: recuadro
--      contenido...
--      :::
--
--      ::: nota
--      ::: aviso
--
--  Título opcional con atributo:
--      ::: {.recuadro title="Infraestructura"}
--      ...
--      :::
--
--  Clases soportadas -> entorno del .sty (mismo nombre).
-- =====================================================================
local ENTORNOS = { recuadro = true, nota = true, aviso = true }

-- El título va CRUDO dentro de \begin{cls}[title]; un carácter LaTeX-especial
-- (% & # _ $ ~ ^ \ { } [ ]) rompería la compilación o truncaría el optarg.
-- Se escapa antes de inyectarlo. El backslash va PRIMERO (para no re-escapar los
-- que agregamos después). Los corchetes van AL FINAL (envueltos en llaves, tras
-- el gsub de {} para no re-escapar esas llaves): un ] crudo CERRARÍA el optarg
-- de tcolorbox \begin{cls}[<titulo>] antes de tiempo -> título truncado + fuga.
local function escapar_latex(s)
  s = s:gsub("\\", "\\textbackslash{}")
  s = s:gsub("([%%&#_%${}])", "\\%1")
  s = s:gsub("~", "\\textasciitilde{}")
  s = s:gsub("%^", "\\textasciicircum{}")
  s = s:gsub("([%[%]])", "{%1}")   -- [] -> {[} {]} : el ] deja de cerrar el optarg
  return s
end

function Div(el)
  for _, cls in ipairs(el.classes) do
    if ENTORNOS[cls] then
      local titulo = el.attributes["title"]
      local abre = "\\begin{" .. cls .. "}"
      if titulo and titulo ~= "" then
        abre = "\\begin{" .. cls .. "}[" .. escapar_latex(titulo) .. "]"
      end
      local out = { pandoc.RawBlock("latex", abre) }
      for _, b in ipairs(el.content) do out[#out + 1] = b end
      out[#out + 1] = pandoc.RawBlock("latex", "\\end{" .. cls .. "}")
      return out
    end
  end
  return nil
end
