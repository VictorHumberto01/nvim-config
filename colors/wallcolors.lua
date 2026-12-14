-- Colorscheme file for wallpaper-generated colors. The palette (from the
-- wallpaper or a picked image, with the brightness and saturation set in the
-- menu) is rendered by matiz-themes, with the same roles and code colors as
-- the VS Code and Zed themes
local cache_file = vim.fn.stdpath("data") .. "/wallcolors.json"
local f = io.open(cache_file, "r")
if not f then
  vim.notify("No wallpaper colors found. Use <leader>W to select a wallpaper first.", vim.log.levels.WARN)
  vim.cmd("colorscheme tokyonight")
  return
end

local content = f:read("*a")
f:close()

local ok, parsed = pcall(vim.json.decode, content)
if not ok or not parsed or not parsed.background or not parsed.colors then
  vim.notify("Failed to parse wallpaper colors JSON.", vim.log.levels.ERROR)
  vim.cmd("colorscheme tokyonight")
  return
end

local ansi = {}
for i = 0, 15 do
  ansi[i + 1] = parsed.colors["color" .. i]
end
local palette = { background = parsed.background, foreground = parsed.foreground, ansi = ansi }

-- Applies fn to every color of the palette
local function map_palette(fn)
  palette.background = fn(palette.background)
  palette.foreground = fn(palette.foreground)
  for i, c in ipairs(palette.ansi) do
    palette.ansi[i] = fn(c)
  end
end

local function get_brightness()
  if vim.g.wallcolors_brightness ~= nil then
    local value = tonumber(vim.g.wallcolors_brightness)
    if value then
      return value > 2 and (value / 100) or value
    end
  end
  local brightness_file = vim.fn.stdpath("data") .. "/wallcolors_brightness.txt"
  local bf = io.open(brightness_file, "r")
  if bf then
    local value = tonumber(vim.trim(bf:read("*a") or ""))
    bf:close()
    if value then
      return value > 2 and (value / 100) or value
    end
  end
  return 1.0
end

local function get_saturation()
  if vim.g.wallcolors_saturation ~= nil then
    local s = tonumber(vim.g.wallcolors_saturation)
    if s then
      return s > 1 and (s / 100) or s
    end
  end
  local sat_file = vim.fn.stdpath("data") .. "/wallcolors_saturation.txt"
  local sf = io.open(sat_file, "r")
  if sf then
    local val = tonumber(vim.trim(sf:read("*a") or ""))
    sf:close()
    if val then
      return val > 1 and (val / 100) or val
    end
  end
  return 1.0 -- Padrão: 100% de saturação (sem redução)
end

local function hex_to_rgb(hex)
  hex = hex:gsub("#", "")
  if #hex == 3 then
    hex = hex:sub(1, 1):rep(2) .. hex:sub(2, 2):rep(2) .. hex:sub(3, 3):rep(2)
  end
  local r = tonumber(hex:sub(1, 2), 16) or 0
  local g = tonumber(hex:sub(3, 4), 16) or 0
  local b = tonumber(hex:sub(5, 6), 16) or 0
  return r / 255, g / 255, b / 255
end

local function rgb_to_hex(r, g, b)
  local ir = math.floor(math.max(0, math.min(1, r)) * 255 + 0.5)
  local ig = math.floor(math.max(0, math.min(1, g)) * 255 + 0.5)
  local ib = math.floor(math.max(0, math.min(1, b)) * 255 + 0.5)
  return string.format("#%02x%02x%02x", ir, ig, ib)
end

local function rgb_to_hsl(r, g, b)
  local max = math.max(r, g, b)
  local min = math.min(r, g, b)
  local h, s, l
  l = (max + min) / 2

  if max == min then
    h = 0
    s = 0
  else
    local d = max - min
    s = l > 0.5 and (d / (2 - max - min)) or (d / (max + min))
    if max == r then
      h = ((g - b) / d) + (g < b and 6 or 0)
    elseif max == g then
      h = ((b - r) / d) + 2
    else
      h = ((r - g) / d) + 4
    end
    h = h / 6
  end

  return h, s, l
end

local function hue_to_rgb(p, q, t)
  if t < 0 then t = t + 1 end
  if t > 1 then t = t - 1 end
  if t < 1 / 6 then return p + (q - p) * 6 * t end
  if t < 1 / 2 then return q end
  if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
  return p
end

local function hsl_to_rgb(h, s, l)
  if s == 0 then
    return l, l, l
  end
  local q = l < 0.5 and (l * (1 + s)) or (l + s - l * s)
  local p = 2 * l - q
  local r = hue_to_rgb(p, q, h + 1 / 3)
  local g = hue_to_rgb(p, q, h)
  local b = hue_to_rgb(p, q, h - 1 / 3)
  return r, g, b
end

local function adjust_saturation(hex, factor)
  if not hex or type(hex) ~= "string" or not hex:match("^#?[0-9a-fA-F]") then
    return hex
  end
  local r, g, b = hex_to_rgb(hex)
  local h, s, l = rgb_to_hsl(r, g, b)
  s = math.max(0, math.min(1, s * factor))
  local nr, ng, nb = hsl_to_rgb(h, s, l)
  return rgb_to_hex(nr, ng, nb)
end

local function adjust_brightness(hex, factor)
  if not hex or type(hex) ~= "string" or not hex:match("^#?[0-9a-fA-F]") then
    return hex
  end
  local r, g, b = hex_to_rgb(hex)
  local h, s, l = rgb_to_hsl(r, g, b)
  l = math.max(0, math.min(1, l * factor))
  local nr, ng, nb = hsl_to_rgb(h, s, l)
  return rgb_to_hex(nr, ng, nb)
end

local brightness_factor = get_brightness()
if brightness_factor ~= 1.0 then
  map_palette(function(c)
    return adjust_brightness(c, brightness_factor)
  end)
end

local sat_factor = get_saturation()
if sat_factor ~= 1.0 then
  map_palette(function(c)
    return adjust_saturation(c, sat_factor)
  end)
end

-- Preserve the wallpaper hue, but keep foreground text readable.
local function ensure_lightness(hex, minimum)
  if not hex or type(hex) ~= "string" or not hex:match("^#?[0-9a-fA-F]") then
    return hex
  end
  local r, g, b = hex_to_rgb(hex)
  local h, s, l = rgb_to_hsl(r, g, b)
  if l < minimum then
    l = minimum
    local nr, ng, nb = hsl_to_rgb(h, s, l)
    return rgb_to_hex(nr, ng, nb)
  end
  return hex
end

palette.foreground = ensure_lightness(palette.foreground, 0.78)
palette.ansi[8] = ensure_lightness(palette.ansi[8], 0.65) -- white (7)
palette.ansi[16] = ensure_lightness(palette.ansi[16], 0.90) -- bright white (15)

-- matiz keeps code colors at 4.5:1 contrast against the background, even
-- after the brightness and saturation adjustments above
local has_matiz, matiz = pcall(require, "matiz")
if has_matiz then
  matiz.apply(palette, { name = "wallcolors" })
else
  vim.notify("The matiz-themes plugin is required for wallcolors.", vim.log.levels.ERROR)
end
