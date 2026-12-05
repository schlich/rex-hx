(require "../rex/core.scm")

(define *pass* (box 0))
(define *fail* (box 0))

(define (assert-eq name actual expected)
  (if (equal? actual expected)
      (set-box! *pass* (+ 1 (unbox *pass*)))
      (begin
        (set-box! *fail* (+ 1 (unbox *fail*)))
        (displayln "FAIL:" name)
        (displayln "  expected:" expected)
        (displayln "  actual:  " actual))))

(define (assert-true name val)
  (assert-eq name (if val #t #f) #t))

(define (assert-false name val)
  (assert-eq name (if val #t #f) #f))

(define (make-env-map m)
  (lambda (name) (hash-try-get m name)))

;; ---------------------------------------------------------------------------
;; 1. Configuration & environment
;; ---------------------------------------------------------------------------
(rex-config-reset!)
(rex-reset-test-hooks!)

(assert-eq "default wrap" (rex-config-get 'wrap) #t)
(assert-eq "default zoom guard" (rex-config-get 'prevent-zoom-exit) #t)
(assert-eq "default resize amount" (rex-config-get 'resize-amount) 5)
(assert-eq "default runner split" (rex-config-get 'runner-split) "below")
(assert-eq "default runner ratio" (rex-config-get 'runner-ratio) 25)
(assert-eq "default runner label" (rex-config-get 'runner-label) "runner")

(rex-configure! (hash 'wrap #f 'resize-amount 10 'runner-split "right" 'runner-ratio 40))
(assert-eq "configured wrap" (rex-config-get 'wrap) #f)
(assert-eq "configured resize-amount" (rex-config-get 'resize-amount) 10)
(assert-eq "configured runner-split" (rex-config-get 'runner-split) "right")
(assert-eq "configured runner-ratio" (rex-config-get 'runner-ratio) 40)

(rex-config-reset!)
(rex-set-env-reader! (make-env-map (hash)))
(assert-false "outside rex when REX_BLOCK unset" (in-rex?))

(rex-set-env-reader! (make-env-map (hash "REX_BLOCK" "block:abc" "REX_SESSION" "session:123" "REX_BIN_DIR" "/opt/rex/bin/")))
(assert-true "inside rex when REX_BLOCK set" (in-rex?))
(assert-eq "rex-block-id" (rex-block-id) "block:abc")
(assert-eq "rex-session-id" (rex-session-id) "session:123")
(assert-eq "rex-executable uses REX_BIN_DIR" (rex-executable) "/opt/rex/bin/rex")

(rex-set-cmd! "/custom/rex")
(assert-eq "rex-executable prefers explicit rex-cmd" (rex-executable) "/custom/rex")
(rex-set-cmd! #f)

;; ---------------------------------------------------------------------------
;; 2. Pure path and reference helpers
;; ---------------------------------------------------------------------------
(assert-eq "relative path inside cwd"
           (rex-relative-path "/home/user/proj/src/main.rs" "/home/user/proj")
           "src/main.rs")
(assert-eq "relative path with trailing slash cwd"
           (rex-relative-path "/home/user/proj/src/main.rs" "/home/user/proj/")
           "src/main.rs")
(assert-eq "path outside cwd stays absolute"
           (rex-relative-path "/etc/hosts" "/home/user/proj")
           "/etc/hosts")
(assert-eq "format single line ref"
           (rex-format-ref "src/main.rs" 42 42)
           "src/main.rs:42")
(assert-eq "format range ref"
           (rex-format-ref "src/main.rs" 10 25)
           "src/main.rs:10-25")
(assert-eq "format selection ref"
           (rex-format-selection-ref "a.scm" 1 2 "(+ 1 2)" "scheme")
           "a.scm:1-2\n```scheme\n(+ 1 2)\n```")

;; ---------------------------------------------------------------------------
;; 3. Navigator focus & swap decision logic
;; ---------------------------------------------------------------------------
(define *calls* (box '()))
(define (record-call! exe args stdin)
  (set-box! *calls* (append (unbox *calls*) (list (hash 'exe exe 'args args 'stdin stdin)))))

(rex-set-process-runner!
 (lambda (exe args stdin)
   (record-call! exe args stdin)
   (hash 'code 0 'stdout "{\"moved\":true}" 'stderr "")))

;; Case A: Helix moves to another split -> Rex must NOT be called
(set-box! *calls* '())
(define *view* (box 1))
(let ([res (rex-navigator-focus-step
            (lambda () (unbox *view*))
            (lambda () (set-box! *view* 2))
            "right")])
  (assert-eq "focus handled by helix" (hash-try-get res 'handled) 'helix)
  (assert-eq "no rex call when helix moved" (length (unbox *calls*)) 0))

;; Case B: Helix at edge inside Rex -> calls Rex with scoped args & JSON payload
(set-box! *calls* '())
(set-box! *view* 2)
(let ([res (rex-navigator-focus-step
            (lambda () (unbox *view*))
            (lambda () void)
            "right")])
  (assert-eq "focus handed off to rex" (hash-try-get res 'handled) 'rex)
  (assert-true "rex focus ok" (hash-try-get res 'ok))
  (assert-eq "exactly one rex call" (length (unbox *calls*)) 1)
  (let* ([call (car (unbox *calls*))]
         [args (hash-get call 'args)]
         [payload (string->jsexpr (hash-get call 'stdin))])
    (assert-eq "autostart disabled" (list-ref args 0) "--autostart=false")
    (assert-eq "payload direction" (hash-try-get payload 'direction) "right")
    (assert-eq "payload wrap" (hash-try-get payload 'wrap) #t)
    (assert-eq "payload prevent_zoom_exit" (hash-try-get payload 'prevent_zoom_exit) #t)))

;; Case C: Helix at edge OUTSIDE Rex -> no Rex call
(rex-set-env-reader! (make-env-map (hash)))
(set-box! *calls* '())
(let ([res (rex-navigator-focus-step
            (lambda () 1)
            (lambda () void)
            "left")])
  (assert-eq "edge outside rex" (hash-try-get res 'handled) 'edge)
  (assert-eq "no rex call outside rex" (length (unbox *calls*)) 0))

;; Case D: Swap handled by Helix when focused Rect changes
(rex-set-env-reader! (make-env-map (hash "REX_BLOCK" "block:abc" "REX_SESSION" "session:123")))
(set-box! *calls* '())
(define *rect* (box '(0 0 80 40)))
(let ([res (rex-navigator-swap-step
            (lambda () (unbox *rect*))
            (lambda () (set-box! *rect* '(80 0 80 40)))
            "right")])
  (assert-eq "swap handled by helix" (hash-try-get res 'handled) 'helix)
  (assert-eq "no rex call on internal helix swap" (length (unbox *calls*)) 0))

;; Case E: Swap at Helix edge -> hands off to Rex swap Lua
(set-box! *calls* '())
(let ([res (rex-navigator-swap-step
            (lambda () (unbox *rect*))
            (lambda () void)
            "right")])
  (assert-eq "swap handed off to rex" (hash-try-get res 'handled) 'rex)
  (assert-eq "one rex swap call" (length (unbox *calls*)) 1)
  (let ([payload (string->jsexpr (hash-get (car (unbox *calls*)) 'stdin))])
    (assert-eq "swap direction" (hash-try-get payload 'direction) "right")))

;; ---------------------------------------------------------------------------
;; 4. Runner pane lifecycle (open, reuse, send, attach, kill, detach)
;; ---------------------------------------------------------------------------
(rex-config-reset!)
(rex-set-env-reader! (make-env-map (hash "REX_BLOCK" "block:editor" "REX_SESSION" "session:s1")))
(set-box! *calls* '())

(define *runner-exists* (box #f))
(rex-set-process-runner!
 (lambda (exe args stdin)
   (record-call! exe args stdin)
   (cond
     ;; split command creates runner pane
     [(member "split" args)
      (set-box! *runner-exists* #t)
      (hash 'code 0 'stdout "{\"block_ids\":[\"block:run1\"]}" 'stderr "")]
     ;; find-block check
     [(and stdin (string-contains? stdin "\"label\""))
      (if (unbox *runner-exists*)
          (hash 'code 0 'stdout "{\"found\":true,\"block_id\":\"block:run1\",\"label\":\"runner\"}" 'stderr "")
          (hash 'code 0 'stdout "{\"found\":false}" 'stderr ""))]
     ;; write / close / focus
     [else
      (hash 'code 0 'stdout "{\"written\":10,\"closed\":true,\"focused\":true}" 'stderr "")])))

(let ([opened (rex-runner-open-impl "/tmp/work")])
  (assert-true "runner open ok" (hash-try-get opened 'ok))
  (assert-eq "runner open block_id" (hash-try-get opened 'block_id) "block:run1")
  (assert-eq "runner newly created" (hash-try-get opened 'reused) #f)
  (assert-eq "cached runner id" (rex-runner-block-id) "block:run1"))

(let ([reopened (rex-runner-open-impl "/tmp/work")])
  (assert-true "runner reuse ok" (hash-try-get reopened 'ok))
  (assert-eq "runner reused" (hash-try-get reopened 'reused) #t))

(let ([sent (rex-runner-send-impl "cargo test" "/tmp/work" #t)])
  (assert-true "runner send ok" (hash-try-get sent 'ok)))

(let ([killed (rex-runner-kill-impl)])
  (assert-true "runner kill ok" (hash-try-get killed 'ok))
  (assert-eq "runner cache cleared after kill" (rex-runner-block-id) #f))

(let ([attached (rex-runner-attach-impl "runner")])
  (assert-true "runner attach ok" (hash-try-get attached 'ok))
  (assert-eq "runner attached block_id" (rex-runner-block-id) "block:run1"))

(rex-runner-detach-impl)
(assert-eq "runner cache cleared after detach" (rex-runner-block-id) #f)

;; ---------------------------------------------------------------------------
;; 5. Relay & Health
;; ---------------------------------------------------------------------------
(set-box! *calls* '())
(rex-set-process-runner!
 (lambda (exe args stdin)
   (record-call! exe args stdin)
   (cond
     [(member "version" args)
      (hash 'code 0 'stdout "rex 0.1.0-test\napi: revision 20\n" 'stderr "")]
     [else
      (hash 'code 0 'stdout "{\"ok\":true,\"app\":\"claude-code\",\"ref\":\"src/lib.rs:10-20\",\"session_id\":\"session:s1\",\"label\":\"dev\",\"windows\":1,\"blocks\":2,\"self_found\":true}" 'stderr "")])))

(let ([relayed (rex-relay-send-impl "/repo/src/lib.rs" "/repo" 10 20 "fn hi() {}" "rust" #t)])
  (assert-true "relay ok" (hash-try-get relayed 'ok))
  (let ([payload (string->jsexpr (hash-get (car (unbox *calls*)) 'stdin))])
    (assert-eq "relay fallback_path" (hash-try-get payload 'fallback_path) "src/lib.rs")
    (assert-eq "relay start_line" (hash-try-get payload 'start_line) 10.0)
    (assert-eq "relay end_line" (hash-try-get payload 'end_line) 20.0)
    (assert-eq "relay lang" (hash-try-get payload 'lang) "rust")
    (assert-eq "relay focus" (hash-try-get payload 'focus) #t)))

(let ([health (rex-health-check-impl)])
  (assert-true "health in_rex" (hash-try-get health 'in_rex))
  (assert-true "health cli_ok" (hash-try-get health 'cli_ok))
  (assert-eq "health version" (hash-try-get health 'version) "rex 0.1.0-test")
  (assert-true "health server_ok" (hash-try-get health 'server_ok)))

;; Regression tests: config reset, string resize coercion, zoom toggle default
(rex-set-wrap! #f)
(rex-set-resize-amount! 15)
(rex-config-reset!)
(assert-eq "config reset restores wrap" (rex-config-get 'wrap) #t)
(assert-eq "config reset restores resize-amount" (rex-config-get 'resize-amount) 5)

(set-box! *calls* '())
(rex-resize-direction! "right" "12")
(let ([payload (string->jsexpr (hash-get (car (unbox *calls*)) 'stdin))])
  (assert-eq "resize coerces string amount" (hash-try-get payload 'amount) 12.0))

(set-box! *calls* '())
(rex-zoom-toggle!)
(let ([payload (string->jsexpr (hash-get (car (unbox *calls*)) 'stdin))])
  (assert-false "zoom toggle omits explicit zoom key" (hash-contains? payload 'zoom)))

(set-box! *calls* '())
(rex-zoom-toggle! #t)
(let ([payload (string->jsexpr (hash-get (car (unbox *calls*)) 'stdin))])
  (assert-eq "zoom explicit #t sends zoom=true" (hash-try-get payload 'zoom) #t))

;; ---------------------------------------------------------------------------
;; Summary
;; ---------------------------------------------------------------------------
(displayln "Steel tests passed:" (unbox *pass*) "failed:" (unbox *fail*))
(when (> (unbox *fail*) 0)
  (error "Steel tests failed"))
