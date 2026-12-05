(require-builtin steel/process)

(provide
 ;; Configuration
 rex-configure!
 rex-config-get
 rex-config-reset!
 rex-set-cmd!
 rex-set-wrap!
 rex-set-prevent-zoom-exit!
 rex-set-resize-amount!
 rex-set-timeout!
 rex-set-runner-split!
 rex-set-runner-ratio!
 rex-set-runner-label!
 rex-set-relay-target!
 ;; Environment & CLI
 rex-env
 rex-block-id
 rex-session-id
 in-rex?
 rex-executable
 rex-run-cli
 rex-do-lua
 ;; Pure path/reference helpers
 rex-relative-path
 rex-format-ref
 rex-format-selection-ref
 ;; Navigation/layout operations (pure orchestration)
 rex-focus-direction!
 rex-swap-direction!
 rex-resize-direction!
 rex-zoom-toggle!
 rex-close-block!
 rex-split-pane!
 rex-run-command-pane!
 rex-navigator-focus-step
 rex-navigator-swap-step
 ;; Runner operations (pure orchestration)
 rex-runner-block-id
 rex-runner-open-impl
 rex-runner-send-impl
 rex-runner-focus-impl
 rex-runner-clear-impl
 rex-runner-kill-impl
 rex-runner-detach-impl
 rex-runner-attach-impl
 ;; Relay operations (pure orchestration)
 rex-relay-send-impl
 ;; Health
 rex-health-check-impl
 ;; Test hooks & scripts
 rex-set-env-reader!
 rex-set-process-runner!
 rex-reset-test-hooks!
 REX-FOCUS-LUA
 REX-SWAP-LUA
 REX-RESIZE-LUA
 REX-ZOOM-LUA
 REX-CLOSE-LUA
 REX-FIND-BLOCK-LUA
 REX-WRITE-LUA
 REX-FOCUS-BLOCK-LUA
 REX-RELAY-LUA
 REX-HEALTH-LUA)

;; ---------------------------------------------------------------------------
;; Configuration state
;; ---------------------------------------------------------------------------

