local M = {}
_G.WallColors = M

function M.save_current_theme(theme_name)
  if not theme_name or theme_name == "" then
    return
  end
  local theme_file = vim.fn.stdpath("data") .. "/current_theme.txt"
  local f = io.open(theme_file, "w")
  if f then
    f:write(theme_name .. "\n")
    f:close()
  end
  if theme_name ~= "wallcolors" then
    local std_file = vim.fn.stdpath("data") .. "/last_standard_theme.txt"
    local sf = io.open(std_file, "w")
    if sf then
      sf:write(theme_name .. "\n")
      sf:close()
    end
  end
end

function M.get_last_standard_theme()
  local std_file = vim.fn.stdpath("data") .. "/last_standard_theme.txt"
  local sf = io.open(std_file, "r")
  if sf then
    local theme = vim.trim(sf:read("*a") or "")
    sf:close()
    if theme ~= "" and theme ~= "wallcolors" then
      return theme
    end
  end
  return "nord"
end

local function data_file(name)
  return vim.fn.stdpath("data") .. "/" .. name
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function write_file(path, content)
  local f = io.open(path, "w")
  if f then
    f:write(content)
    f:close()
  end
end

function M.matiz_bin()
  local candidates = {
    vim.fn.exepath("matiz"),
    vim.fn.expand("~/go/bin/matiz"),
  }
  for _, bin in ipairs(candidates) do
    if bin ~= "" and vim.fn.executable(bin) == 1 then
      return bin
    end
  end
end

-- matiz prints OSC escape sequences (no JSON): OSC 4;N;#hex for the 16 ANSI
-- colors, OSC 10 for foreground and OSC 11 for background.
function M.parse_matiz(output)
  local colors = {}
  for idx, hex in output:gmatch("\27%]4;(%d+);(#%x%x%x%x%x%x)") do
    colors["color" .. idx] = hex
  end
  local fg = output:match("\27%]10;(#%x%x%x%x%x%x)")
  local bg = output:match("\27%]11;(#%x%x%x%x%x%x)")
  if not (fg and bg and colors.color0 and colors.color15) then
    return nil
  end
  return { background = bg, foreground = fg, colors = colors }
end

-- Run matiz (with `-i path`, or on the current macOS wallpaper when path is
-- nil) and apply the result. `source` is "system" or "file".
local function run_matiz(filepath, opts)
  opts = opts or {}
  local bin = M.matiz_bin()
  if not bin then
    vim.notify("matiz not found (go install github.com/VictorHumberto01/matiz@latest)", vim.log.levels.ERROR)
    return
  end

  local cmd = { bin, "-d", tostring(M.get_deviation()) }
  if filepath then
    vim.list_extend(cmd, { "-i", filepath })
  end

  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      local output = res.stdout or ""
      if res.code ~= 0 then
        local msg = vim.trim(output .. (res.stderr or ""))
        vim.notify("Error generating colors: " .. msg, vim.log.levels.ERROR)
        return
      end

      local parsed = M.parse_matiz(output)
      if not parsed then
        vim.notify("Error parsing matiz output: " .. vim.trim(output), vim.log.levels.ERROR)
        return
      end

      local encoded = vim.json.encode(parsed)
      local changed = read_file(data_file("wallcolors.json")) ~= encoded
      write_file(data_file("wallcolors.json"), encoded)
      write_file(data_file("wallcolors_source.txt"), (filepath and "file" or "system") .. "\n")
      if filepath then
        write_file(data_file("wallcolors_file.txt"), filepath .. "\n")
      end

      -- Silent refresh: nothing to do if palette is unchanged and already active
      if opts.silent and not changed and vim.g.colors_name == "wallcolors" then
        return
      end

      local cs_ok, cs_err = pcall(vim.cmd.colorscheme, "wallcolors")
      if cs_ok then
        if not opts.silent then
          vim.notify(
            filepath and "Wallpaper colors applied!" or "Colors from current macOS wallpaper applied!",
            vim.log.levels.INFO
          )
        end
      else
        vim.notify("Error applying wallcolors: " .. tostring(cs_err), vim.log.levels.ERROR)
      end
    end)
  end)
