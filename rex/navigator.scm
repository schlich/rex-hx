(require "core.scm")
(require (prefix-in hx.editor. "helix/editor.scm"))
(require (prefix-in hx.static. "helix/static.scm"))
(require (prefix-in hx.misc. "helix/misc.scm"))
(require (prefix-in hx.components. "helix/components.scm"))
(require (prefix-in hx.keymaps. "helix/keymaps.scm"))

(provide
 rex-focus-left
 rex-focus-down
 rex-focus-up
 rex-focus-right
 rex-swap-left
 rex-swap-down
 rex-swap-up
 rex-swap-right
 rex-resize-left
 rex-resize-down
 rex-resize-up
 rex-resize-right
 rex-zoom
 rex-close
 rex-split-right
 rex-split-left
 rex-split-below
 rex-split-above
 rex-run
 rex-setup-navigation-keymaps!)

(define (report-error-if-failed res)
  (when (and (hash? res) (not (hash-try-get res 'ok)))
    (let ([err (hash-try-get res 'error)])
      (when (string? err)
        (hx.misc.set-warning! (string-append "rex-hx: " err))))))

(define (focused-rect-tuple)
  (let ([rect (hx.editor.editor-focused-buffer-area)])
    (if rect
        (list (hx.components.area-x rect)
              (hx.components.area-y rect)
              (hx.components.area-width rect)
              (hx.components.area-height rect))
        #f)))

(define (focus-in-direction jump-fn dir)
  (let ([res (rex-navigator-focus-step hx.editor.editor-focus jump-fn dir)])
    (report-error-if-failed res)))

(define (swap-in-direction swap-fn dir)
  (let ([res (rex-navigator-swap-step focused-rect-tuple swap-fn dir)])
    (report-error-if-failed res)))

;;@doc
;; Focus the Helix split to the left, or the Rex pane to the left at an editor edge.
(define (rex-focus-left)
  (focus-in-direction hx.static.jump_view_left "left"))

;;@doc
;; Focus the Helix split below, or the Rex pane below at an editor edge.
(define (rex-focus-down)
  (focus-in-direction hx.static.jump_view_down "down"))

;;@doc
;; Focus the Helix split above, or the Rex pane above at an editor edge.
(define (rex-focus-up)
  (focus-in-direction hx.static.jump_view_up "up"))

;;@doc
;; Focus the Helix split to the right, or the Rex pane to the right at an editor edge.
(define (rex-focus-right)
  (focus-in-direction hx.static.jump_view_right "right"))

;;@doc
;; Swap with the Helix split to the left, or swap with the neighboring Rex pane at an edge.
(define (rex-swap-left)
  (swap-in-direction hx.static.swap_view_left "left"))

;;@doc
;; Swap with the Helix split below, or swap with the neighboring Rex pane below at an edge.
(define (rex-swap-down)
  (swap-in-direction hx.static.swap_view_down "down"))

;;@doc
;; Swap with the Helix split above, or swap with the neighboring Rex pane above at an edge.
(define (rex-swap-up)
  (swap-in-direction hx.static.swap_view_up "up"))

;;@doc
;; Swap with the Helix split to the right, or swap with the neighboring Rex pane at an edge.
(define (rex-swap-right)
  (swap-in-direction hx.static.swap_view_right "right"))

;;@doc
;; Resize the current Rex pane divider to the left.
(define (rex-resize-left [amount #f])
  (report-error-if-failed (rex-resize-direction! "left" amount)))

;;@doc
;; Resize the current Rex pane divider downward.
(define (rex-resize-down [amount #f])
  (report-error-if-failed (rex-resize-direction! "down" amount)))

;;@doc
;; Resize the current Rex pane divider upward.
(define (rex-resize-up [amount #f])
  (report-error-if-failed (rex-resize-direction! "up" amount)))

;;@doc
;; Resize the current Rex pane divider to the right.
(define (rex-resize-right [amount #f])
  (report-error-if-failed (rex-resize-direction! "right" amount)))

;;@doc
;; Toggle zoom on the current Rex pane.
(define (rex-zoom)
  (let ([res (rex-zoom-toggle!)])
    (if (hash-try-get res 'ok)
        (let* ([data (hash-try-get res 'data)]
               [zoomed (and (hash? data) (hash-try-get data 'zoomed))])
          (hx.misc.set-status! (if zoomed "rex-hx: pane zoomed" "rex-hx: pane unzoomed")))
        (report-error-if-failed res))))

;;@doc
;; Close the current Helix split (or quit Helix if it is the last split, respecting unsaved buffers).
(define (rex-close)
  (hx.static.wclose))

(define (open-split dir args)
  (let* ([cwd (with-handler (lambda (_) #f) (hx.static.get-helix-cwd))]
         [res (rex-split-pane! dir cwd 50 #f #t args)])
    (report-error-if-failed res)))

;;@doc
;; Open a new Rex terminal pane to the right of Helix (optionally running a command).
(define (rex-split-right . args)
  (open-split "right" args))

;;@doc
;; Open a new Rex terminal pane to the left of Helix (optionally running a command).
(define (rex-split-left . args)
  (open-split "left" args))

;;@doc
;; Open a new Rex terminal pane below Helix (optionally running a command).
(define (rex-split-below . args)
  (open-split "below" args))

;;@doc
;; Open a new Rex terminal pane above Helix (optionally running a command).
(define (rex-split-above . args)
  (open-split "above" args))

;;@doc
;; Run a command in a new Rex split pane (prompts if no arguments are given).
(define (rex-run . args)
  (let ([cwd (with-handler (lambda (_) #f) (hx.static.get-helix-cwd))])
    (if (null? args)
        (hx.misc.push-component!
         (prompt "Rex run: "
                 (lambda (input)
                   (let ([cmd (trim input)])
                     (when (> (string-length cmd) 0)
                       (report-error-if-failed
                        (rex-run-command-pane! (list "sh" "-c" cmd) cwd "below" 30 #f #t)))))))
        (report-error-if-failed
         (rex-run-command-pane! args cwd "below" 30 #f #t)))))

;;@doc
;; Install default Rex navigation keybindings in Helix when running inside Rex.
;; Optional hash opts:
;;   'prefix        - command prefix string (default "")
;;   'only-in-rex?  - install only when REX_BLOCK is set (default #t)
;;   'modes         - list of mode names (default '("normal" "insert" "select"))
;;   'focus         - #t, #f, or hash of left/down/up/right keys (default C-h/j/k/l)
;;   'swap          - #f, #t (C-S-h/j/k/l), or hash of left/down/up/right keys
;;   'resize        - #f, #t (C-A-h/j/k/l), or hash of left/down/up/right keys
;;   'close         - #f or key string (e.g. "A-w")
(define (rex-setup-navigation-keymaps! [opts #f])
  (let* ([o (if (hash? opts) opts (hash))]
         [only-in-rex (if (hash-contains? o 'only-in-rex?) (hash-get o 'only-in-rex?) #t)]
         [prefix (or (hash-try-get o 'prefix) "")]
         [modes (or (hash-try-get o 'modes) '("normal" "insert" "select"))]
         [focus-opt (if (hash-contains? o 'focus) (hash-get o 'focus) #t)]
         [swap-opt (hash-try-get o 'swap)]
         [resize-opt (hash-try-get o 'resize)]
         [close-opt (hash-try-get o 'close)]
         [cmd (lambda (name) (string-append ":" prefix name))])
    (when (or (not only-in-rex) (in-rex?))
      (let ([bindings (hash)])
        (when focus-opt
          (let ([keys (if (hash? focus-opt)
                          focus-opt
                          (hash 'left "C-h" 'down "C-j" 'up "C-k" 'right "C-l"))])
            (when (hash-try-get keys 'left)
              (set! bindings (hash-insert bindings (hash-get keys 'left) (cmd "rex-focus-left"))))
            (when (hash-try-get keys 'down)
              (set! bindings (hash-insert bindings (hash-get keys 'down) (cmd "rex-focus-down"))))
            (when (hash-try-get keys 'up)
              (set! bindings (hash-insert bindings (hash-get keys 'up) (cmd "rex-focus-up"))))
            (when (hash-try-get keys 'right)
              (set! bindings (hash-insert bindings (hash-get keys 'right) (cmd "rex-focus-right"))))))
        (when swap-opt
          (let ([keys (if (hash? swap-opt)
                          swap-opt
                          (hash 'left "C-S-h" 'down "C-S-j" 'up "C-S-k" 'right "C-S-l"))])
            (when (hash-try-get keys 'left)
              (set! bindings (hash-insert bindings (hash-get keys 'left) (cmd "rex-swap-left"))))
            (when (hash-try-get keys 'down)
              (set! bindings (hash-insert bindings (hash-get keys 'down) (cmd "rex-swap-down"))))
            (when (hash-try-get keys 'up)
              (set! bindings (hash-insert bindings (hash-get keys 'up) (cmd "rex-swap-up"))))
            (when (hash-try-get keys 'right)
              (set! bindings (hash-insert bindings (hash-get keys 'right) (cmd "rex-swap-right"))))))
        (when resize-opt
          (let ([keys (if (hash? resize-opt)
                          resize-opt
                          (hash 'left "C-A-h" 'down "C-A-j" 'up "C-A-k" 'right "C-A-l"))])
            (when (hash-try-get keys 'left)
              (set! bindings (hash-insert bindings (hash-get keys 'left) (cmd "rex-resize-left"))))
            (when (hash-try-get keys 'down)
              (set! bindings (hash-insert bindings (hash-get keys 'down) (cmd "rex-resize-down"))))
            (when (hash-try-get keys 'up)
              (set! bindings (hash-insert bindings (hash-get keys 'up) (cmd "rex-resize-up"))))
            (when (hash-try-get keys 'right)
              (set! bindings (hash-insert bindings (hash-get keys 'right) (cmd "rex-resize-right"))))))
        (when (and (string? close-opt) (> (string-length close-opt) 0))
          (set! bindings (hash-insert bindings close-opt (cmd "rex-close"))))
        (when (> (hash-length bindings) 0)
          (let ([mode-map (foldl (lambda (mode acc)
                                   (hash-insert acc mode bindings))
                                 (hash)
                                 modes)])
            (hx.keymaps.add-global-keybinding mode-map)))))))
