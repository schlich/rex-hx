(require "core.scm")
(require (prefix-in hx.misc. "helix/misc.scm"))

(provide rex-health)

;;@doc
;; Check rex-hx environment, Rex CLI availability, and Rex server connectivity.
(define (rex-health)
  (let* ([info (rex-health-check-impl)]
         [in-rex (hash-try-get info 'in_rex)]
         [cli-ok (hash-try-get info 'cli_ok)]
         [srv-ok (hash-try-get info 'server_ok)]
         [ver (or (hash-try-get info 'version) "unavailable")]
         [exe (or (hash-try-get info 'rex_cmd) "rex")]
         [srv-data (hash-try-get info 'server_data)]
         [srv-err (hash-try-get info 'server_error)])
    (cond
      [(not cli-ok)
       (hx.misc.set-error!
        (string-append "rex-hx health: Rex CLI not found (" exe ")"))]
      [(not in-rex)
       (hx.misc.set-warning!
        (string-append "rex-hx health: outside Rex (REX_BLOCK unset) | cli=" ver))]
      [(not srv-ok)
       (hx.misc.set-error!
        (string-append "rex-hx health: Rex server unreachable (" (or srv-err "unknown error") ")"))]
      [else
       (let* ([sess (or (and (hash? srv-data) (hash-try-get srv-data 'label)) "")]
              [fmt-int (lambda (n) (to-string (if (number? n) (exact (round n)) 0)))]
              [wins (fmt-int (and (hash? srv-data) (hash-try-get srv-data 'windows)))]
              [blks (fmt-int (and (hash? srv-data) (hash-try-get srv-data 'blocks)))]
              [self? (and (hash? srv-data) (hash-try-get srv-data 'self_found))])
         (hx.misc.set-status!
          (string-append "rex-hx ok | "
                         ver
                         " | session=" (if (> (string-length sess) 0) sess "<unnamed>")
                         " (" wins "w/" blks "b"
                         (if self? "" " self-missing!")
                         ") | wrap=" (if (rex-config-get 'wrap) "on" "off")
                         " | zoom-guard=" (if (rex-config-get 'prevent-zoom-exit) "on" "off"))))])))
