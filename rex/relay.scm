(require "core.scm")
(require (prefix-in hx.editor. "helix/editor.scm"))
(require (prefix-in hx.static. "helix/static.scm"))
(require (prefix-in hx.misc. "helix/misc.scm"))
(require-builtin helix/core/text as hx.text.)

(provide
 rex-relay-ref
 rex-relay-ref-focus
 rex-relay-selection
 rex-relay-selection-focus
 rex-relay-yank-ref)

(define (current-location)
  (let* ([focus (hx.editor.editor-focus)]
         [doc-id (hx.editor.editor->doc-id focus)]
         [file-path (with-handler (lambda (_) #f) (hx.editor.editor-document->path doc-id))]
         [cwd (with-handler (lambda (_) #f) (hx.static.get-helix-cwd))]
         [lang (with-handler (lambda (_) "") (or (hx.editor.editor-document->language doc-id) ""))]
         [rope (hx.editor.editor->text doc-id)]
         [sel (hx.static.current-selection-object)]
         [range (hx.static.selection->primary-range sel)]
         [from-idx (hx.static.range->from range)]
         [to-idx (hx.static.range->to range)]
         ;; Helix ranges are half-open [from, to); subtracting 1 when to > from
         ;; avoids an off-by-one line number when selecting full lines with `x`.
         [end-idx (if (> to-idx from-idx) (- to-idx 1) from-idx)]
         [start-line (+ 1 (hx.text.rope-char->line rope from-idx))]
         [end-line (+ 1 (hx.text.rope-char->line rope end-idx))])
    (hash 'file-path file-path
          'cwd cwd
          'lang lang
          'start-line start-line
          'end-line end-line)))

(define (relay-with-options include-code? focus?)
  (let* ([loc (current-location)]
         [file-path (hash-try-get loc 'file-path)])
    (if (or (not (string? file-path)) (= (string-length file-path) 0))
        (hx.misc.set-warning! "rex-hx: current buffer has no file path")
        (let* ([code (if include-code?
                         (trim-end-matches
                          (with-handler (lambda (_) "") (hx.static.current-selection->string))
                          "\n")
                         #f)]
               [res (rex-relay-send-impl file-path
                                         (hash-try-get loc 'cwd)
                                         (hash-try-get loc 'start-line)
                                         (hash-try-get loc 'end-line)
                                         code
                                         (hash-try-get loc 'lang)
                                         focus?)])
          (if (hash-try-get res 'ok)
              (let* ([data (hash-try-get res 'data)]
                     [ref (and (hash? data) (hash-try-get data 'ref))]
                     [app (and (hash? data) (hash-try-get data 'app))])
                (hx.misc.set-status!
                 (string-append "rex-hx: relayed "
                                (or ref file-path)
                                " -> "
                                (or app "agent"))))
              (hx.misc.set-warning!
               (string-append "rex-hx: " (or (hash-try-get res 'error) "relay failed"))))))))

;;@doc
;; Send a file:line (or file:start-end) reference to the coding agent pane in Rex without focusing it.
(define (rex-relay-ref)
  (relay-with-options #f #f))

;;@doc
;; Send a file:line (or file:start-end) reference to the coding agent pane in Rex and focus it.
(define (rex-relay-ref-focus)
  (relay-with-options #f #t))

;;@doc
;; Send the current file:start-end reference and selected code to the coding agent pane in Rex.
(define (rex-relay-selection)
  (relay-with-options #t #f))

;;@doc
;; Send the current file:start-end reference and selected code to the coding agent pane and focus it.
(define (rex-relay-selection-focus)
  (relay-with-options #t #t))

;;@doc
;; Yank the current file:line (or file:start-end) reference to the system clipboard register (+).
(define (rex-relay-yank-ref)
  (let* ([loc (current-location)]
         [file-path (hash-try-get loc 'file-path)])
    (if (or (not (string? file-path)) (= (string-length file-path) 0))
        (hx.misc.set-warning! "rex-hx: current buffer has no file path")
        (let* ([rel (rex-relative-path file-path (hash-try-get loc 'cwd))]
               [ref (rex-format-ref rel (hash-try-get loc 'start-line) (hash-try-get loc 'end-line))])
          (hx.editor.set-register! #\+ (list ref))
          (hx.misc.set-status! (string-append "rex-hx: yanked " ref))))))