(define (default-config)
  (hash 'rex-cmd #f
        'wrap #t
        'prevent-zoom-exit #t
        'resize-amount 5
        'timeout "2s"
        'runner-split "below"
        'runner-ratio 25
        'runner-label "runner"
        'relay-target #f))

(define *config* (default-config))
(define *runner-block-id* #f)

(define (rex-config-reset!)
  (set! *config* (default-config))
  (set! *runner-block-id* #f))

(define (rex-config-get key)
  (hash-try-get *config* key))

(define (config-set! key val)
  (set! *config* (hash-insert *config* key val)))

;;@doc
;; Update one or more rex-hx configuration options from a hash table.
;; Supported keys: 'rex-cmd, 'wrap, 'prevent-zoom-exit, 'resize-amount,
;; 'timeout, 'runner-split, 'runner-ratio, 'runner-label, 'relay-target.
(define (rex-configure! opts)
  (when (hash? opts)
    (for-each (lambda (k)
                (config-set! k (hash-get opts k)))
              (hash-keys->list opts))))

;;@doc
;; Override the Rex CLI executable path (or #f for automatic discovery).
(define (rex-set-cmd! cmd) (config-set! 'rex-cmd cmd))

;;@doc
;; Enable or disable wrapping around Rex panes at layout edges.
(define (rex-set-wrap! enabled) (config-set! 'wrap (if enabled #t #f)))

;;@doc
;; Prevent directional navigation/swap/resize from exiting Rex pane zoom.
(define (rex-set-prevent-zoom-exit! enabled)
  (config-set! 'prevent-zoom-exit (if enabled #t #f)))

;;@doc
;; Set the percentage step used when resizing Rex panes (default: 5).
(define (rex-set-resize-amount! pct) (config-set! 'resize-amount pct))

;;@doc
;; Set the Rex CLI timeout duration string (default: "2s").
(define (rex-set-timeout! dur) (config-set! 'timeout dur))

;;@doc
;; Set default split direction for the runner pane ("below", "right", "left", "above").
(define (rex-set-runner-split! dir) (config-set! 'runner-split dir))

;;@doc
;; Set default split size percentage for the runner pane (1-99, default: 25).
(define (rex-set-runner-ratio! pct) (config-set! 'runner-ratio pct))

;;@doc
;; Set default Rex block label for the runner pane (default: "runner").
(define (rex-set-runner-label! label) (config-set! 'runner-label label))

;;@doc
;; Set an explicit target block ID or label for rex-relay commands (#f = auto-detect).
(define (rex-set-relay-target! target) (config-set! 'relay-target target))

;; ---------------------------------------------------------------------------
;; Environment & process execution (injectable for tests)
;; ---------------------------------------------------------------------------

(define (default-env-reader name)
  (let ([res (maybe-get-env-var name)])
    (if (Ok? res)
        (let ([val (Ok->value res)])
          (if (and (string? val) (> (string-length val) 0))
              val
              #f))
        #f)))

(define (default-process-runner exe args stdin-str)
  (let* ([base (command exe args)]
         [cmd (if stdin-str
                  (~> base (with-stdin-piped) (with-stdout-piped) (with-stderr-piped))
                  (~> base (with-stdout-piped) (with-stderr-piped)))]
         [spawned (spawn-process cmd)])
    (if (Err? spawned)
        (hash 'code -1 'stdout "" 'stderr (to-string (Err->value spawned)))
        (let ([child (Ok->value spawned)])
          (when stdin-str
            (let ([in-port (child-stdin child)])
              (write-string stdin-str in-port)
              (close-output-port in-port)))
          (let* ([out (read-port-to-string (child-stdout child))]
                 [err (read-port-to-string (child-stderr child))]
                 [status-res (wait child)]
                 [code (if (Ok? status-res) (Ok->value status-res) -1)])
            (hash 'code code 'stdout out 'stderr err))))))

(define *env-reader* default-env-reader)
(define *process-runner* default-process-runner)

(define (rex-set-env-reader! reader) (set! *env-reader* reader))
(define (rex-set-process-runner! runner) (set! *process-runner* runner))

(define (rex-reset-test-hooks!)
  (set! *env-reader* default-env-reader)
  (set! *process-runner* default-process-runner))

(define (rex-env name)
  (*env-reader* name))

(define (rex-block-id)
  (rex-env "REX_BLOCK"))

(define (rex-session-id)
  (rex-env "REX_SESSION"))

(define (in-rex?)
  (if (rex-block-id) #t #f))

;; Resolve Rex CLI executable: explicit config -> $REX_BIN_DIR/rex -> PATH -> "rex".
(define (rex-executable)
  (let ([explicit (rex-config-get 'rex-cmd)])
    (cond
      [(and (string? explicit) (> (string-length explicit) 0)) explicit]
      [(rex-env "REX_BIN_DIR")
       =>
       (lambda (dir)
         (string-append (trim-end-matches dir "/") "/rex"))]
      [else
       (let ([found (with-handler (lambda (_) #f) (which "rex"))])
         (if (and (string? found) (> (string-length found) 0))
             found
             "rex"))])))

(define (base-cli-flags)
  (list "--autostart=false"
        "--timeout"
        (or (rex-config-get 'timeout) "2s")))

(define (scope-flags)
  (let ([sid (rex-session-id)]
        [bid (rex-block-id)])
    (append
     (if sid (list "-s" sid) '())
     (if bid (list "-b" bid) '()))))

(define (parse-json-safe text)
  (let ([trimmed (trim text)])
    (if (= (string-length trimmed) 0)
        #f
        (with-handler (lambda (_) #f)
                      (string->jsexpr trimmed)))))

(define (rex-run-cli subcommand-args [stdin-str #f])
  (let* ([exe (rex-executable)]
         [full-args (append (base-cli-flags) subcommand-args)]
         [res (*process-runner* exe full-args stdin-str)]
         [code (hash-try-get res 'code)]
         [stdout (or (hash-try-get res 'stdout) "")]
         [stderr (or (hash-try-get res 'stderr) "")])
    (if (equal? code 0)
        (hash 'ok #t
              'stdout stdout
              'stderr stderr
              'data (parse-json-safe stdout))
        (let ([msg (let ([e (trim stderr)])
                     (if (> (string-length e) 0)
                         e
                         (let ([o (trim stdout)])
                           (if (> (string-length o) 0)
                               o
                               (string-append "rex exited with status " (to-string code))))))])
          (hash 'ok #f 'error msg 'stdout stdout 'stderr stderr 'code code)))))

(define (rex-do-lua script args-hash)
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (let* ([args (append (list "do")
                           (scope-flags)
                           (list "-e" script "--args" "-" "--json"))]
             [payload (value->jsexpr-string (or args-hash (hash)))])
        (rex-run-cli args payload))))

;; ---------------------------------------------------------------------------
;; Embedded Rex Lua scripts (all data passed via JSON stdin into rex.args)
;; ---------------------------------------------------------------------------

(define REX-FOCUS-LUA
  "if not rex.block_id or rex.block_id == '' then error('missing source block', 0) end
local view, err = rex.session.view({})
if not view or err then error(err or 'session.view failed', 0) end
if not view.active_window_id then return { moved = false } end
for _, win in ipairs(view.windows or {}) do
  if win.window_id == view.active_window_id then
    if win.focused_block_id ~= rex.block_id then return { moved = false, reason = 'unfocused' } end
    if rex.args.prevent_zoom_exit and win.zoomed_block_id then return { moved = false, reason = 'zoomed' } end
    local res, ferr = rex.session.focus_direction({ direction = rex.args.direction, wrap = rex.args.wrap == true })
    if not res or ferr then error(ferr or 'focus_direction failed', 0) end
    return { moved = true }
  end
end
return { moved = false }")

(define REX-SWAP-LUA
  "if not rex.block_id or rex.block_id == '' then error('missing source block', 0) end
local view, err = rex.session.view({})
if not view or err then error(err or 'session.view failed', 0) end
if not view.active_window_id then return { swapped = false } end
local active = nil
for _, win in ipairs(view.windows or {}) do
  if win.window_id == view.active_window_id then active = win; break end
end
if not active or active.focused_block_id ~= rex.block_id then return { swapped = false, reason = 'unfocused' } end
if rex.args.prevent_zoom_exit and active.zoomed_block_id then return { swapped = false, reason = 'zoomed' } end
local panes, src = nil, nil
for _, layer in ipairs(active.layers or {}) do
  if layer.layout and layer.state ~= 'minimized' then
    local acc, found = {}, nil
    local function walk(node)
      if not node then return end
      if node.block_id then
        local x, y, w, h = node.rect[1], node.rect[2], node.rect[3], node.rect[4]
        local p = { id = node.block_id, min_x = x, min_y = y, max_x = x + w, max_y = y + h }
        acc[#acc + 1] = p
        if p.id == rex.block_id then found = p end
      elseif node.split then
        walk(node.split.before)
        walk(node.split.after)
      end
    end
    walk(layer.layout)
    if found then panes, src = acc, found; break end
  end
end
if not src then return { swapped = false } end
local dir = rex.args.direction
local best, best_ov, best_dist, best_gap
for _, p in ipairs(panes) do
  local empty = p.max_x <= p.min_x or p.max_y <= p.min_y
  if p ~= src and not empty then
    local beyond, dist
    if dir == 'left' then beyond = p.max_x <= src.min_x + 1e-6; dist = src.min_x - p.max_x
    elseif dir == 'right' then beyond = p.min_x >= src.max_x - 1e-6; dist = p.min_x - src.max_x
    elseif dir == 'up' then beyond = p.max_y <= src.min_y + 1e-6; dist = src.min_y - p.max_y
    else beyond = p.min_y >= src.max_y - 1e-6; dist = p.min_y - src.max_y end
    if beyond then
      local lo, hi, slo, shi
      if dir == 'left' or dir == 'right' then lo, hi, slo, shi = p.min_y, p.max_y, src.min_y, src.max_y
      else lo, hi, slo, shi = p.min_x, p.max_x, src.min_x, src.max_x end
      local ov = math.max(math.min(hi, shi) - math.max(lo, slo), 0) > 1e-6
      local gap = math.max(math.max(lo, slo) - math.min(hi, shi), 0)
      dist = math.max(dist, 0)
      local better = (best == nil) or (ov ~= best_ov and ov) or (ov == best_ov and (dist < best_dist - 1e-6 or (math.abs(dist - best_dist) <= 1e-6 and gap < best_gap - 1e-6)))
      if better then best, best_ov, best_dist, best_gap = p, ov, dist, gap end
    end
  end
end
if not best then return { swapped = false, reason = 'no_neighbor' } end
local res, serr = rex.session.swap_blocks({ block_id = src.id, other_block_id = best.id })
if not res or serr then error(serr or 'swap_blocks failed', 0) end
return { swapped = true, other_block_id = best.id }")

(define REX-RESIZE-LUA
  "if not rex.block_id or rex.block_id == '' then error('missing source block', 0) end
local view, err = rex.session.view({})
if not view or err then error(err or 'session.view failed', 0) end
if not view.active_window_id then return { resized = false } end
local active = nil
for _, win in ipairs(view.windows or {}) do
  if win.window_id == view.active_window_id then active = win; break end
end
if not active or active.focused_block_id ~= rex.block_id then return { resized = false, reason = 'unfocused' } end
if rex.args.prevent_zoom_exit and active.zoomed_block_id then return { resized = false, reason = 'zoomed' } end
local axis_map = { left = 'horizontal', right = 'horizontal', up = 'vertical', down = 'vertical' }
local step_map = { left = -1, right = 1, up = -1, down = 1 }
local dir = rex.args.direction
local axis = axis_map[dir]
local step = step_map[dir]
if not axis then error('invalid direction: ' .. tostring(dir), 0) end
local function first_block(node)
  if not node then return nil end
  if node.block_id then return node.block_id end
  if node.split then return first_block(node.split.before) end
end
local function divider(node, bid, target_axis, nearest)
  if not node then return nil end
  if node.block_id then
    if node.block_id == bid then return nearest end
    return nil
  end
  if not node.split then return nil end
  if node.split.direction == target_axis then nearest = node.split end
  return divider(node.split.before, bid, target_axis, nearest) or divider(node.split.after, bid, target_axis, nearest)
end
local split = nil
for _, layer in ipairs(active.layers or {}) do
  if not split and layer.layout and layer.state ~= 'minimized' then
    split = divider(layer.layout, rex.block_id, axis, nil)
  end
end
if not split then return { resized = false, reason = 'no_split' } end
local amount = tonumber(rex.args.amount) or 5
local ratio = math.max(0.05, math.min(0.95, split.ratio + step * amount / 100))
local res, rerr = rex.session.resize_pane({
  direction = split.direction,
  before_block_id = first_block(split.before),
  after_block_id = first_block(split.after),
  ratio = ratio,
})
if not res or rerr then error(rerr or 'resize_pane failed', 0) end
return { resized = true, ratio = ratio }")

(define REX-ZOOM-LUA
  "if not rex.block_id or rex.block_id == '' then error('missing source block', 0) end
local params = { block_id = rex.block_id }
if rex.args.zoom ~= nil then params.zoom = rex.args.zoom end
local res, err = rex.session.zoom_block(params)
if not res or err then error(err or 'zoom_block failed', 0) end
return { zoomed = res.zoomed, block_id = res.block_id }")

(define REX-CLOSE-LUA
  "local target = rex.args.block_id or rex.block_id
if not target or target == '' then error('missing block_id', 0) end
local view, verr = rex.session.view({})
if not view or verr then error(verr or 'session.view failed', 0) end
local _, err = rex.call('block.close', { session_id = view.session_id, block_id = target })
if err then error(err, 0) end
return { closed = true, block_id = target }")

(define REX-FIND-BLOCK-LUA
  "local view, err = rex.session.view({})
if not view or err then error(err or 'session.view failed', 0) end
local want_id = rex.args.block_id
local want_label = rex.args.label
local by_label = nil
for _, win in ipairs(view.windows or {}) do
  for _, layer in ipairs(win.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      if b.block_id ~= rex.block_id then
        if want_id and want_id ~= '' and (b.block_id == want_id or b.block_id:sub(-#want_id) == want_id) then
          return { found = true, block_id = b.block_id, label = b.label or '' }
        end
        if want_label and want_label ~= '' and b.label == want_label and not by_label then
          by_label = b
        end
      end
    end
  end
end
if by_label then
  return { found = true, block_id = by_label.block_id, label = by_label.label or '' }
end
return { found = false }")

(define REX-WRITE-LUA
  "local target = rex.args.block_id
if not target or target == '' then error('missing target block_id', 0) end
local view, verr = rex.session.view({})
if not view or verr then error(verr or 'session.view failed', 0) end
local text = rex.args.text or ''
if rex.args.bracketed_paste and text:find('\\n', 1, true) then
  local modes = rex.block.call('com.superlogical.terminal', 'modes', { session_id = view.session_id, block_id = target })
  local bp = false
  if modes and modes.modes then
    for _, m in ipairs(modes.modes) do
      if (m.number == 2004 or m.name == 'bracketed_paste') and m.set then bp = true; break end
    end
  end
  if bp then text = '\\27[200~' .. text .. '\\27[201~' end
end
if rex.args.submit then text = text .. '\\r' end
local res, werr = rex.block.call('com.superlogical.terminal', 'write', { session_id = view.session_id, block_id = target, data = text })
if not res or werr then error(werr or 'terminal.write failed', 0) end
if rex.args.focus then
  rex.session.focus_block({ session_id = view.session_id, block_id = target })
end
return { written = res.bytes_written or #text, block_id = target }")

(define REX-FOCUS-BLOCK-LUA
  "local target = rex.args.block_id
if not target or target == '' then error('missing target block_id', 0) end
local view, verr = rex.session.view({})
if not view or verr then error(verr or 'session.view failed', 0) end
local res, ferr = rex.session.focus_block({ session_id = view.session_id, block_id = target })
if not res or ferr then error(ferr or 'focus_block failed', 0) end
return { focused = true, block_id = target }")

(define REX-RELAY-LUA
  "local view, verr = rex.session.view({})
if not view or verr then error(verr or 'session.view failed', 0) end
local AGENT_PROCS = { claude = true, codex = true, pi = true, opencode = true, amp = true, aider = true, goose = true, gemini = true }
local function find_target()
  local explicit = rex.args.target
  local same_win, other_win = {}, {}
  for _, win in ipairs(view.windows or {}) do
    local is_active = (win.window_id == view.active_window_id)
    for _, layer in ipairs(win.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id ~= rex.block_id and b.creator_name == 'com.superlogical.terminal' then
          if explicit and explicit ~= '' then
            if b.block_id == explicit or b.label == explicit or b.block_id:sub(-#explicit) == explicit then
              return { block_id = b.block_id, label = b.label or '', app = b.label or explicit }
            end
          else
            local status = rex.block.call('com.superlogical.terminal', 'program_status', { session_id = view.session_id, block_id = b.block_id })
            local app = nil
            if status and status.records and #status.records > 0 then
              local rec = status.records[1]
              app = rec.effective_app or rec.app or 'agent'
            else
              local proc = rex.block.call('com.superlogical.terminal', 'process', { session_id = view.session_id, block_id = b.block_id })
              if proc and proc.foreground and AGENT_PROCS[proc.foreground.name] then
                app = proc.foreground.name
              end
            end
            if app then
              local entry = { block_id = b.block_id, label = b.label or '', app = app }
              if is_active then same_win[#same_win + 1] = entry else other_win[#other_win + 1] = entry end
            end
          end
        end
      end
    end
  end
  if #same_win > 0 then return same_win[1] end
  if #other_win > 0 then return other_win[1] end
  return nil
end
local target = find_target()
if not target then error('no coding agent pane found in Rex session', 0) end
local display_path = rex.args.fallback_path or rex.args.file_path or ''
if rex.args.file_path and rex.args.file_path ~= '' then
  local proc = rex.block.call('com.superlogical.terminal', 'process', { session_id = view.session_id, block_id = target.block_id })
  local cwd = proc and proc.foreground and proc.foreground.cwd
  if cwd and cwd ~= '' then
    local prefix = cwd:gsub('/+$', '') .. '/'
    if rex.args.file_path:sub(1, #prefix) == prefix then
      display_path = rex.args.file_path:sub(#prefix + 1)
    end
  end
end
local ref = display_path
if rex.args.start_line and rex.args.end_line then
  if rex.args.start_line == rex.args.end_line then
    ref = display_path .. ':' .. tostring(rex.args.start_line)
  else
    ref = display_path .. ':' .. tostring(rex.args.start_line) .. '-' .. tostring(rex.args.end_line)
  end
elseif rex.args.start_line then
  ref = display_path .. ':' .. tostring(rex.args.start_line)
end
local payload = ref
if rex.args.code and rex.args.code ~= '' then
  local lang = rex.args.lang or ''
  payload = ref .. '\\n```' .. lang .. '\\n' .. rex.args.code .. '\\n```\\n'
else
  payload = ref .. ' '
end
local modes = rex.block.call('com.superlogical.terminal', 'modes', { session_id = view.session_id, block_id = target.block_id })
local bp = false
if modes and modes.modes then
  for _, m in ipairs(modes.modes) do
    if (m.number == 2004 or m.name == 'bracketed_paste') and m.set then bp = true; break end
  end
end
local data = payload
if bp and payload:find('\\n', 1, true) then
  data = '\\27[200~' .. payload .. '\\27[201~'
end
local wres, werr = rex.block.call('com.superlogical.terminal', 'write', { session_id = view.session_id, block_id = target.block_id, data = data })
if not wres or werr then error(werr or 'terminal.write failed', 0) end
if rex.args.focus then
  rex.session.focus_block({ session_id = view.session_id, block_id = target.block_id })
end
return { ok = true, block_id = target.block_id, app = target.app, label = target.label, ref = ref }")

(define REX-HEALTH-LUA
  "local view, err = rex.session.view({})
if not view or err then error(err or 'session.view failed', 0) end
local found_self = false
local block_count = 0
for _, win in ipairs(view.windows or {}) do
  for _, layer in ipairs(win.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      block_count = block_count + 1
      if b.block_id == rex.block_id then found_self = true end
    end
  end
end
return { session_id = view.session_id, label = view.label or '', windows = #(view.windows or {}), blocks = block_count, self_found = found_self }")

;; ---------------------------------------------------------------------------
;; Pure path & reference formatting helpers
;; ---------------------------------------------------------------------------

(define (rex-relative-path file-path cwd)
  (cond
    [(or (not (string? file-path)) (= (string-length file-path) 0)) ""]
    [(or (not (string? cwd)) (= (string-length cwd) 0)) file-path]
    [else
     (let ([prefix (string-append (trim-end-matches cwd "/") "/")])
       (if (starts-with? file-path prefix)
           (trim-start-matches file-path prefix)
           file-path))]))

(define (rex-format-ref path start-line [end-line #f])
  (cond
    [(not start-line) path]
    [(or (not end-line) (equal? start-line end-line))
     (string-append path ":" (to-string start-line))]
    [else
     (string-append path ":" (to-string start-line) "-" (to-string end-line))]))

(define (rex-format-selection-ref path start-line end-line code [lang ""])
  (string-append (rex-format-ref path start-line end-line)
                 "\n```"
                 (or lang "")
                 "\n"
                 code
                 "\n```"))

;; ---------------------------------------------------------------------------
;; Navigation & layout operations
;; ---------------------------------------------------------------------------

(define (rex-focus-direction! dir)
  (rex-do-lua REX-FOCUS-LUA
              (hash "direction" dir
                    "wrap" (if (rex-config-get 'wrap) #t #f)
                    "prevent_zoom_exit" (if (rex-config-get 'prevent-zoom-exit) #t #f))))

(define (rex-swap-direction! dir)
  (rex-do-lua REX-SWAP-LUA
              (hash "direction" dir
                    "prevent_zoom_exit" (if (rex-config-get 'prevent-zoom-exit) #t #f))))

(define (rex-resize-direction! dir [amount #f])
  (let* ([parsed (cond
                   [(number? amount) amount]
                   [(string? amount) (string->number (trim amount))]
                   [else #f])]
         [pct (or parsed (rex-config-get 'resize-amount) 5)])
    (rex-do-lua REX-RESIZE-LUA
                (hash "direction" dir
                      "amount" pct
                      "prevent_zoom_exit" (if (rex-config-get 'prevent-zoom-exit) #t #f)))))

(define (rex-zoom-toggle! [zoom-state 'toggle])
  (let ([args (if (boolean? zoom-state) (hash "zoom" zoom-state) (hash))])
    (rex-do-lua REX-ZOOM-LUA args)))

(define (rex-close-block! [target-block-id #f])
  (let ([args (if target-block-id (hash "block_id" target-block-id) (hash))])
    (rex-do-lua REX-CLOSE-LUA args)))

(define (rex-split-pane! dir [cwd #f] [ratio 50] [label #f] [focus #t] [command-args '()])
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (let ([args (append (list "split")
                          (scope-flags)
                          (list (string-append "--split=" dir)
                                "--ratio" (to-string ratio)
                                (if focus "--focus=true" "--focus=false")
                                "--json")
                          (if (and (string? cwd) (> (string-length cwd) 0))
                              (list "-c" cwd)
                              '())
                          (if (and (string? label) (> (string-length label) 0))
                              (list "--label" label)
                              '())
                          (if (and (list? command-args) (not (null? command-args)))
                              (cons "--" command-args)
                              '()))])
        (rex-run-cli args))))

(define (rex-run-command-pane! command-args [cwd #f] [dir "below"] [ratio 30] [label #f] [focus #t])
  (rex-split-pane! dir cwd ratio label focus command-args))

;; Pure navigator step helpers (testable with mock editor callbacks)
(define (rex-navigator-focus-step get-focus jump-fn dir)
  (let ([before (get-focus)])
    (jump-fn)
    (let ([after (get-focus)])
      (if (not (equal? before after))
          (hash 'ok #t 'handled 'helix)
          (if (in-rex?)
              (let ([res (rex-focus-direction! dir)])
                (hash-insert res 'handled 'rex))
              (hash 'ok #t 'handled 'edge))))))

(define (rex-navigator-swap-step get-rect swap-fn dir)
  (let ([before (get-rect)])
    (swap-fn)
    (let ([after (get-rect)])
      (if (not (equal? before after))
          (hash 'ok #t 'handled 'helix)
          (if (in-rex?)
              (let ([res (rex-swap-direction! dir)])
                (hash-insert res 'handled 'rex))
              (hash 'ok #t 'handled 'edge))))))

;; ---------------------------------------------------------------------------
;; Runner pane state & operations
;; ---------------------------------------------------------------------------

(define (rex-runner-block-id)
  *runner-block-id*)

(define (find-live-runner)
  (let ([cached *runner-block-id*]
        [label (or (rex-config-get 'runner-label) "runner")])
    (let ([res (rex-do-lua REX-FIND-BLOCK-LUA
                           (hash "block_id" (or cached "")
                                 "label" label))])
      (if (and (hash-try-get res 'ok)
               (let ([data (hash-try-get res 'data)])
                 (and (hash? data) (equal? (hash-try-get data 'found) #t))))
          (let ([bid (hash-try-get (hash-try-get res 'data) 'block_id)])
            (set! *runner-block-id* bid)
            (hash 'ok #t 'block_id bid 'reused #t))
          (begin
            (set! *runner-block-id* #f)
            (hash 'ok #f 'found #f))))))

(define (rex-runner-open-impl [cwd #f])
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (let ([existing (find-live-runner)])
        (if (hash-try-get existing 'ok)
            existing
            (let* ([dir (or (rex-config-get 'runner-split) "below")]
                   [ratio (or (rex-config-get 'runner-ratio) 25)]
                   [label (or (rex-config-get 'runner-label) "runner")]
                   [res (rex-split-pane! dir cwd ratio label #f '())])
              (if (not (hash-try-get res 'ok))
                  res
                  (let* ([data (hash-try-get res 'data)]
                         [ids (and (hash? data) (hash-try-get data 'block_ids))]
                         [bid (and (list? ids) (not (null? ids)) (car ids))])
                    (if bid
                        (begin
                          (set! *runner-block-id* bid)
                          (hash 'ok #t 'block_id bid 'reused #f))
                        (hash 'ok #f 'error "rex split succeeded but returned no block_id")))))))))

(define (rex-runner-send-impl text [cwd #f] [submit #t])
  (let ([opened (rex-runner-open-impl cwd)])
    (if (not (hash-try-get opened 'ok))
        opened
        (let ([bid (hash-try-get opened 'block_id)])
          (rex-do-lua REX-WRITE-LUA
                      (hash "block_id" bid
                            "text" text
                            "bracketed_paste" #t
                            "submit" (if submit #t #f)
                            "focus" #f))))))

(define (rex-runner-focus-impl [cwd #f])
  (let ([opened (rex-runner-open-impl cwd)])
    (if (not (hash-try-get opened 'ok))
        opened
        (rex-do-lua REX-FOCUS-BLOCK-LUA
                    (hash "block_id" (hash-try-get opened 'block_id))))))

(define (rex-runner-clear-impl [cwd #f])
  (rex-runner-send-impl "clear" cwd #t))

(define (rex-runner-kill-impl)
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (let ([existing (find-live-runner)])
        (if (not (hash-try-get existing 'ok))
            (hash 'ok #f 'error "no active Rex runner pane")
            (let ([res (rex-close-block! (hash-try-get existing 'block_id))])
              (when (hash-try-get res 'ok)
                (set! *runner-block-id* #f))
              res)))))

(define (rex-runner-detach-impl)
  (set! *runner-block-id* #f)
  (hash 'ok #t 'detached #t))

(define (rex-runner-attach-impl target)
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (if (or (not (string? target)) (= (string-length (trim target)) 0))
          (hash 'ok #f 'error "expected a Rex block ID or label")
          (let* ([t (trim target)]
                 [res (rex-do-lua REX-FIND-BLOCK-LUA (hash "block_id" t "label" t))])
            (if (and (hash-try-get res 'ok)
                     (let ([data (hash-try-get res 'data)])
                       (and (hash? data) (equal? (hash-try-get data 'found) #t))))
                (let ([bid (hash-try-get (hash-try-get res 'data) 'block_id)])
                  (set! *runner-block-id* bid)
                  (hash 'ok #t 'block_id bid))
                (hash 'ok #f 'error (string-append "no Rex block matching '" t "'")))))))

;; ---------------------------------------------------------------------------
;; Coding-agent relay operations
;; ---------------------------------------------------------------------------

(define (rex-relay-send-impl file-path cwd start-line end-line [code #f] [lang ""] [focus #f])
  (if (not (in-rex?))
      (hash 'ok #f 'error "not running inside a Rex pane (REX_BLOCK is unset)")
      (let* ([fallback (rex-relative-path file-path cwd)]
             [target (rex-config-get 'relay-target)]
             [args (hash "file_path" (or file-path "")
                         "fallback_path" fallback
                         "start_line" start-line
                         "end_line" end-line
                         "code" (or code "")
                         "lang" (or lang "")
                         "focus" (if focus #t #f)
                         "target" (or target ""))])
        (rex-do-lua REX-RELAY-LUA args))))

;; ---------------------------------------------------------------------------
;; Health check
;; ---------------------------------------------------------------------------

(define (rex-health-check-impl)
  (let* ([exe (rex-executable)]
         [bid (rex-block-id)]
         [sid (rex-session-id)]
         [ver-res (rex-run-cli (list "version"))]
         [ver (if (hash-try-get ver-res 'ok)
                  (let ([lines (split-many (trim (hash-try-get ver-res 'stdout)) "\n")])
                    (if (null? lines) "unknown" (car lines)))
                  #f)]
         [srv-res (if bid (rex-do-lua REX-HEALTH-LUA (hash)) #f)])
    (hash 'in_rex (if bid #t #f)
          'block_id bid
          'session_id sid
          'rex_cmd exe
          'cli_ok (if ver #t #f)
          'version ver
          'server_ok (if (and srv-res (hash-try-get srv-res 'ok)) #t #f)
          'server_data (and srv-res (hash-try-get srv-res 'data))
          'server_error (and srv-res (hash-try-get srv-res 'error)))))