end

function M.apply_wallpaper_file(filepath)
  run_matiz(filepath)
end

-- Uses the desktop picture of the main display (matiz detects it itself)
function M.apply_system_wallpaper(opts)
  run_matiz(nil, opts)
end

-- True when the active palette came from the system wallpaper (not a picked file)
function M.follows_system_wallpaper()
  return vim.trim(read_file(data_file("wallcolors_source.txt")) or "") == "system"
end

-- Experimental: iTerm2 doesn't support the kitty graphics protocol (no snacks.image
-- support), so we draw its native inline-image escape (OSC 1337) directly at the
-- preview window's screen position via nvim_ui_send. This bypasses Neovim's normal
-- text redraw, so the image can flicker/vanish on unrelated redraws.
function M.send_iterm2_image(winid, image_path)
  if not (winid and vim.api.nvim_win_is_valid(winid)) then
    return
  end

  local fd = io.open(image_path, "rb")
  if not fd then
    return
  end
  local data = fd:read("*a")
  fd:close()
  if not data or data == "" then
    return
  end

  local pos = vim.api.nvim_win_get_position(winid)
  local width = vim.api.nvim_win_get_width(winid)
  local height = vim.api.nvim_win_get_height(winid)
  local b64 = vim.base64.encode(data)

  local move = string.format("\27[%d;%dH", pos[1] + 1, pos[2] + 1)
  local osc = string.format(
    "\27]1337;File=inline=1;width=%d;height=%d;preserveAspectRatio=1:%s\7",
    width,
    height,
    b64
  )
  vim.api.nvim_ui_send(move .. osc)
end

-- Neovim's own redraw cycle repaints the (empty) preview buffer shortly after we
-- inject the image, wiping out everything but a sliver at the top. There's no
-- reliable "last write wins" point, so we redraw-then-send once the current cycle
-- settles, and send again shortly after to win any trailing redraw race.
local iterm2_render_timer = nil

function M.render_iterm2_preview(winid, image_path)
  if iterm2_render_timer then
    pcall(function()
      iterm2_render_timer:stop()
      iterm2_render_timer:close()
    end)
    iterm2_render_timer = nil
  end

  local function draw()
    M.send_iterm2_image(winid, image_path)
  end

  vim.schedule(function()
    vim.cmd("redraw")
    draw()
  end)

  iterm2_render_timer = vim.uv.new_timer()
  iterm2_render_timer:start(80, 0, function()
    vim.schedule(draw)
    if iterm2_render_timer then
      iterm2_render_timer:stop()
      iterm2_render_timer:close()
      iterm2_render_timer = nil
    end
  end)
end

