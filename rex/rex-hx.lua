-- Companion Rex Lua module for rex-hx.
--
-- Load from ~/.config/rex/init.lua:
--   dofile("/absolute/path/to/rex-hx/rex/rex-hx.lua").setup()
--
-- Or add rex-hx/rex/?.lua to package.path and call:
--   require("rex-hx").setup()

local M = {}

local TERMINAL = "com.superlogical.terminal"

local DEFAULT_EDITOR_NAMES = {
  hx = true,
  [".hx-wrapped"] = true,
  helix = true,
  [".helix-wrapped"] = true,
  ["hx.exe"] = true,
  ["helix.exe"] = true,
}

local DIRECTIONS = { left = true, right = true, up = true, down = true }
local AXIS = { left = "horizontal", right = "horizontal", up = "vertical", down = "vertical" }
local STEP = { left = -1, right = 1, up = -1, down = 1 }

local function basename(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local trimmed = path:gsub("[/\\]+$", "")
  local base = trimmed:match("([^/\\]+)$") or trimmed
  return base:gsub("^%-+", "")
end

local function normalize_editor_names(names)
  if names == nil then
    return DEFAULT_EDITOR_NAMES
  end
  local set = {}
  if type(names) == "table" then
    for k, v in pairs(names) do
      if type(k) == "number" and type(v) == "string" then
        set[v] = true
      elseif type(k) == "string" and v then
        set[k] = true
      end
    end
  end
  return set
end

---Check whether a Rex process descriptor corresponds to Helix.
---@param proc table|nil
---@param editor_names table
---@return boolean
function M.is_helix_process(proc, editor_names)
  if type(proc) ~= "table" then
    return false
  end
  local names = editor_names or DEFAULT_EDITOR_NAMES
  local function matches(val)
    return val ~= nil and names[val] == true
  end
  return matches(proc.name)
    or matches(basename(proc.invoked_path))
    or matches(basename(proc.path))
    or matches(basename(proc.argv0))
end

local function helix_in_foreground_group(foreground, editor_names)
  if not foreground or not foreground.pid or not rex.exec then
    return false
  end

  local result = rex.exec(
    { "ps", "-A", "-o", "pid=", "-o", "pgid=", "-o", "state=", "-o", "comm=" },
    { timeout = 0.5 }
  )
  if not result or not result.ok or result.timed_out or type(result.stdout) ~= "string" then
    return false
  end

  local groups, editors = {}, {}
  for line in result.stdout:gmatch("[^\r\n]+") do
    local pid, group, state, command = line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(.+)$")
    if pid then
      group = tonumber(group)
      groups[tonumber(pid)] = group
      local name = basename(command:gsub("%s+$", ""))
      if not state:match("^[TXZtxz]") and M.is_helix_process({ name = name }, editor_names) then
        editors[group] = true
      end
    end
  end
  return editors[groups[foreground.pid]] == true
end

local function inspect_process(ctx)
  if not ctx or not ctx.block_id or ctx.block_id == "" then
    return nil
  end
  local params = { block_id = ctx.block_id }
  if ctx.session_id and ctx.session_id ~= "" then
    params.session_id = ctx.session_id
  end
  local proc, err = rex.block.call(TERMINAL, "process", params)
  if not proc or err then
    return nil
  end
  return proc
end

---Fast synchronous check for Helix in the pane's foreground process or ancestors.
---@param proc table|nil
---@param editor_names table
---@return boolean
function M.is_helix_pane_sync(proc, editor_names)
  if not proc then
    return false
  end
  if M.is_helix_process(proc.foreground, editor_names) then
    return true
  end
  for _, ancestor in ipairs(proc.ancestors or {}) do
    if M.is_helix_process(ancestor, editor_names) then
      return true
    end
  end
  return false
end

local function active_window(session_id)
  local params = {}
  if session_id and session_id ~= "" then
    params.session_id = session_id
  end
  local view, err = rex.session.view(params)
  if not view or err or not view.active_window_id then
    return nil
  end
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == view.active_window_id then
      return window
    end
  end
  return nil
end

local function source_focused(ctx)
  local window = active_window(ctx and ctx.session_id)
  return window ~= nil and window.focused_block_id == ctx.block_id
end

---Collect pane rectangles from the layer containing block_id.
---@param window table
---@param block_id string
---@return table|nil panes, table|nil src
function M.panes_of(window, block_id)
  for _, layer in ipairs(window.layers or {}) do
    if layer.layout and layer.state ~= "minimized" then
      local panes = {}
      local src = nil

      local function walk(node)
        if not node then
          return
        end
        if node.block_id then
          local x, y, w, h = node.rect[1], node.rect[2], node.rect[3], node.rect[4]
          local pane = {
            id = node.block_id,
            min_x = x,
            min_y = y,
            max_x = x + w,
            max_y = y + h,
          }
          panes[#panes + 1] = pane
          if pane.id == block_id then
            src = pane
          end
        elseif node.split then
          walk(node.split.before)
          walk(node.split.after)
        end
      end

      walk(layer.layout)
      if src then
        return panes, src
      end
    end
  end
  return nil, nil
end

---Find the nearest neighboring pane in the given direction.
---@param panes table
---@param src table
---@param direction string
---@return string|nil
function M.neighboring_pane(panes, src, direction)
  local best, best_overlaps, best_distance, best_gap

  for _, pane in ipairs(panes) do
    local empty = pane.max_x <= pane.min_x or pane.max_y <= pane.min_y
    if pane ~= src and not empty then
      local beyond, distance
      if direction == "left" then
        beyond = pane.max_x <= src.min_x + 1e-6
        distance = src.min_x - pane.max_x
      elseif direction == "right" then
        beyond = pane.min_x >= src.max_x - 1e-6
        distance = pane.min_x - src.max_x
      elseif direction == "up" then
        beyond = pane.max_y <= src.min_y + 1e-6
        distance = src.min_y - pane.max_y
      else
        beyond = pane.min_y >= src.max_y - 1e-6
        distance = pane.min_y - src.max_y
      end

      if beyond then
        local lo, hi, src_lo, src_hi
        if direction == "left" or direction == "right" then
          lo, hi, src_lo, src_hi = pane.min_y, pane.max_y, src.min_y, src.max_y
        else
          lo, hi, src_lo, src_hi = pane.min_x, pane.max_x, src.min_x, src.max_x
        end

        local overlaps = math.max(math.min(hi, src_hi) - math.max(lo, src_lo), 0) > 1e-6
        local gap = math.max(math.max(lo, src_lo) - math.min(hi, src_hi), 0)
        distance = math.max(distance, 0)

        local better
        if best == nil then
          better = true
        elseif overlaps ~= best_overlaps then
          better = overlaps
        elseif distance < best_distance - 1e-6 then
          better = true
        else
          better = math.abs(distance - best_distance) <= 1e-6 and gap < best_gap - 1e-6
        end

        if better then
          best = pane
          best_overlaps = overlaps
          best_distance = distance
          best_gap = gap
        end
      end
    end
  end

  return best and best.id or nil
end

local function first_block(node)
  if not node then
    return nil
  end
  if node.block_id then
    return node.block_id
  end
  if node.split then
    return first_block(node.split.before)
  end
  return nil
end

---Find the innermost enclosing split divider along axis for block_id.
---@param node table|nil
---@param block_id string
---@param axis string
---@param nearest table|nil
---@return table|nil
function M.find_divider(node, block_id, axis, nearest)
  if not node then
    return nil
  end
  if node.block_id then
    if node.block_id == block_id then
      return nearest
    end
    return nil
  end
  local split = node.split
  if not split then
    return nil
  end
  if split.direction == axis then
    nearest = split
  end
  local found = M.find_divider(split.before, block_id, axis, nearest)
  if found then
    return found
  end
  return M.find_divider(split.after, block_id, axis, nearest)
end

function M.focus_pane(ctx, direction, opts)
  if not DIRECTIONS[direction] then
    return false
  end
  opts = opts or {}
  local window = active_window(ctx and ctx.session_id)
  if not window then
    return false
  end
  if opts.prevent_zoom_exit ~= false and window.zoomed_block_id then
    return true
  end
  local params = { direction = direction, wrap = opts.wrap ~= false }
  if ctx and ctx.session_id and ctx.session_id ~= "" then
    params.session_id = ctx.session_id
  end
  rex.session.focus_direction(params)
  return true
end

function M.swap_pane(ctx, direction, opts)
  if not DIRECTIONS[direction] then
    return false
  end
  opts = opts or {}
  local window = active_window(ctx and ctx.session_id)
  if not window or (opts.prevent_zoom_exit ~= false and window.zoomed_block_id) then
    return true
  end
  local block_id = (ctx and ctx.block_id) or window.focused_block_id
  if not block_id then
    return true
  end
  local panes, src = M.panes_of(window, block_id)
  if not src then
    return true
  end
  local neighbor = M.neighboring_pane(panes, src, direction)
  if neighbor then
    local params = { block_id = src.id, other_block_id = neighbor }
    if ctx and ctx.session_id and ctx.session_id ~= "" then
      params.session_id = ctx.session_id
    end
    rex.session.swap_blocks(params)
  end
  return true
end

function M.resize_pane(ctx, direction, amount, opts)
  if not DIRECTIONS[direction] then
    return false
  end
  opts = opts or {}
  local step = amount or opts.resize_amount or 5
  local window = active_window(ctx and ctx.session_id)
  if not window or (opts.prevent_zoom_exit ~= false and window.zoomed_block_id) then
    return true
  end
  local block_id = (ctx and ctx.block_id) or window.focused_block_id
  if not block_id then
    return true
  end

  local split = nil
  for _, layer in ipairs(window.layers or {}) do
    if not split and layer.layout and layer.state ~= "minimized" then
      split = M.find_divider(layer.layout, block_id, AXIS[direction], nil)
    end
  end
  if not split then
    return true
  end

  local min_ratio = 0.05
  local ratio = split.ratio + STEP[direction] * step / 100
  ratio = math.min(ratio, 1 - min_ratio)
  ratio = math.max(ratio, min_ratio)

  local params = {
    direction = split.direction,
    before_block_id = first_block(split.before),
    after_block_id = first_block(split.after),
    ratio = ratio,
  }
  if ctx and ctx.session_id and ctx.session_id ~= "" then
    params.session_id = ctx.session_id
  end
  rex.session.resize_pane(params)
  return true
end

function M.close_pane(ctx)
  if not ctx or not ctx.block_id or ctx.block_id == "" then
    return false
  end
  rex.call("block.close", {
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  })
  return true
end

local function make_key_handler(key, editor_names, ps_fallback, on_rex)
  return function(ctx)
    local proc = inspect_process(ctx)
    if M.is_helix_pane_sync(proc, editor_names) then
      return false
    end
    if ps_fallback and proc and helix_in_foreground_group(proc.foreground, editor_names) then
      if source_focused(ctx) then
        rex.client.queue("pane.send_key", { key = key })
      end
      return true
    end
    return on_rex(ctx)
  end
end

---Configure Rex keybindings and server actions for rex-hx.
---@param opts? table
---  - focus?: boolean|table (default true) bind focus keys (`true` = ctrl+h/j/k/l, or `{ left, down, up, right }`)
---  - focus_left/down/up/right?: string (default "ctrl+h/j/k/l")
---  - wrap?: boolean (default true) wrap around Rex panes at layout edges
---  - prevent_zoom_exit?: boolean (default true) don't exit zoom on nav/move/resize
---  - move?: boolean|table (default false) bind swap/move keys (`true` = ctrl+shift+h/j/k/l, or `{ left, down, up, right }`)
---  - move_left/down/up/right?: string
---  - resize?: boolean|table (default false) bind resize keys (`true` = ctrl+alt+h/j/k/l, or `{ left, down, up, right }`)
---  - resize_left/down/up/right?: string
---  - resize_amount?: number (default 5, percentage of split)
---  - close?: string|false (default false; e.g. "alt+w" or "cmd+w")
---  - editor_names?: table additional/override executable names to treat as Helix
---  - ps_fallback?: boolean (default false) fall back to `ps` process-group check for non-exec wrappers
---  - detect_process_group?: boolean alias for `ps_fallback`
function M.setup(opts)
  opts = opts or {}

  local editor_names = normalize_editor_names(opts.editor_names)
  local ps_fallback = opts.ps_fallback == true or opts.detect_process_group == true
  local wrap = opts.wrap ~= false
  local prevent_zoom_exit = opts.prevent_zoom_exit ~= false
  local resize_amount = opts.resize_amount or 5

  local nav_opts = {
    wrap = wrap,
    prevent_zoom_exit = prevent_zoom_exit,
    resize_amount = resize_amount,
  }

  if opts.focus ~= false then
    local focus_tbl = type(opts.focus) == "table" and opts.focus
      or (type(opts.mappings) == "table" and opts.mappings)
      or {}
    local focus_keys = {
      left = opts.focus_left or focus_tbl.left or "ctrl+h",
      down = opts.focus_down or focus_tbl.down or "ctrl+j",
      up = opts.focus_up or focus_tbl.up or "ctrl+k",
      right = opts.focus_right or focus_tbl.right or "ctrl+l",
    }
    for dir, key in pairs(focus_keys) do
      if key then
        local direction = dir
        rex.bind(
          key,
          make_key_handler(key, editor_names, ps_fallback, function(ctx)
            return M.focus_pane(ctx, direction, nav_opts)
          end)
        )
      end
    end
  end

  local move_tbl = type(opts.move) == "table" and opts.move or nil
  local enable_move = opts.move == true
    or move_tbl ~= nil
    or opts.move_left ~= nil
    or opts.move_down ~= nil
    or opts.move_up ~= nil
    or opts.move_right ~= nil
  if enable_move and opts.move ~= false then
    local mt = move_tbl or {}
    local move_keys = {
      left = opts.move_left or mt.left or "ctrl+shift+h",
      down = opts.move_down or mt.down or "ctrl+shift+j",
      up = opts.move_up or mt.up or "ctrl+shift+k",
      right = opts.move_right or mt.right or "ctrl+shift+l",
    }
    for dir, key in pairs(move_keys) do
      if key then
        local direction = dir
        rex.bind(
          key,
          make_key_handler(key, editor_names, ps_fallback, function(ctx)
            return M.swap_pane(ctx, direction, nav_opts)
          end)
        )
      end
    end
  end

  local resize_tbl = type(opts.resize) == "table" and opts.resize or nil
  local enable_resize = opts.resize == true
    or resize_tbl ~= nil
    or opts.resize_left ~= nil
    or opts.resize_down ~= nil
    or opts.resize_up ~= nil
    or opts.resize_right ~= nil
  if enable_resize and opts.resize ~= false then
    local rt = resize_tbl or {}
    local resize_keys = {
      left = opts.resize_left or rt.left or "ctrl+alt+h",
      down = opts.resize_down or rt.down or "ctrl+alt+j",
      up = opts.resize_up or rt.up or "ctrl+alt+k",
      right = opts.resize_right or rt.right or "ctrl+alt+l",
    }
    for dir, key in pairs(resize_keys) do
      if key then
        local direction = dir
        rex.bind(
          key,
          make_key_handler(key, editor_names, ps_fallback, function(ctx)
            return M.resize_pane(ctx, direction, resize_amount, nav_opts)
          end)
        )
      end
    end
  end

  if type(opts.close) == "string" and opts.close ~= "" then
    rex.bind(
      opts.close,
      make_key_handler(opts.close, editor_names, ps_fallback, function(ctx)
        return M.close_pane(ctx)
      end)
    )
  end

  rex.action({
    name = "rex_hx_focus",
    title = "Focus neighboring Rex pane (rex-hx)",
    category = "Navigation",
    args = { direction = "string", wrap = "boolean?" },
    run = function(ctx, args)
      M.focus_pane(ctx, args.direction, {
        wrap = args.wrap == nil and wrap or args.wrap,
        prevent_zoom_exit = prevent_zoom_exit,
      })
    end,
  })

  rex.action({
    name = "rex_hx_move",
    title = "Swap with neighboring Rex pane (rex-hx)",
    category = "Navigation",
    args = { direction = "string" },
    run = function(ctx, args)
      M.swap_pane(ctx, args.direction, nav_opts)
    end,
  })

  rex.action({
    name = "rex_hx_resize",
    title = "Resize Rex pane (rex-hx)",
    category = "Navigation",
    args = { direction = "string", amount = "number?" },
    run = function(ctx, args)
      M.resize_pane(ctx, args.direction, args.amount or resize_amount, nav_opts)
    end,
  })
end

return M
