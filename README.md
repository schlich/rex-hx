<img src="assets/icon.svg" width="64" height="64" alt="">

# rex-hx

Seamless [Helix](https://helix-editor.com/) plugin (written in [Steel](https://github.com/mattwparas/steel)) and companion [Rex](https://www.superlogical.com/rex) Lua module for deep integration between Helix and the Rex terminal workspace.

Inspired by the editor integrations in [awesome-rex#editors](https://github.com/beejmaxx/awesome-rex#editors) (`rex-navigator.nvim`, `vim-rex-navigator`, `nvim-rex`, `rex-runner.nvim`, `rex-relay.nvim`) and Helix Steel multiplexer plugins (`hx-tmux-navigator`, `zj-navigator.hx`).

## Features

- **Seamless Navigation & Layout** — Move focus (`C-h/j/k/l`), swap panes, resize dividers, toggle pane zoom, open splits, run commands in panes, and smart-close across Helix splits and Rex panes with zero edge friction and zoom-exit protection.
- **Scratch Runner Pane** — Open/reuse a labeled Rex runner split without stealing focus; send selections, lines, ad-hoc commands, or file paths; focus, clear, detach, attach, or close it.
- **Coding-Agent Relay** — Auto-discover a coding agent pane in Rex (Claude Code, Codex, OpenCode, etc. via `com.superlogical.terminal.program_status` with process-name fallback), relativize paths to the agent's working directory, and relay `file:line`, `file:start-end`, or fenced code selections with automatic bracketed-paste support — or yank references directly to the `+` register.
- **Companion Rex Lua Module ([`rex/rex-hx.lua`](rex/rex-hx.lua))** — Detects Helix foreground/ancestor processes (including NixOS `.hx-wrapped` / `.helix-wrapped` wrappers), passes navigation/swap/resize/close keys through to Helix when Helix is active, and handles Rex panes everywhere else.
- **Health Diagnostics (`:rex-health`)** — Verifies Rex CLI resolution, `REX_BLOCK` environment state, and live Rex server connectivity.

## Quick Start (Nix Flake / Home Manager — Declarative)

The flake bundles `rex-hx`, Steel-enabled Helix ([`mattwparas/helix` `steel-event-system`](https://github.com/mattwparas/helix/tree/steel-event-system), PR [#8675](https://github.com/helix-editor/helix/pull/8675)), an overlay, and a Home Manager module that wires Helix and Rex declaratively with synced keybindings.

### 1. Add the flake input

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    rex-hx = {
      url = "github:schlich/rex-hx";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
```

### 2. Enable the Home Manager module

```nix
# home.nix
{ inputs, pkgs, ... }:
{
  imports = [ inputs.rex-hx.homeManagerModules.default ];

  # If you already use Home Manager's `programs.helix`, point it at Steel-enabled Helix:
  programs.helix = {
    enable = true;
    package = inputs.rex-hx.packages.${pkgs.stdenv.hostPlatform.system}.helix-steel;
  };

  programs.rex-hx = {
    enable = true;
    # Or set `installHelix = true;` if you do not use `programs.helix`.

    helix = {
      settings = {
        wrap = true;
        preventZoomExit = true;
        resizeAmount = 5;
        runnerSplit = "below";
        runnerRatio = 25;
      };
      keymaps = {
        focus = true;    # C-h/j/k/l (or { left = "A-h"; ... })
        swap = false;    # true = C-S-h/j/k/l
        resize = false;  # true = C-A-h/j/k/l
        close = false;   # e.g. "A-w"
        leader.enable = true; # <space>r... for runner, relay, zoom, health
      };
    };

    rex = {
      # All navigation keys & options mirror `helix` automatically (C-h -> ctrl+h, A-w -> alt+w).
      # Set `manageInitLua = true` to let Home Manager write ~/.config/rex/init.lua,
      # or leave `false` and compose `config.programs.rex-hx.generated.rexInitSnippet` into yours.
      manageInitLua = true;
      extraInitLua = ''
        -- Your additional Rex config here
      '';
    };
  };
}
```

If you already manage `~/.config/helix/helix.scm`, `~/.config/helix/init.scm`, or `~/.config/rex/init.lua` elsewhere in Home Manager, set `manageHelixScm = false`, `manageInitScm = false`, or `manageInitLua = false` and include the read-only generated snippets:

- `config.programs.rex-hx.generated.helixScm`
- `config.programs.rex-hx.generated.initScm`
- `config.programs.rex-hx.generated.rexInitSnippet`
- `config.programs.rex-hx.generated.luaModulePath`

### Flake packages & overlay (without Home Manager)

| Output | Description |
| --- | --- |
| `packages.<system>.default` / `rex-hx` | Installs Steel modules and `rex/rex-hx.lua` under `$out/share/rex-hx/`. |
| `packages.<system>.helix-steel` | Steel-enabled Helix from `mattwparas/helix` (`steel-event-system`). |
| `packages.<system>.helix-with-rex` | Steel-enabled Helix with `rex-hx` pre-linked into its runtime search path so `(require "rex-hx/rex.scm")` works without `forge` or `STEEL_HOME`. |
| `overlays.default` | Exposes `pkgs.rex-hx`, `pkgs.helix-steel`, and `pkgs.helix-with-rex`. |
| `homeManagerModules.default` | Declarative Home Manager module (`programs.rex-hx`). |
| `devShells.default` | Shell with `steel` and `lua` for development and running `./tests/run.sh`. |

---

## Manual Installation (Cargo / Non-Nix)

### Prerequisites

1. **[Rex](https://www.superlogical.com/rex)** with the `rex` CLI available on `PATH` (tested against Rex API revision 20).
2. **Steel-enabled Helix** — Helix's Steel plugin system is developed in [helix-editor/helix#8675](https://github.com/helix-editor/helix/pull/8675) on the [`mattwparas/helix` `steel-event-system`](https://github.com/mattwparas/helix/tree/steel-event-system) branch.

```bash
git clone https://github.com/mattwparas/helix.git
cd helix
git checkout steel-event-system

# Builds `hx` with `--features steel` and installs Steel tooling & LSP stubs:
cargo xtask steel
```

Make sure the built `hx` binary (typically `~/.cargo/bin/hx`) is ahead of any non-Steel `hx` on your `PATH`.

### 1. Install the Helix Steel plugin (`rex-hx`)

From a local clone with `forge`:

```bash
git clone https://github.com/schlich/rex-hx.git
cd rex-hx
forge pkg install --local .
```

Or without `forge`, symlink or copy this repository into `${STEEL_HOME:-~/.local/share/steel}/cogs/rex-hx`:

```bash
mkdir -p "${STEEL_HOME:-$HOME/.local/share/steel}/cogs"
ln -s "$(pwd)" "${STEEL_HOME:-$HOME/.local/share/steel}/cogs/rex-hx"
```

### 2. Wire Helix (`~/.config/helix/helix.scm` and `~/.config/helix/init.scm`)

In Steel-enabled Helix, `helix.scm` exports typed `:commands` and `init.scm` runs startup configuration and keybindings.

**`~/.config/helix/helix.scm`** — expose `rex-hx` commands to Helix:

```scheme
(require "rex-hx/rex.scm")

(provide
 ;; Navigation & layout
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
 ;; Scratch runner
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
 ;; Coding-agent relay
 rex-relay-ref
 rex-relay-ref-focus
 rex-relay-selection
 rex-relay-selection-focus
 rex-relay-yank-ref
 ;; Diagnostics
 rex-health)
```

**`~/.config/helix/init.scm`** — configure options and keymaps:

```scheme
(require "rex-hx/rex.scm")
(require "helix/keymaps.scm")

;; Optional configuration (shown with defaults)
(rex-configure!
 (hash 'wrap #t
       'prevent-zoom-exit #t
       'resize-amount 5
       'timeout "2s"
       'runner-split "below"
       'runner-ratio 25
       'runner-label "runner"
       'relay-target #f))

;; Install seamless C-h/j/k/l navigation (and optional swap/resize/close)
;; automatically whenever Helix is launched inside a Rex pane ($REX_BLOCK set).
(rex-setup-navigation-keymaps!
 (hash 'focus #t
       'swap #f          ;; set #t for C-S-h/j/k/l or pass custom hash
       'resize #f        ;; set #t for C-A-h/j/k/l or pass custom hash
       'close #f))       ;; e.g. "A-w" to match Rex's close binding

;; Optional: bind runner & relay shortcuts under Space+r
(add-global-keybinding
 (hash "normal"
       (hash "space"
             (hash "r"
                   (hash "o" ":rex-runner-open"
                         "l" ":rex-runner-send-line"
                         "s" ":rex-runner-send-selection"
                         "c" ":rex-runner-send-command"
                         "f" ":rex-runner-send-file"
                         "g" ":rex-runner-focus"
                         "x" ":rex-runner-clear"
                         "q" ":rex-runner-kill"
                         "r" ":rex-relay-ref"
                         "R" ":rex-relay-ref-focus"
                         "v" ":rex-relay-selection"
                         "V" ":rex-relay-selection-focus"
                         "y" ":rex-relay-yank-ref"
                         "z" ":rex-zoom"
                         "h" ":rex-health")))
       "select"
       (hash "space"
             (hash "r"
                   (hash "s" ":rex-runner-send-selection"
                         "v" ":rex-relay-selection"
                         "V" ":rex-relay-selection-focus"
                         "r" ":rex-relay-ref"
                         "y" ":rex-relay-yank-ref")))))
```

### 3. Wire Rex (`~/.config/rex/init.lua`)

Load [`rex/rex-hx.lua`](rex/rex-hx.lua) from your `~/.config/rex/init.lua` so Rex passes matching keys through to Helix when a Helix pane is focused and handles Rex panes otherwise:

```lua
dofile("/absolute/path/to/rex-hx/rex/rex-hx.lua").setup({
  -- Focus navigation (default: ctrl+h/j/k/l)
  focus = true,
  wrap = true,
  prevent_zoom_exit = true,

  -- Optional: pane swap (true = ctrl+shift+h/j/k/l, or { left = "...", ... })
  move = false,

  -- Optional: pane resize (true = ctrl+alt+h/j/k/l, or { left = "...", ... })
  resize = false,
  resize_amount = 5,

  -- Optional: smart close (e.g. "alt+w" -> passes through to Helix, closes other Rex panes)
  close = false,
})
```

Verify your Rex config without restarting Rex:

```bash
rex config check
```

Then launch Helix inside a Rex pane and run `:rex-health`.

## Commands Reference

### Navigation & Layout

| Command | Description |
| --- | --- |
| `:rex-focus-left` / `-down` / `-up` / `-right` | Move to adjacent Helix split, or seamlessly hand off to the neighboring Rex pane at an edge. |
| `:rex-swap-left` / `-down` / `-up` / `-right` | Swap with adjacent Helix split, or swap with the neighboring Rex pane at an edge. |
| `:rex-resize-left [pct]` / `-down` / `-up` / `-right` | Resize the Rex pane divider by `pct` percent (defaults to `'resize-amount`). |
| `:rex-zoom` | Toggle zoom on the current Rex pane. |
| `:rex-close` | Close the current Helix split, or quit Helix if it is the last split (respecting unsaved buffers). |
| `:rex-split-right [cmd...]` / `-left` / `-below` / `-above` | Open a new Rex split in Helix's working directory (optionally running a command). |
| `:rex-run [cmd...]` | Run a command in a new Rex split below Helix (prompts if called with no arguments). |

### Scratch Runner

| Command | Description |
| --- | --- |
| `:rex-runner-open` | Open (or reuse) the labeled Rex runner pane without stealing focus. |
| `:rex-runner-send-selection` | Send the current selection (or current line if nothing is selected) and execute it. |
| `:rex-runner-send-line` | Send the current line and execute it. |
| `:rex-runner-send-command [cmd...]` | Send a command to the runner pane (prompts if no arguments are given). |
| `:rex-runner-send-file` | Insert the current relative file path into the runner pane without pressing Enter. |
| `:rex-runner-focus` | Focus the runner pane (opening it first if needed). |
| `:rex-runner-clear` | Send `clear` to the runner pane. |
| `:rex-runner-kill` | Close the runner pane. |
| `:rex-runner-detach` | Stop tracking the current runner pane without closing it. |
| `:rex-runner-attach [id-or-label]` | Attach the runner to an existing Rex pane by block ID, ID suffix, or label. |

### Coding-Agent Relay

| Command | Description |
| --- | --- |
| `:rex-relay-ref` | Send `path:line` or `path:start-end` to the detected coding-agent pane without stealing focus. |
| `:rex-relay-ref-focus` | Send `path:line` or `path:start-end` and focus the coding-agent pane. |
| `:rex-relay-selection` | Send `path:start-end` plus a fenced code block of the current selection. |
| `:rex-relay-selection-focus` | Send the selection block and focus the coding-agent pane. |
| `:rex-relay-yank-ref` | Copy `path:line` or `path:start-end` to the `+` system clipboard register. |

### Diagnostics

| Command | Description |
| --- | --- |
| `:rex-health` | Report Rex CLI version, `REX_BLOCK` status, session/window/block counts, and active options. |

## Configuration Options

### Helix (`rex-configure!` or individual setters)

| Key | Setter | Default | Description |
| --- | --- | --- | --- |
| `'rex-cmd` | `rex-set-cmd!` | `#f` | Explicit path to `rex` CLI (`#f` checks `$REX_BIN_DIR/rex`, then `PATH`). |
| `'wrap` | `rex-set-wrap!` | `#t` | Wrap around Rex pane edges when focusing. |
| `'prevent-zoom-exit` | `rex-set-prevent-zoom-exit!` | `#t` | Do not unzoom when navigating, swapping, or resizing a zoomed Rex pane. |
| `'resize-amount` | `rex-set-resize-amount!` | `5` | Default resize step percentage (`1`–`99`). |
| `'timeout` | `rex-set-timeout!` | `"2s"` | Timeout passed to `rex --timeout`. |
| `'runner-split` | `rex-set-runner-split!` | `"below"` | Runner split direction (`"below"`, `"right"`, `"left"`, `"above"`). |
| `'runner-ratio` | `rex-set-runner-ratio!` | `25` | Runner split size percentage (`1`–`99`). |
| `'runner-label` | `rex-set-runner-label!` | `"runner"` | Rex block label used to tag and rediscover the runner pane. |
| `'relay-target` | `rex-set-relay-target!` | `#f` | Explicit block ID, ID suffix, or label for relay (`#f` = auto-detect coding agent). |

### Rex (`rex/rex-hx.lua` `.setup(opts)`)

| Option | Default | Description |
| --- | --- | --- |
| `focus` | `true` | `true` (`ctrl+h/j/k/l`), `false`, or `{ left, down, up, right }`. |
| `move` | `false` | `true` (`ctrl+shift+h/j/k/l`), `false`, or `{ left, down, up, right }`. |
| `resize` | `false` | `true` (`ctrl+alt+h/j/k/l`), `false`, or `{ left, down, up, right }`. |
| `close` | `false` | `false` or key string (e.g. `"alt+w"`). |
| `wrap` | `true` | Wrap around Rex pane edges on focus. |
| `prevent_zoom_exit` | `true` | Keep zoomed panes zoomed on directional focus/move/resize. |
| `resize_amount` | `5` | Pane resize step percentage. |
| `editor_names` | `hx`, `.hx-wrapped`, `helix`, `.helix-wrapped`, `hx.exe`, `helix.exe` | Process names treated as Helix. |
| `detect_process_group` (`ps_fallback`) | `false` | Fall back to `ps` process-group inspection for non-exec wrappers (e.g. `nix-shell`). |

## Development & Testing

The repository includes unit tests for the Steel core, the companion Rex Lua module, all embedded Rex Lua scripts, and live `rex config check` validation:

```bash
# With Steel and Lua on PATH (or via `nix develop`):
./tests/run.sh

# Or via Nix:
nix develop -c ./tests/run.sh
nix flake check
```

## License

[MIT](LICENSE)