function M.pick_wallpaper()
  vim.ui.input({ prompt = "Wallpaper Directory: ", default = "~/Pictures", completion = "dir" }, function(input_path)
    if not input_path or input_path == "" then
      return
    end

    local expanded_path = vim.fn.expand(input_path)
    if vim.fn.isdirectory(expanded_path) == 0 then
      vim.notify("Directory not found: " .. input_path, vim.log.levels.ERROR)
      return
    end

    local function resolve_image_path(entry)
      local image_path = entry.path or entry.filename
      if not image_path:match("^/") then
        image_path = vim.fs.joinpath(expanded_path, image_path)
      end
      return image_path
    end

    local has_snacks, snacks = pcall(require, "snacks")
    local kitty_protocol = has_snacks and snacks.image and snacks.image.supports_terminal()
    local iterm2 = not kitty_protocol
      and (os.getenv("TERM_PROGRAM") == "iTerm.app" or os.getenv("LC_TERMINAL") == "iTerm2")

    local image_previewer = false
    if kitty_protocol then
      image_previewer = require("telescope.previewers").new_buffer_previewer({
        title = "Wallpaper Preview",
        define_preview = function(self, entry)
          snacks.image.buf.attach(self.state.bufnr, { src = resolve_image_path(entry) })
        end,
      })
    elseif iterm2 then
      image_previewer = require("telescope.previewers").new_buffer_previewer({
        title = "Wallpaper Preview",
        define_preview = function(_, entry, status)
          local preview_win = status.layout.preview and status.layout.preview.winid
          M.render_iterm2_preview(preview_win, resolve_image_path(entry))
        end,
      })
    elseif vim.fn.executable("chafa") == 1 then
      image_previewer = require("telescope.previewers").new_termopen_previewer({
        cwd = expanded_path,
        get_command = function(entry, status)
          local preview_win = status.layout.preview and status.layout.preview.winid
          local width = 40
          local height = 20
          if preview_win and vim.api.nvim_win_is_valid(preview_win) then
            width = math.max(20, vim.api.nvim_win_get_width(preview_win) - 2)
            height = math.max(10, vim.api.nvim_win_get_height(preview_win) - 2)
          end

          return {
            "sh",
            "-c",
            "chafa --format=symbols --colors=full --symbols=block+border+space+half+quad+sextant --size=$1x$2 --animate=off -- \"$3\"; while :; do sleep 3600; done",
            "telescope-chafa",
            tostring(width),
            tostring(height),
            resolve_image_path(entry),
          }
        end,
      })
    end

    require("telescope.builtin").find_files({
      prompt_title = "Wallpapers (" .. input_path .. ")",
      cwd = expanded_path,
      -- kitty/ghostty/wezterm: imagem real via snacks.image. iTerm2: OSC 1337 experimental.
      -- Sem nenhum dos dois, cai para chafa (arte em texto) e, sem chafa, sem preview.
      previewer = image_previewer,
      attach_mappings = function(prompt_bufnr, map)
        local actions = require("telescope.actions")
        local action_state = require("telescope.actions.state")

        local function on_select()
          local selection = action_state.get_selected_entry()
          actions.close(prompt_bufnr)

          if not selection then
            return
          end

          local filepath = selection.path or selection.filename
          if not filepath:match("^/") then
            local cwd = expanded_path:match("/$") and expanded_path or (expanded_path .. "/")
            filepath = cwd .. filepath
          end
          filepath = vim.fn.expand(filepath)

          M.apply_wallpaper_file(filepath)
        end

        map({ "i", "n" }, "<CR>", on_select)
        return true
      end,
    })
  end)
end

