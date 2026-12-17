---@class sidekick.cli.session.Opencode: sidekick.cli.Session
---@field port number
---@field pid number
---@field base_url string
local M = {}
M.__index = M
M.priority = 20
M.external = true

function M.sessions()
  local Procs = require("sidekick.cli.procs")
  local Util = require("sidekick.util")

  -- Get all listening ports with PIDs in one call
  local lines = Util.exec({ "lsof", "-w", "-iTCP", "-sTCP:LISTEN", "-P", "-n", "-Fn", "-Fp" }, { notify = false }) or {}

  -- Parse lsof output to build pid -> ports[] mapping
  local ports = {} ---@type table<number, number[]>
  local current_pid ---@type number?

  for _, line in ipairs(lines) do
    local pid = line:match("^p(%d+)$")
    if pid then
      current_pid = tonumber(pid)
    else
      local port = line:match("^n.*:(%d+)$")
      if port and current_pid then
        if not ports[current_pid] then
          ports[current_pid] = {}
        end
        local list = ports[current_pid]
        list[#list + 1] = tonumber(port)
      end
    end
  end

  -- Only the v1 API exposes the TUI routes used by this backend.
  ---@param pid_ports number[]
  ---@return number?
  local function find_api_port(pid_ports)
    for _, port in ipairs(pid_ports) do
      local _, body = Util.exec(
        { "curl", "-fs", "--max-time", "1", ("http://localhost:%d/global/health"):format(port) },
        { notify = false }
      )
      if body then
        local ok, health = pcall(vim.json.decode, body)
        if
          ok
          and type(health) == "table"
          and health.healthy == true
          and type(health.version) == "string"
          and health.version:match("^1%.")
        then
          return port
        end
      end
    end
  end

  -- Find opencode processes and match with the correct API port
  local ret = {} ---@type sidekick.cli.session.State[]

  for pid, pid_ports in pairs(ports) do
    local proc = vim.api.nvim_get_proc(pid)
    if proc and proc.name == "opencode" then
      local api_port = find_api_port(pid_ports)
      if api_port then
        ret[#ret + 1] = {
          id = "opencode-" .. pid,
          pid = pid,
          tool = "opencode",
          cwd = Procs.cwd(pid) or "",
          port = api_port,
          pids = Procs.pids(pid),
          mux_session = tostring(pid),
          base_url = ("http://localhost:%d"):format(api_port),
        }
      end
    end
  end
  return ret
end

function M:attach() end

function M:is_running()
  return self.pid and vim.api.nvim_get_proc(self.pid) ~= nil
end

function M:send(text)
  require("sidekick.util").curl(self.base_url .. "/tui/append-prompt", {
    method = "POST",
    data = { text = text },
  })
end

function M:submit()
  require("sidekick.util").curl(self.base_url .. "/tui/submit-prompt", {
    method = "POST",
    data = {},
  })
end

-- only register on Unix-like systems with lsof available
if vim.fn.has("win32") == 0 and vim.fn.executable("lsof") == 1 then
  require("sidekick.cli.session").register("opencode", M)
end

---@type sidekick.cli.Config
return {
  cmd = { "opencode" },
  env = {
    -- HACK: https://github.com/sst/opencode/issues/445
    OPENCODE_THEME = "system",
  },
  keys = {
    prompt = { "<a-p>", "prompt" },
  },
  is_proc = "\\<opencode\\>",
  url = "https://github.com/sst/opencode",
  continue = { "--continue" },
  native_scroll = true,
}
