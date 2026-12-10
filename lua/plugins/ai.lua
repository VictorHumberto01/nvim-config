-- Chat com agentes de IA via ACP (Agent Client Protocol) usando o CodeCompanion.
--
-- Cada agente usa o próprio login (conta Claude, conta Google, ChatGPT...), não precisa de API key.
-- Para adicionar um agente novo, basta acrescentar uma entrada em `agents`:
--   name    = nome do adapter no CodeCompanion (aparece no seletor)
--   builtin = adapter ACP que já vem no CodeCompanion (claude_code, codex, gemini_cli, opencode,
--             cursor_cli, copilot_acp, goose, kiro, kimi_cli, mistral_vibe, cline_cli, ...)
--   cmd     = comando que inicia o agente em modo ACP (sobrescreve o padrão do builtin)
--   npx     = pacote npm usado via `npx -y` quando o binário de `cmd` não está no PATH
--   custom  = true para agentes sem adapter pronto (ex: Antigravity)
-- Agentes cujo binário não existe (e sem `npx`) são ignorados, então pode deixar tudo aqui.

local agents = {
  {
    -- Login: usa o login do `claude` (/login). Alternativa: `claude setup-token` e exportar
    -- CLAUDE_CODE_OAUTH_TOKEN no shell (o adapter lê sozinho)
    name = "claude_code",
    builtin = "claude_code",
    cmd = { "claude-agent-acp" },
    npx = "@zed-industries/claude-agent-acp",
  },
  {
    -- Login: rode `agy` uma vez e entre com a conta Google
    name = "antigravity",
    formatted_name = "Antigravity",
    custom = true,
    cmd = { "agy", "acp" },
  },
  {
    -- Login: conta Google no próprio Gemini CLI (oauth-personal)
    name = "gemini_cli",
    builtin = "gemini_cli",
    npx = "@google/gemini-cli",
    defaults = { auth_method = "oauth-personal" },
  },
  {
    -- Login: `codex login` com a conta do ChatGPT
    name = "codex",
    builtin = "codex",
    cmd = { "codex-acp" },
    npx = "@zed-industries/codex-acp",
    defaults = { auth_method = "chat-gpt" },
  },
  { name = "opencode", builtin = "opencode" },
  { name = "cursor_cli", builtin = "cursor_cli" },
  { name = "copilot_acp", builtin = "copilot_acp" },
}

-- Agente usado por padrão em um chat novo (cai no primeiro disponível se não existir)
local default_agent = "claude_code"

local function executable(cmd)
  return cmd and vim.fn.executable(cmd[1]) == 1
end

-- Comando padrão de cada builtin, para checar se o binário existe quando `cmd` não é informado
local builtin_cmds = {
  gemini_cli = { "gemini", "--experimental-acp" },
  opencode = { "opencode", "acp" },
  cursor_cli = { "agent", "acp" },
  copilot_acp = { "copilot", "--acp", "--stdio" },
}

-- Resolve o comando do agente: binário local > npx > indisponível (nil)
local function resolve_cmd(agent)
  local cmd = agent.cmd or builtin_cmds[agent.builtin]
  if executable(cmd) then
    return cmd
  end
  if agent.npx and vim.fn.executable("npx") == 1 then
    local npx_cmd = { "npx", "-y", agent.npx }
    -- mantém os argumentos do comando original (ex: "--experimental-acp")
    for i = 2, #(cmd or {}) do
      table.insert(npx_cmd, cmd[i])
    end
    return npx_cmd
  end
  if not cmd and agent.builtin and not agent.npx then
    return {} -- builtin sem comando conhecido: deixa o CodeCompanion decidir
  end
  return nil
end

-- Adapter para agentes ACP genéricos que não têm um builtin no CodeCompanion
local function custom_adapter(agent, cmd)
  local helpers = require("codecompanion.adapters.acp.helpers")
  return {
    name = agent.name,
    formatted_name = agent.formatted_name or agent.name,
    type = "acp",
    roles = { llm = "assistant", user = "user" },
    commands = { default = cmd },
    defaults = vim.tbl_extend("force", { mcpServers = {}, timeout = 20000 }, agent.defaults or {}),
    parameters = {
      protocolVersion = 1,
      clientCapabilities = { fs = { readTextFile = true, writeTextFile = true } },
      clientInfo = { name = "CodeCompanion.nvim", version = "1.0.0" },
    },
    handlers = {
      lifecycle = {
        setup = function()
          return true
        end,
        auth = function()
          return true
        end,
      },
      request = { build_messages = helpers.build_messages },
    },
  }
end

-- Monta os adapters ACP só com os agentes disponíveis nesta máquina
local function build_adapters()
  local adapters, available = {}, {}
  for _, agent in ipairs(agents) do
    local cmd = resolve_cmd(agent)
    if cmd then
      table.insert(available, agent.name)
      adapters[agent.name] = function()
        if agent.custom then
          return custom_adapter(agent, cmd)
        end
        local overrides = { defaults = agent.defaults }
        if #cmd > 0 then
          overrides.commands = { default = cmd }
        end
        return require("codecompanion.adapters").extend(agent.builtin, overrides)
      end
    end
  end
  return adapters, available
end

local adapters, available = build_adapters()

-- Abre um chat novo escolhendo o agente
local function pick_agent()
  if #available == 0 then
    vim.notify("Nenhum agente ACP encontrado no PATH", vim.log.levels.WARN)
    return
  end
  vim.ui.select(available, { prompt = "Agente de IA" }, function(choice)
    if choice then
      vim.cmd("CodeCompanionChat adapter=" .. choice)
    end
  end)
end

return {
  {
    "olimorris/codecompanion.nvim",
    dependencies = { "nvim-lua/plenary.nvim", "nvim-treesitter/nvim-treesitter" },
    cmd = { "CodeCompanion", "CodeCompanionChat", "CodeCompanionActions", "CodeCompanionCmd" },
    keys = {
      { "<leader>ai", "<cmd>CodeCompanionChat Toggle<cr>", mode = { "n", "v" }, desc = "Chat IA (toggle)" },
      { "<leader>an", pick_agent, desc = "Chat IA novo (escolher agente)" },
      { "<leader>ap", "<cmd>CodeCompanionActions<cr>", mode = { "n", "v" }, desc = "Ações IA" },
      { "<leader>ae", "<cmd>CodeCompanionChat Add<cr>", mode = "v", desc = "Enviar seleção ao chat IA" },
    },
    opts = {
      adapters = {
        acp = vim.tbl_extend("force", adapters, {
          opts = { show_presets = false },
        }),
      },
      interactions = {
        chat = {
          adapter = vim.tbl_contains(available, default_agent) and default_agent or available[1],
        },
      },
      opts = {
        language = "Portuguese",
      },
    },
  },
  {
    -- Renderiza o markdown das respostas dentro do buffer do chat
    "MeanderingProgrammer/render-markdown.nvim",
    optional = true,
    opts = function(_, opts)
      opts.file_types = opts.file_types or { "markdown" }
      if not vim.tbl_contains(opts.file_types, "codecompanion") then
        table.insert(opts.file_types, "codecompanion")
      end
    end,
  },
}
