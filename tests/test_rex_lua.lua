-- Unit tests for rex/rex-hx.lua and all embedded Lua scripts in rex/core.scm.
-- Run with: lua tests/test_rex_lua.lua [path/to/embedded-scripts.json]

local pass_count = 0
local fail_count = 0

local function assert_eq(name, actual, expected)
  if actual == expected then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    io.stderr:write(string.format("FAIL: %s\n  expected: %s\n  actual:   %s\n", name, tostring(expected), tostring(actual)))
  end
end

local function assert_true(name, val)
  assert_eq(name, not not val, true)
end

local function assert_false(name, val)
  assert_eq(name, not not val, false)
end

local function assert_near(name, actual, expected, eps)
  eps = eps or 1e-6
  if type(actual) == "number" and math.abs(actual - expected) <= eps then
    pass_count = pass_count + 1
  else
    fail_count = fail_count + 1
    io.stderr:write(string.format("FAIL: %s\n  expected: ~%s\n  actual:   %s\n", name, tostring(expected), tostring(actual)))
  end
end

-- Build a controllable fake `rex` global.
local state
local function reset_rex(overrides)
  state = {
    bindings = {},
    actions = {},
    calls = {},
    queued = {},
    exec_result = { ok = true, stdout = "", timed_out = false },
    process_by_block = {},
    status_by_block = {},
    modes_by_block = {},
    writes = {},
    view = {
      session_id = "session:s1",
      label = "dev",
      active_window_id = "win:1",
      windows = {
        {
          window_id = "win:1",
          focused_block_id = "block:left",
          zoomed_block_id = nil,
          layers = {
            {
              layer_id = "layer:1",
              kind = "tiled",
              bounds = { 0, 0, 1, 1 },
              blocks = {
                { block_id = "block:left", label = "editor", creator_name = "com.superlogical.terminal" },
                { block_id = "block:top_right", label = "agent", creator_name = "com.superlogical.terminal" },
                { block_id = "block:bot_right", label = "runner", creator_name = "com.superlogical.terminal" },
              },
              layout = {
                rect = { 0, 0, 1, 1 },
                split = {
                  split_id = "split:h",
                  direction = "horizontal",
                  ratio = 0.5,
                  before = { block_id = "block:left", rect = { 0, 0, 0.5, 1 } },
                  after = {
                    rect = { 0.5, 0, 0.5, 1 },
                    split = {
                      split_id = "split:v",
                      direction = "vertical",
                      ratio = 0.5,
                      before = { block_id = "block:top_right", rect = { 0.5, 0, 0.5, 0.5 } },
                      after = { block_id = "block:bot_right", rect = { 0.5, 0.5, 0.5, 0.5 } },
                    },
                  },
                },
              },
            },
          },
        },
      },
    },
  }
  if overrides then
    for k, v in pairs(overrides) do
      state[k] = v
    end
  end

  _G.rex = {
    block_id = "block:left",
    args = {},
    bind = function(key, fn)
      state.bindings[key] = fn
    end,
    unbind = function() end,
    action = function(spec)
      state.actions[spec.name] = spec
    end,
    exec = function(cmd, opts)
      state.calls[#state.calls + 1] = { method = "exec", cmd = cmd, opts = opts }
      return state.exec_result
    end,
    call = function(method, params)
      state.calls[#state.calls + 1] = { method = method, params = params }
      return { ok = true }
    end,
    client = {
      queue = function(action, params)
        state.queued[#state.queued + 1] = { action = action, params = params }
      end,
    },
    block = {
      call = function(creator, method, params)
        local bid = params and params.block_id
        if creator == "com.superlogical.terminal" and method == "process" then
          return state.process_by_block[bid] or { foreground = { name = "zsh", pid = 100 }, ancestors = {} }
        elseif creator == "com.superlogical.terminal" and method == "program_status" then
          return state.status_by_block[bid] or { records = {} }
        elseif creator == "com.superlogical.terminal" and method == "modes" then
          return state.modes_by_block[bid] or { screen = "primary", modes = {} }
        elseif creator == "com.superlogical.terminal" and method == "write" then
          state.writes[#state.writes + 1] = params
          return { bytes_written = #(params.data or "") }
        end
        return nil, "unknown block method"
      end,
    },
    session = {
      view = function()
        return state.view
      end,
      focus_direction = function(params)
        state.calls[#state.calls + 1] = { method = "session.focus_direction", params = params }
        return { revision = 2 }
      end,
      focus_block = function(params)
        state.calls[#state.calls + 1] = { method = "session.focus_block", params = params }
        return { revision = 2 }
      end,
      swap_blocks = function(params)
        state.calls[#state.calls + 1] = { method = "session.swap_blocks", params = params }
        return { revision = 2 }
      end,
      resize_pane = function(params)
        state.calls[#state.calls + 1] = { method = "session.resize_pane", params = params }
        return { revision = 2 }
      end,
      zoom_block = function(params)
        state.calls[#state.calls + 1] = { method = "session.zoom_block", params = params }
        return { block_id = params.block_id, zoomed = params.zoom ~= false, revision = 2 }
      end,
    },
  }
end

local mod = dofile("rex/rex-hx.lua")

-- ---------------------------------------------------------------------------
-- 1. Process detection (Linux, macOS, NixOS .hx-wrapped, ancestors, ps)
-- ---------------------------------------------------------------------------
assert_true("detects hx by name", mod.is_helix_process({ name = "hx" }))
assert_true("detects NixOS .hx-wrapped", mod.is_helix_process({ name = ".hx-wrapped" }))
assert_true("detects helix by name", mod.is_helix_process({ name = "helix" }))
assert_true("detects hx via invoked_path", mod.is_helix_process({ name = "bin", invoked_path = "/usr/local/bin/hx" }))
assert_true("detects hx via argv0", mod.is_helix_process({ name = "bin", argv0 = "-hx" }))
assert_false("rejects zsh", mod.is_helix_process({ name = "zsh" }))
assert_false("rejects nvim", mod.is_helix_process({ name = "nvim" }))

assert_true(
  "detects helix in ancestors",
  mod.is_helix_pane_sync({
    foreground = { name = "sh", pid = 200 },
    ancestors = { { name = ".hx-wrapped", pid = 150 } },
  })
)

-- ---------------------------------------------------------------------------
-- 2. Keybinding passthrough vs Rex focus
-- ---------------------------------------------------------------------------
reset_rex()
state.process_by_block["block:left"] = { foreground = { name = ".hx-wrapped", pid = 42 } }
mod.setup({ move = true, resize = true, close = "alt+w" })

assert_true("ctrl+h bound", type(state.bindings["ctrl+h"]) == "function")
assert_true("ctrl+shift+l bound", type(state.bindings["ctrl+shift+l"]) == "function")
assert_true("ctrl+alt+l bound", type(state.bindings["ctrl+alt+l"]) == "function")
assert_true("alt+w bound", type(state.bindings["alt+w"]) == "function")
assert_true("rex_hx_focus action registered", state.actions["rex_hx_focus"] ~= nil)
assert_true("rex_hx_move action registered", state.actions["rex_hx_move"] ~= nil)
assert_true("rex_hx_resize action registered", state.actions["rex_hx_resize"] ~= nil)

-- When Helix is foreground, binding returns false to pass key to Helix.
local handled = state.bindings["ctrl+l"]({ session_id = "session:s1", block_id = "block:left" })
assert_eq("passthrough in helix returns false", handled, false)
assert_eq("no focus_direction called during passthrough", #state.calls, 0)

-- When shell is foreground, binding handles focus in Rex.
state.process_by_block["block:left"] = { foreground = { name = "zsh", pid = 99 } }
local handled_shell = state.bindings["ctrl+l"]({ session_id = "session:s1", block_id = "block:left" })
assert_eq("shell focus handled by rex", handled_shell, true)
assert_eq("focus_direction called", state.calls[1].method, "session.focus_direction")
assert_eq("focus direction right", state.calls[1].params.direction, "right")
assert_eq("focus wrap default true", state.calls[1].params.wrap, true)

-- Zoom guard blocks directional focus when zoomed
state.calls = {}
state.view.windows[1].zoomed_block_id = "block:left"
state.bindings["ctrl+l"]({ session_id = "session:s1", block_id = "block:left" })
assert_eq("zoom guard prevents focus_direction", #state.calls, 0)
state.view.windows[1].zoomed_block_id = nil

-- ps_fallback detects wrapped hx in foreground process group
reset_rex()
state.process_by_block["block:left"] = { foreground = { name = "my-wrapper", pid = 500 }, ancestors = {} }
state.exec_result = {
  ok = true,
  timed_out = false,
  stdout = "  500   500 S+   my-wrapper\n  501   500 S+   /usr/bin/hx\n",
}
mod.setup({ ps_fallback = true })
local ps_handled = state.bindings["ctrl+j"]({ session_id = "session:s1", block_id = "block:left" })
assert_eq("ps fallback returns true and queues send_key", ps_handled, true)
assert_eq("queued pane.send_key", #state.queued, 1)
assert_eq("queued key ctrl+j", state.queued[1].params.key, "ctrl+j")

-- ---------------------------------------------------------------------------
-- 3. Geometric neighbor swap & split divider resize
-- ---------------------------------------------------------------------------
reset_rex()
state.process_by_block["block:left"] = { foreground = { name = "zsh", pid = 99 } }
mod.setup({ move = true, resize = true, resize_amount = 10, close = "alt+w" })

-- Swap right from block:left picks block:top_right (or bot_right; both overlap & dist 0, first wins)
state.bindings["ctrl+shift+l"]({ session_id = "session:s1", block_id = "block:left" })
assert_eq("swap_blocks called", state.calls[1].method, "session.swap_blocks")
assert_eq("swap source", state.calls[1].params.block_id, "block:left")
assert_eq("swap neighbor", state.calls[1].params.other_block_id, "block:top_right")

-- Swap down from block:top_right picks block:bot_right
state.calls = {}
state.view.windows[1].focused_block_id = "block:top_right"
state.process_by_block["block:top_right"] = { foreground = { name = "zsh", pid = 99 } }
state.bindings["ctrl+shift+j"]({ session_id = "session:s1", block_id = "block:top_right" })
assert_eq("swap down neighbor", state.calls[1].params.other_block_id, "block:bot_right")

-- Resize down from block:top_right adjusts vertical split from 0.5 -> 0.6
state.calls = {}
state.bindings["ctrl+alt+j"]({ session_id = "session:s1", block_id = "block:top_right" })
assert_eq("resize_pane called", state.calls[1].method, "session.resize_pane")
assert_eq("resize direction vertical", state.calls[1].params.direction, "vertical")
assert_near("resize ratio 0.6", state.calls[1].params.ratio, 0.6)

-- Resize right from block:top_right finds outer horizontal split from 0.5 -> 0.6
state.calls = {}
state.bindings["ctrl+alt+l"]({ session_id = "session:s1", block_id = "block:top_right" })
assert_eq("resize outer horizontal", state.calls[1].params.direction, "horizontal")
assert_eq("resize before_block_id", state.calls[1].params.before_block_id, "block:left")
assert_eq("resize after_block_id", state.calls[1].params.after_block_id, "block:top_right")
assert_near("resize horizontal ratio 0.6", state.calls[1].params.ratio, 0.6)

-- Close pane in shell calls block.close
state.calls = {}
state.bindings["alt+w"]({ session_id = "session:s1", block_id = "block:top_right" })
assert_eq("close calls block.close", state.calls[1].method, "block.close")
assert_eq("close target", state.calls[1].params.block_id, "block:top_right")

-- ---------------------------------------------------------------------------
-- 4. Compile & execute every embedded Lua script from rex/core.scm
-- ---------------------------------------------------------------------------
local scripts_path = arg[1]
if scripts_path then
  -- Tiny JSON object parser sufficient for flat { "key": "escaped string", ... }
  local fh = assert(io.open(scripts_path, "r"))
  local raw = fh:read("*a")
  fh:close()

  local function unescape_json_str(s)
    local out = {}
    local i = 1
    while i <= #s do
      local c = s:sub(i, i)
      if c == "\\" then
        local n = s:sub(i + 1, i + 1)
        if n == "n" then out[#out + 1] = "\n"; i = i + 2
        elseif n == "r" then out[#out + 1] = "\r"; i = i + 2
        elseif n == "t" then out[#out + 1] = "\t"; i = i + 2
        elseif n == '"' then out[#out + 1] = '"'; i = i + 2
        elseif n == "\\" then out[#out + 1] = "\\"; i = i + 2
        else out[#out + 1] = n; i = i + 2 end
      else
        out[#out + 1] = c
        i = i + 1
      end
    end
    return table.concat(out)
  end

  local scripts = {}
  local pos = 1
  while true do
    local ks, ke, key = raw:find('"([%w_]+)"%s*:%s*"', pos)
    if not ks then break end
    local i = ke + 1
    local buf = {}
    while i <= #raw do
      local c = raw:sub(i, i)
      if c == "\\" then
        buf[#buf + 1] = raw:sub(i, i + 1)
        i = i + 2
      elseif c == '"' then
        break
      else
        buf[#buf + 1] = c
        i = i + 1
      end
    end
    scripts[key] = unescape_json_str(table.concat(buf))
    pos = i + 1
  end

  local expected_names = {
    "focus", "swap", "resize", "zoom", "close",
    "find_block", "write", "focus_block", "relay", "health",
  }
  for _, name in ipairs(expected_names) do
    local code = scripts[name]
    assert_true("embedded script present: " .. name, type(code) == "string" and #code > 0)
    local fn, lerr = load(code, "rex_" .. name)
    if not fn then
      fail_count = fail_count + 1
      io.stderr:write("FAIL: syntax error in embedded script " .. name .. ": " .. tostring(lerr) .. "\n")
    else
      pass_count = pass_count + 1
    end
  end

  -- Execute focus script
  reset_rex()
  rex.args = { direction = "right", wrap = true, prevent_zoom_exit = true }
  local fres = assert(load(scripts.focus))()
  assert_eq("embedded focus moved", fres.moved, true)
  assert_eq("embedded focus called focus_direction", state.calls[1].method, "session.focus_direction")

  -- Execute focus script when unfocused -> refuses handoff
  reset_rex()
  rex.block_id = "block:top_right"
  rex.args = { direction = "left", wrap = true, prevent_zoom_exit = true }
  local fres2 = assert(load(scripts.focus))()
  assert_eq("embedded focus unfocused rejected", fres2.moved, false)
  assert_eq("embedded focus unfocused reason", fres2.reason, "unfocused")

  -- Execute swap script
  reset_rex()
  rex.args = { direction = "right", prevent_zoom_exit = true }
  local sres = assert(load(scripts.swap))()
  assert_eq("embedded swap succeeded", sres.swapped, true)
  assert_eq("embedded swap target", sres.other_block_id, "block:top_right")

  -- Execute resize script
  reset_rex()
  rex.args = { direction = "right", amount = 10, prevent_zoom_exit = true }
  local rres = assert(load(scripts.resize))()
  assert_eq("embedded resize succeeded", rres.resized, true)
  assert_near("embedded resize ratio", rres.ratio, 0.6)

  -- Execute zoom script
  reset_rex()
  rex.args = { zoom = true }
  local zres = assert(load(scripts.zoom))()
  assert_eq("embedded zoom zoomed", zres.zoomed, true)

  -- Execute find_block script
  reset_rex()
  rex.args = { block_id = "", label = "runner" }
  local bres = assert(load(scripts.find_block))()
  assert_eq("embedded find_block found", bres.found, true)
  assert_eq("embedded find_block id", bres.block_id, "block:bot_right")

  -- Execute write script with bracketed paste + submit
  reset_rex()
  state.modes_by_block["block:bot_right"] = {
    screen = "primary",
    modes = { { name = "bracketed_paste", number = 2004, set = true } },
  }
  rex.args = { block_id = "block:bot_right", text = "line1\nline2", bracketed_paste = true, submit = true, focus = false }
  local wres = assert(load(scripts.write))()
  assert_eq("embedded write target", wres.block_id, "block:bot_right")
  assert_eq("embedded write wrapped in bracketed paste + CR", state.writes[1].data, "\27[200~line1\nline2\27[201~\r")

  -- Execute relay script: discovers agent via program_status, relativizes path, uses bracketed paste, focuses
  reset_rex()
  state.status_by_block["block:top_right"] = {
    records = { { app = "claude-code", effective_app = "claude-code", state = "idle" } },
  }
  state.process_by_block["block:top_right"] = {
    foreground = { name = "claude", pid = 777, cwd = "/work/proj" },
  }
  state.modes_by_block["block:top_right"] = {
    screen = "primary",
    modes = { { name = "bracketed_paste", number = 2004, set = true } },
  }
  rex.args = {
    file_path = "/work/proj/src/app.rs",
    fallback_path = "src/app.rs",
    start_line = 12,
    end_line = 18,
    code = "let x = 1;\nlet y = 2;",
    lang = "rust",
    focus = true,
    target = "",
  }
  local relres = assert(load(scripts.relay))()
  assert_eq("embedded relay ok", relres.ok, true)
  assert_eq("embedded relay app", relres.app, "claude-code")
  assert_eq("embedded relay ref", relres.ref, "src/app.rs:12-18")
  assert_true("embedded relay used bracketed paste", state.writes[1].data:sub(1, 6) == "\27[200~")
  assert_eq("embedded relay focused agent", state.calls[1].method, "session.focus_block")
  assert_eq("embedded relay focus block", state.calls[1].params.block_id, "block:top_right")

  -- Execute health script
  reset_rex()
  rex.args = {}
  local hres = assert(load(scripts.health))()
  assert_eq("embedded health self_found", hres.self_found, true)
  assert_eq("embedded health blocks", hres.blocks, 3)
end

print(string.format("Lua tests passed: %d failed: %d", pass_count, fail_count))
if fail_count > 0 then
  os.exit(1)
end
