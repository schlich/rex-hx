(require "rex/core.scm")
(require "rex/navigator.scm")
(require "rex/runner.scm")
(require "rex/relay.scm")
(require "rex/health.scm")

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
 in-rex?
 ;; Navigation & layout commands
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
 rex-setup-navigation-keymaps!
 ;; Scratch runner commands
 rex-runner-open
 rex-runner-send-selection
 rex-runner-send-line
 rex-runner-send-command
 rex-runner-send-file
 rex-runner-focus
 rex-runner-clear
 rex-runner-kill
 rex-runner-detach
 rex-runner-attach
 ;; Coding-agent relay commands
 rex-relay-ref
 rex-relay-ref-focus
 rex-relay-selection
 rex-relay-selection-focus
 rex-relay-yank-ref
 ;; Diagnostics
 rex-health)
