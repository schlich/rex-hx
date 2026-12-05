(require "core.scm")
(require (prefix-in hx.editor. "helix/editor.scm"))
(require (prefix-in hx.static. "helix/static.scm"))
(require (prefix-in hx.misc. "helix/misc.scm"))
(require-builtin helix/core/text as hx.text.)

(provide
 rex-runner-open
 rex-runner-send-selection
 rex-runner-send-line
 rex-runner-send-command
 rex-runner-send-file
 rex-runner-focus
 rex-runner-clear
 rex-runner-kill
 rex-runner-detach
 rex-runner-attach)

(define (current-cwd)
  (with-handler (lambda (_) #f) (hx.static.get-helix-cwd)))

(define (report-result res ok-msg)
  (if (hash-try-get res 'ok)
      (when ok-msg (hx.misc.set-status! ok-msg))
      (hx.misc.set-warning! (string-append "rex-hx: " (or (hash-try-get res 'error) "command failed")))))

(define (current-line-text)
  (let* ([focus (hx.editor.editor-focus)]
         [doc-id (hx.editor.editor->doc-id focus)]
         [rope (hx.editor.editor->text doc-id)]
         [sel (hx.static.current-selection-object)]
         [range (hx.static.selection->primary-range sel)]
         [line-idx (hx.text.rope-char->line rope (hx.static.range->from range))])
    (trim-end-matches (hx.text.rope->string (hx.text.rope->line rope line-idx)) "\n")))

;;@doc
;; Open (or reuse) the scratch Rex runner pane without stealing focus.
(define (rex-runner-open)
  (let ([res (rex-runner-open-impl (current-cwd))])
    (if (hash-try-get res 'ok)
        (hx.misc.set-status!
         (if (hash-try-get res 'reused)
             (string-append "rex-hx: reused runner pane " (hash-try-get res 'block_id))
             (string-append "rex-hx: opened runner pane " (hash-try-get res 'block_id))))
        (report-result res #f))))

;;@doc
;; Send the current Helix selection (or current line if selection is empty/single-char) to the Rex runner pane.
(define (rex-runner-send-selection)
  (let* ([sel-text (with-handler (lambda (_) "") (hx.static.current-selection->string))]
         [payload (if (and (string? sel-text) (> (string-length (trim sel-text)) 1))
                      (trim-end-matches sel-text "\n")
                      (current-line-text))])
    (if (= (string-length (trim payload)) 0)
        (hx.misc.set-warning! "rex-hx: nothing selected to send to runner")
        (report-result (rex-runner-send-impl payload (current-cwd) #t)
                       "rex-hx: sent selection to runner"))))

;;@doc
;; Send the current line to the Rex runner pane and execute it.
(define (rex-runner-send-line)
  (let ([line (current-line-text)])
    (if (= (string-length (trim line)) 0)
        (hx.misc.set-warning! "rex-hx: current line is empty")
        (report-result (rex-runner-send-impl line (current-cwd) #t)
                       "rex-hx: sent line to runner"))))

;;@doc
;; Send a shell command to the Rex runner pane (prompts interactively if no arguments are passed).
(define (rex-runner-send-command . args)
  (if (null? args)
      (hx.misc.push-component!
       (prompt "Rex runner command: "
               (lambda (input)
                 (let ([cmd (trim input)])
                   (when (> (string-length cmd) 0)
                     (report-result (rex-runner-send-impl cmd (current-cwd) #t)
                                    (string-append "rex-hx: ran '" cmd "' in runner")))))))
      (let ([cmd (string-join args " ")])
        (report-result (rex-runner-send-impl cmd (current-cwd) #t)
                       (string-append "rex-hx: ran '" cmd "' in runner")))))

;;@doc
;; Send the current file path to the Rex runner pane (without pressing Enter).
(define (rex-runner-send-file)
  (let ([path (with-handler (lambda (_) #f) (hx.static.cx->current-file))])
    (if (and (string? path) (> (string-length path) 0))
        (let ([rel (rex-relative-path path (current-cwd))])
          (report-result (rex-runner-send-impl (string-append rel " ") (current-cwd) #f)
                         (string-append "rex-hx: sent file path " rel)))
        (hx.misc.set-warning! "rex-hx: current buffer has no file path"))))

;;@doc
;; Focus the Rex runner pane (opening one if it does not exist yet).
(define (rex-runner-focus)
  (report-result (rex-runner-focus-impl (current-cwd)) #f))

;;@doc
;; Clear the Rex runner pane.
(define (rex-runner-clear)
  (report-result (rex-runner-clear-impl (current-cwd)) "rex-hx: cleared runner"))

;;@doc
;; Close the Rex runner pane.
(define (rex-runner-kill)
  (report-result (rex-runner-kill-impl) "rex-hx: closed runner pane"))

;;@doc
;; Detach from the current Rex runner pane without closing it.
(define (rex-runner-detach)
  (rex-runner-detach-impl)
  (hx.misc.set-status! "rex-hx: detached from runner pane"))

;;@doc
;; Attach the runner to an existing Rex pane by block ID, ID suffix, or label.
(define (rex-runner-attach . args)
  (if (null? args)
      (hx.misc.push-component!
       (prompt "Attach runner to Rex block (ID or label): "
               (lambda (input)
                 (let ([res (rex-runner-attach-impl input)])
                   (report-result res
                                  (and (hash-try-get res 'ok)
                                       (string-append "rex-hx: attached runner to "
                                                      (hash-try-get res 'block_id))))))))
      (let ([res (rex-runner-attach-impl (string-join args " "))])
        (report-result res
                       (and (hash-try-get res 'ok)
                            (string-append "rex-hx: attached runner to "
                                           (hash-try-get res 'block_id)))))))
