(require "../rex/core.scm")

;; Emit all embedded Lua scripts from rex/core.scm as JSON so Lua tests
;; can compile and execute every single script against a fake Rex API.
(displayln
 (value->jsexpr-string
  (hash "focus" REX-FOCUS-LUA
        "swap" REX-SWAP-LUA
        "resize" REX-RESIZE-LUA
        "zoom" REX-ZOOM-LUA
        "close" REX-CLOSE-LUA
        "find_block" REX-FIND-BLOCK-LUA
        "write" REX-WRITE-LUA
        "focus_block" REX-FOCUS-BLOCK-LUA
        "relay" REX-RELAY-LUA
        "health" REX-HEALTH-LUA)))