function M.use_terminal_theme()
  local ok, err = pcall(vim.cmd.colorscheme, "terminal")
  if not ok then
    vim.notify("Error applying terminal colors: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  M.save_current_theme("terminal")
  vim.notify("Using terminal color palette", vim.log.levels.INFO)
end

function M.select_standard_theme()
  local has_snacks, snacks = pcall(require, "snacks")
  if has_snacks and snacks.picker and snacks.picker.colorschemes then
    snacks.picker.colorschemes()
  else
    local has_telescope, tb = pcall(require, "telescope.builtin")
    if has_telescope then
      tb.colorscheme({ enable_preview = true })
    else
      vim.ui.select(vim.fn.getcompletion("", "color"), {
        prompt = "Select Colorscheme: ",
      }, function(selected)
        if selected then
          vim.cmd.colorscheme(selected)
        end
      end)
    end
  end
end

function M.restore_wallpaper()
  local cache_file = vim.fn.stdpath("data") .. "/wallcolors.json"
  if not vim.uv.fs_stat(cache_file) then
    vim.notify("No wallpaper saved yet. Select a wallpaper first!", vim.log.levels.WARN)
    M.pick_wallpaper()
    return
  end
  local ok, err = pcall(vim.cmd.colorscheme, "wallcolors")
  if ok then
    vim.notify("Wallpaper colors reapplied!", vim.log.levels.INFO)
  else
    vim.notify("Error loading wallcolors: " .. tostring(err), vim.log.levels.ERROR)
  end
end

function M.toggle_theme()
  local current = vim.g.colors_name or ""
  if current == "wallcolors" then
    local target = M.get_last_standard_theme()
    local ok, err = pcall(vim.cmd.colorscheme, target)
    if ok then
      vim.notify("Theme changed to: " .. target, vim.log.levels.INFO)
    else
      vim.notify("Error applying theme: " .. tostring(err), vim.log.levels.ERROR)
    end
  else
    M.restore_wallpaper()
  end
end

-- Max degrees each ANSI color may drift from its standard hue toward the image's
-- hues (matiz -d): 0 = standard hues, 180 = follow the image freely.
function M.get_deviation()
  local value = tonumber(vim.trim(read_file(data_file("wallcolors_deviation.txt")) or ""))
  if value then
    return math.max(0, math.min(180, value))
  end
  return 90
end

-- Regenerate the palette from the same source (system wallpaper or last file)
function M.regenerate(opts)
  if M.follows_system_wallpaper() then
    M.apply_system_wallpaper(opts)
    return
  end
  local last = vim.trim(read_file(data_file("wallcolors_file.txt")) or "")
  if last ~= "" and vim.uv.fs_stat(last) then
    run_matiz(last, opts)
  end
end

function M.set_deviation(val)
  local num = tonumber(val)
  if not num then
    vim.notify("Invalid deviation value: " .. tostring(val), vim.log.levels.ERROR)
    return
  end
  num = math.max(0, math.min(180, math.floor(num + 0.5)))
  write_file(data_file("wallcolors_deviation.txt"), tostring(num) .. "\n")
  vim.notify(string.format("Hue deviation set to %d°", num), vim.log.levels.INFO)
  M.regenerate()
end

function M.adjust_deviation_menu()
  local current = M.get_deviation()
  local presets = {
    { text = "90° (Default - colors follow the image)", val = 90 },
    { text = "0°   (Standard hues: red, green, blue...)", val = 0 },
    { text = "30° (Mostly standard hues, slight tint)", val = 30 },
    { text = "60° (Balanced)", val = 60 },
    { text = "180° (Fully follow the image's hues)", val = 180 },
    { text = "Custom (enter degrees from 0 to 180)", val = "custom" },
  }
  vim.ui.select(presets, {
    prompt = string.format("Hue Deviation (Current: %d°):", current),
    format_item = function(item)
      return item.text
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.val == "custom" then
      vim.ui.input({ prompt = "Enter degrees (0 to 180): ", default = tostring(current) }, function(input)
        if input and vim.trim(input) ~= "" then
          M.set_deviation(vim.trim(input))
        end
      end)
    else
      M.set_deviation(choice.val)
    end
  end)
end

function M.get_brightness()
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

function M.set_brightness(val)
  local num = tonumber(val)
  if not num then
    vim.notify("Invalid brightness value: " .. tostring(val), vim.log.levels.ERROR)
    return
  end
  if num > 2.0 then
    num = num / 100.0
  end
  num = math.max(0.0, math.min(2.0, num))

  vim.g.wallcolors_brightness = num
  local brightness_file = vim.fn.stdpath("data") .. "/wallcolors_brightness.txt"
  local bf = io.open(brightness_file, "w")
  if bf then
    bf:write(tostring(num) .. "\n")
    bf:close()
  end

  local pct = math.floor(num * 100 + 0.5)
  vim.notify(string.format("Wallpaper brightness set to %d%%", pct), vim.log.levels.INFO)

  if vim.g.colors_name == "wallcolors" then
    pcall(vim.cmd.colorscheme, "wallcolors")
  end
end

function M.adjust_brightness_menu()
  local current_pct = math.floor(M.get_brightness() * 100 + 0.5)
  vim.ui.input({
    prompt = "Enter brightness percentage (0 to 200): ",
    default = tostring(current_pct),
  }, function(input)
    if input and vim.trim(input) ~= "" then
      M.set_brightness(vim.trim(input):gsub("%%", ""))
    end
  end)
end

function M.get_saturation()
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
  return 1.0 -- Default: 100% (no saturation reduction)
end

function M.set_saturation(val)
  local num = tonumber(val)
  if not num then
    vim.notify("Invalid saturation value: " .. tostring(val), vim.log.levels.ERROR)
    return
  end
  if num > 1.0 then
    num = num / 100.0
  end
  num = math.max(0.0, math.min(1.0, num))

  vim.g.wallcolors_saturation = num
  local sat_file = vim.fn.stdpath("data") .. "/wallcolors_saturation.txt"
  local sf = io.open(sat_file, "w")
  if sf then
    sf:write(tostring(num) .. "\n")
    sf:close()
  end

  local pct = math.floor(num * 100 + 0.5)
  vim.notify(string.format("Wallpaper saturation set to %d%%", pct), vim.log.levels.INFO)

  if vim.g.colors_name == "wallcolors" then
    pcall(vim.cmd.colorscheme, "wallcolors")
  end
end

function M.adjust_saturation_menu()
  local current_pct = math.floor(M.get_saturation() * 100 + 0.5)
  local presets = {
    { text = "100% (Recommended - Original saturation)", val = 1.0 },
    { text = "60%  (Softer - Pastel/Gruvbox style)", val = 0.60 },
    { text = "50%  (Medium - Neutral and comfortable tones)", val = 0.50 },
    { text = "80%  (Moderate - Slightly more vivid)", val = 0.80 },
    { text = "90%  (Vivid, but slightly balanced)", val = 0.90 },
    { text = "35%  (Low saturation - Almost monochromatic)", val = 0.35 },
    { text = "Custom (enter a percentage from 0 to 100)", val = "custom" },
  }

  vim.ui.select(presets, {
    prompt = string.format("Adjust Color Saturation (Current: %d%%):", current_pct),
    format_item = function(item)
      return item.text
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.val == "custom" then
      vim.ui.input({
        prompt = "Enter saturation percentage (0 to 100): ",
        default = tostring(current_pct),
      }, function(input)
        if input and vim.trim(input) ~= "" then
          local cleaned = vim.trim(input):gsub("%%", "")
          M.set_saturation(cleaned)
        end
      end)
    else
      M.set_saturation(choice.val)
    end
  end)
end

function M.theme_menu()
  local current_sat = math.floor(M.get_saturation() * 100 + 0.5)
  local current_brightness = math.floor(M.get_brightness() * 100 + 0.5)
  local options = {
    { text = "Use Current macOS Wallpaper (auto-detect)", action = M.apply_system_wallpaper },
    { text = "Select Wallpaper (choose an image)", action = M.pick_wallpaper },
    { text = string.format("Adjust Hue Deviation (Current: %d°)", M.get_deviation()), action = M.adjust_deviation_menu },
    { text = string.format("Adjust Brightness (Current: %d%%)", current_brightness), action = M.adjust_brightness_menu },
    { text = string.format("Adjust Color Saturation (Current: %d%%)", current_sat), action = M.adjust_saturation_menu },
    { text = "Use Terminal Colors", action = M.use_terminal_theme },
    { text = "Choose Default Colorscheme (Nord, Gruvbox, Everforest...)", action = M.select_standard_theme },
    { text = "Reapply Current Wallpaper Colors", action = M.restore_wallpaper },
    { text = "Toggle Wallpaper <-> Default Theme", action = M.toggle_theme },
  }

  vim.ui.select(options, {
    prompt = "Theme & Wallpaper Manager:",
    format_item = function(item)
      return item.text
    end,
  }, function(choice)
    if choice and choice.action then
      choice.action()
    end
  end)
end

-- Commands & autocmds setup
local function setup_commands_and_autocmds()
  vim.api.nvim_create_user_command("ThemeMenu", M.theme_menu, { desc = "Theme and Wallpaper Menu" })
  vim.api.nvim_create_user_command("ThemeSelect", M.select_standard_theme, { desc = "Select Default Colorscheme" })
  vim.api.nvim_create_user_command("ThemeTerminal", M.use_terminal_theme, { desc = "Use terminal color palette" })
  vim.api.nvim_create_user_command("WallpaperSelect", M.pick_wallpaper, { desc = "Select Wallpaper" })
  vim.api.nvim_create_user_command("WallpaperCurrent", function()
    M.apply_system_wallpaper()
  end, { desc = "Use colors from the current macOS wallpaper" })
  vim.api.nvim_create_user_command(
    "WallpaperColors",
    M.restore_wallpaper,
    { desc = "Reapply Wallpaper Colors" }
  )
  vim.api.nvim_create_user_command(
    "WallpaperBrightness",
    function(opts)
      if opts.args and vim.trim(opts.args) ~= "" then
        local cleaned = vim.trim(opts.args):gsub("%%", "")
        M.set_brightness(cleaned)
      else
        M.adjust_brightness_menu()
      end
    end,
    { nargs = "?", desc = "Adjust wallpaper brightness (e.g. :WallpaperBrightness 85)" }
  )
  vim.api.nvim_create_user_command(
    "WallpaperSaturation",
    function(opts)
      if opts.args and vim.trim(opts.args) ~= "" then
        local cleaned = vim.trim(opts.args):gsub("%%", "")
        M.set_saturation(cleaned)
      else
        M.adjust_saturation_menu()
      end
    end,
    { nargs = "?", desc = "Adjust wallpaper color saturation (e.g. :WallpaperSaturation 70)" }
  )
  vim.api.nvim_create_user_command("WallpaperDeviation", function(opts)
    if opts.args and vim.trim(opts.args) ~= "" then
      M.set_deviation(vim.trim(opts.args))
    else
      M.adjust_deviation_menu()
    end
  end, { nargs = "?", desc = "Max hue deviation 0-180 (e.g. :WallpaperDeviation 30)" })
  vim.api.nvim_create_user_command(
    "WallpaperToggle",
    M.toggle_theme,
    { desc = "Toggle between Wallpaper and Default Theme" }
  )

  -- When following the system wallpaper, pick up wallpaper changes on focus.
  -- matiz caches by wallpaper file + mtime, so this is ~20ms when unchanged.
  vim.api.nvim_create_autocmd({ "VimEnter", "FocusGained" }, {
    group = vim.api.nvim_create_augroup("WallColorsFollowSystem", { clear = true }),
    callback = function()
      if vim.g.colors_name == "wallcolors" and M.follows_system_wallpaper() then
        M.apply_system_wallpaper({ silent = true })
      end
    end,
  })

  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("WallColorsPersistence", { clear = true }),
    callback = function(args)
      local name = args.match or vim.g.colors_name
      if name and name ~= "" then
        if name ~= "terminal" then
          vim.o.termguicolors = true
        end
        M.save_current_theme(name)
      end
    end,
  })
end

return {
  {
    -- Renders the wallpaper palette (colors/wallcolors.lua) with the same
    -- roles and code colors as the VS Code and Zed themes
    "VictorHumberto01/matiz-themes",
    main = "matiz",
    lazy = true,
    opts = {},
  },
  {
    "nvim-telescope/telescope.nvim",
    init = function()
      setup_commands_and_autocmds()
    end,
    keys = {
      {
        "<leader>W",
        M.theme_menu,
        desc = "Theme / Wallpaper Menu",
      },
      {
        "<leader>wb",
        M.adjust_brightness_menu,
        desc = "Adjust Wallpaper Brightness",
      },
      {
        "<leader>ws",
        M.adjust_saturation_menu,
        desc = "Adjust Color Saturation",
      },
      {
        "<leader>wD",
        M.adjust_deviation_menu,
        desc = "Adjust Wallpaper Hue Deviation",
      },
      {
        "<leader>wn",
        M.apply_system_wallpaper,
        desc = "Use Current macOS Wallpaper",
      },
      {
        "<leader>wt",
        M.select_standard_theme,
        desc = "Select Default Colorscheme",
      },
      {
        "<leader>we",
        M.use_terminal_theme,
        desc = "Use Terminal Colors",
      },
      {
        "<leader>wp",
        M.pick_wallpaper,
        desc = "Select Wallpaper Image",
      },
      {
        "<leader>wc",
        M.restore_wallpaper,
        desc = "Reapply Wallpaper Colors",
      },
      {
        "<leader>wT",
        M.toggle_theme,
        desc = "Toggle Wallpaper / Default Theme",
      },
    },
  },
}
