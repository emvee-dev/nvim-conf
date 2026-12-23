-- Claude inline suggestions through the official `claude` CLI, so they use the
-- Claude subscription it is logged in with instead of a separately billed API
-- key. Requested on demand; Copilot provides the automatic suggestions.
local ns = vim.api.nvim_create_namespace("claude_inline")
local MODEL = "claude-haiku-5-5"
local TIMEOUT_MS = 15000
local CHARS_BEFORE, CHARS_AFTER = 8000, 2000
local SYSTEM = "You are a code completion engine. The user sends a file excerpt with a <cursor/> marker. "
  .. "Output only the text to insert at the marker: no explanation, no markdown fences, "
  .. "and do not repeat text already before or after the marker. Keep it short, at most a few lines."

local state = {} -- { buf, row, col, tick, text, job }

local function clear()
  if state.job then
    state.job:kill("sigterm")
  end
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  end
  state = {}
end

local function render(s, text)
  vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
  local lines = vim.split(text, "\n", { plain = true })
  local rest = {}
  for i = 2, #lines do
    rest[#rest + 1] = { { lines[i], "Comment" } }
  end
  vim.api.nvim_buf_set_extmark(s.buf, ns, s.row, s.col, {
    virt_text = { { lines[1], "Comment" } },
    virt_text_pos = "inline",
    virt_lines = #rest > 0 and rest or nil,
  })
end

local function clean(text, before)
  text = text:gsub("\r", ""):gsub("^```[^\n]*\n", ""):gsub("\n```%s*$", ""):gsub("%s+$", "")
  -- The model sometimes repeats the indentation the cursor is already at
  local indent = before:match("([^\n]*)$")
  if indent:match("^%s+$") and vim.startswith(text, indent) then
    text = text:sub(#indent + 1)
  end
  return text
end

local function request()
  clear()
  if vim.fn.executable("claude") == 0 then
    vim.notify("Claude inline: `claude` is not on PATH", vim.log.levels.ERROR)
    return
  end
  -- Clear other suggestions so only Claude's is shown
  if vim.fn.exists("*copilot#Dismiss") == 1 then
    vim.fn["copilot#Dismiss"]()
  end
  require("cmp").close()

  local buf = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  local before = table.concat(vim.api.nvim_buf_get_text(buf, 0, 0, row, col, {}), "\n")
  local after = table.concat(vim.api.nvim_buf_get_text(buf, row, col, -1, -1, {}), "\n")
  before = vim.fn.strcharpart(before, math.max(0, vim.fn.strchars(before) - CHARS_BEFORE))
  after = vim.fn.strcharpart(after, 0, CHARS_AFTER)

  -- An API key in the environment would take precedence over the subscription
  local env = vim.fn.environ()
  env.ANTHROPIC_API_KEY = nil
  env.ANTHROPIC_AUTH_TOKEN = nil
  env.MAX_THINKING_TOKENS = "0"

  local s = { buf = buf, row = row, col = col, tick = vim.api.nvim_buf_get_changedtick(buf) }
  state = s
  render(s, " …")
  s.job = vim.system({
    "claude", "-p",
    "--model", MODEL,
    "--tools", "",
    "--setting-sources", "",
    "--strict-mcp-config",
    "--no-session-persistence",
    "--system-prompt", SYSTEM,
  }, {
    stdin = ("File: %s\nFiletype: %s\n\n%s<cursor/>%s"):format(
      vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t"), vim.bo[buf].filetype, before, after),
    cwd = vim.fn.stdpath("cache"), -- keep project instructions out of the prompt
    env = env,
    clear_env = true,
    text = true,
    timeout = TIMEOUT_MS,
  }, vim.schedule_wrap(function(res)
    if state ~= s then
      return -- cancelled or superseded
    end
    s.job = nil
    if res.code ~= 0 then
      clear()
      local err = vim.trim((res.stderr or "") .. (res.stdout or ""))
      vim.notify("Claude inline: " .. (err ~= "" and err or "request failed or timed out"), vim.log.levels.WARN)
      return
    end
    local text = clean(res.stdout or "", before)
    if text == "" then
      clear()
      return
    end
    s.text = text
    render(s, text)
  end))
end

local function accept(first_line_only)
  local s = state
  if not s.text or vim.api.nvim_get_current_buf() ~= s.buf then
    return
  end
  local text = s.text
  if first_line_only then
    text = text:match("^\n*[^\n]*")
  end
  clear()
  local lines = vim.split(text, "\n", { plain = true })
  vim.api.nvim_buf_set_text(s.buf, s.row, s.col, s.row, s.col, lines)
  local last = #lines
  vim.api.nvim_win_set_cursor(0, { s.row + last, (last == 1 and s.col or 0) + #lines[last] })
end

vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP", "CursorMovedI", "InsertLeave", "BufLeave" }, {
  group = vim.api.nvim_create_augroup("claude_inline", { clear = true }),
  callback = function(ev)
    if not state.buf then
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    if ev.event == "InsertLeave" or ev.event == "BufLeave"
      or vim.api.nvim_buf_get_changedtick(state.buf) ~= state.tick
      or pos[1] - 1 ~= state.row or pos[2] ~= state.col then
      clear()
    end
  end,
})

vim.keymap.set("i", "<A-y>", request, { desc = "Claude: request suggestion" })
vim.keymap.set("i", "<A-a>", function() accept(false) end, { desc = "Claude: accept suggestion" })
vim.keymap.set("i", "<A-l>", function() accept(true) end, { desc = "Claude: accept first line" })
vim.keymap.set("i", "<A-e>", clear, { desc = "Claude: dismiss suggestion" })
