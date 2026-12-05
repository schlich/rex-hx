self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.rex-hx;
  system = pkgs.stdenv.hostPlatform.system;

  defaultRexHxPkg = self.packages.${system}.rex-hx;
  defaultHelixPkg = self.packages.${system}.helix-steel;

  # Convert Helix key notation (e.g. "C-h", "C-S-h", "C-A-h", "A-w")
  # to Rex key notation ("ctrl+h", "ctrl+shift+h", "ctrl+alt+h", "alt+w").
  helixKeyToRexKey =
    key:
    let
      parts = lib.splitString "-" key;
      mapMod =
        tok:
        if tok == "C" then
          "ctrl"
        else if tok == "S" then
          "shift"
        else if tok == "A" then
          "alt"
        else if tok == "M" then
          "super"
        else
          tok;
    in
    lib.concatStringsSep "+" (map mapMod parts);

  mirrorDirOption =
    val:
    if builtins.isBool val then
      val
    else if builtins.isAttrs val then
      lib.mapAttrs (_: helixKeyToRexKey) val
    else
      false;

  mirrorCloseOption =
    val:
    if builtins.isString val && val != "" then
      helixKeyToRexKey val
    else
      false;

  escapeStr = s: builtins.toJSON s;

  toSteel =
    v:
    if v == null then
      "#f"
    else if builtins.isBool v then
      (if v then "#t" else "#f")
    else if builtins.isInt v || builtins.isFloat v then
      toString v
    else if builtins.isString v then
      escapeStr v
    else if builtins.isList v then
      "(list ${lib.concatStringsSep " " (map toSteel v)})"
    else if builtins.isAttrs v then
      let
        pairs = lib.mapAttrsToList (k: val: "'${k} ${toSteel val}") v;
      in
      "(hash ${lib.concatStringsSep " " pairs})"
    else
      throw "rex-hx: unsupported value type for Steel serialization";

  luaIdentRegex = "^[A-Za-z_][A-Za-z0-9_]*$";

  toLuaKey =
    k:
    if builtins.match luaIdentRegex k != null then
      k
    else
      "[${escapeStr k}]";

  toLua =
    v:
    if v == null then
      "nil"
    else if builtins.isBool v then
      (if v then "true" else "false")
    else if builtins.isInt v || builtins.isFloat v then
      toString v
    else if builtins.isString v then
      escapeStr v
    else if builtins.isList v then
      "{ ${lib.concatStringsSep ", " (map toLua v)} }"
    else if builtins.isAttrs v then
      let
        pairs = lib.mapAttrsToList (k: val: "${toLuaKey k} = ${toLua val}") v;
      in
      "{ ${lib.concatStringsSep ", " pairs} }"
    else
      throw "rex-hx: unsupported value type for Lua serialization";

  dirKeymapType = lib.types.either lib.types.bool (
    lib.types.submodule {
      options = {
        left = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        down = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        up = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        right = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
      };
    }
  );

  pruneNulls = attrs: lib.filterAttrs (_: v: v != null) attrs;

  normalizeDirKeymap =
    v:
    if builtins.isAttrs v then
      pruneNulls v
    else
      v;

  helixSettings = {
    rex-cmd = cfg.helix.settings.rexCmd;
    wrap = cfg.helix.settings.wrap;
    prevent-zoom-exit = cfg.helix.settings.preventZoomExit;
    resize-amount = cfg.helix.settings.resizeAmount;
    timeout = cfg.helix.settings.timeout;
    runner-split = cfg.helix.settings.runnerSplit;
    runner-ratio = cfg.helix.settings.runnerRatio;
    runner-label = cfg.helix.settings.runnerLabel;
    relay-target = cfg.helix.settings.relayTarget;
  };

  navKeymapOpts = {
    "only-in-rex?" = cfg.helix.keymaps.onlyInRex;
    modes = cfg.helix.keymaps.modes;
    focus = normalizeDirKeymap cfg.helix.keymaps.focus;
    swap = normalizeDirKeymap cfg.helix.keymaps.swap;
    resize = normalizeDirKeymap cfg.helix.keymaps.resize;
    close = cfg.helix.keymaps.close;
  };

  leaderKey = escapeStr cfg.helix.keymaps.leader.key;

  leaderSnippet = lib.optionalString cfg.helix.keymaps.leader.enable ''
    (add-global-keybinding
     (hash "normal"
           (hash "space"
                 (hash ${leaderKey}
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
                 (hash ${leaderKey}
                       (hash "s" ":rex-runner-send-selection"
                             "v" ":rex-relay-selection"
                             "V" ":rex-relay-selection-focus"
                             "r" ":rex-relay-ref"
                             "y" ":rex-relay-yank-ref")))))
  '';

  generatedHelixScm = ''
    ;; Managed by rex-hx Home Manager module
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
  ''
  + lib.optionalString (cfg.helix.extraHelixScm != "") "\n${cfg.helix.extraHelixScm}\n";

  generatedInitScm = ''
    ;; Managed by rex-hx Home Manager module
    (require "rex-hx/rex.scm")
    (require "helix/keymaps.scm")

    (rex-configure! ${toSteel helixSettings})
    (rex-setup-navigation-keymaps! ${toSteel navKeymapOpts})
  ''
  + lib.optionalString (leaderSnippet != "") "\n${leaderSnippet}"
  + lib.optionalString (cfg.helix.extraInitScm != "") "\n${cfg.helix.extraInitScm}\n";

  rexSetupTable =
    pruneNulls {
      focus = normalizeDirKeymap cfg.rex.settings.focus;
      move = normalizeDirKeymap cfg.rex.settings.move;
      resize = normalizeDirKeymap cfg.rex.settings.resize;
      close = cfg.rex.settings.close;
      wrap = cfg.rex.settings.wrap;
      prevent_zoom_exit = cfg.rex.settings.preventZoomExit;
      resize_amount = cfg.rex.settings.resizeAmount;
      editor_names = cfg.rex.settings.editorNames;
      detect_process_group = cfg.rex.settings.detectProcessGroup;
    };

  luaModulePath = "${cfg.package}/share/rex-hx/rex/rex-hx.lua";

  generatedRexInitSnippet = ''
    -- Managed by rex-hx Home Manager module
    dofile(${escapeStr luaModulePath}).setup(${toLua rexSetupTable})
  '';

  generatedRexInitLua =
    generatedRexInitSnippet
    + lib.optionalString (cfg.rex.extraInitLua != "") "\n${cfg.rex.extraInitLua}\n";
in
{
  options.programs.rex-hx = {
    enable = lib.mkEnableOption "rex-hx Helix (Steel) plugin and companion Rex Lua module";

    package = lib.mkOption {
      type = lib.types.package;
      default = defaultRexHxPkg;
      defaultText = lib.literalExpression "inputs.rex-hx.packages.\${system}.rex-hx";
      description = "The rex-hx package providing Steel modules and rex/rex-hx.lua.";
    };

    installHelix = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Install Steel-enabled Helix (`helixPackage`) into `home.packages`.
        Leave disabled if you manage Helix through `programs.helix` (in which case
        set `programs.helix.package = inputs.rex-hx.packages.''${system}.helix-steel`).
      '';
    };

    helixPackage = lib.mkOption {
      type = lib.types.package;
      default = defaultHelixPkg;
      defaultText = lib.literalExpression "inputs.rex-hx.packages.\${system}.helix-steel";
      description = "Steel-enabled Helix package installed when `installHelix = true`.";
    };

    helix = {
      manageHelixScm = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Write `~/.config/helix/helix.scm` exporting all rex-hx commands.
          Set to `false` if you compose `config.programs.rex-hx.generated.helixScm` manually.
        '';
      };

      manageInitScm = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Write `~/.config/helix/init.scm` configuring rex-hx and its keymaps.
          Set to `false` if you compose `config.programs.rex-hx.generated.initScm` manually.
        '';
      };

      extraHelixScm = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional Steel code appended to `~/.config/helix/helix.scm`.";
      };

      extraInitScm = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional Steel code appended to `~/.config/helix/init.scm`.";
      };

      settings = {
        rexCmd = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Explicit path to the `rex` CLI (`null` uses `$REX_BIN_DIR/rex`, then `PATH`).";
        };
        wrap = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Wrap around Rex pane edges when focusing.";
        };
        preventZoomExit = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Keep zoomed Rex panes zoomed during directional navigation, swap, and resize.";
        };
        resizeAmount = lib.mkOption {
          type = lib.types.ints.between 1 99;
          default = 5;
          description = "Default Rex pane resize step percentage.";
        };
        timeout = lib.mkOption {
          type = lib.types.str;
          default = "2s";
          description = "Timeout passed to `rex --timeout`.";
        };
        runnerSplit = lib.mkOption {
          type = lib.types.enum [
            "below"
            "above"
            "left"
            "right"
          ];
          default = "below";
          description = "Split direction for the scratch runner pane.";
        };
        runnerRatio = lib.mkOption {
          type = lib.types.ints.between 1 99;
          default = 25;
          description = "Split size percentage for the scratch runner pane.";
        };
        runnerLabel = lib.mkOption {
          type = lib.types.str;
          default = "runner";
          description = "Rex block label used to tag and rediscover the runner pane.";
        };
        relayTarget = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Explicit Rex block ID, ID suffix, or label for coding-agent relay (`null` = auto-detect).";
        };
      };

      keymaps = {
        onlyInRex = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Only bind seamless navigation keys when Helix runs inside Rex (`$REX_BLOCK` set).";
        };
        modes = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "normal"
            "insert"
            "select"
          ];
          description = "Helix modes receiving seamless navigation keymaps.";
        };
        focus = lib.mkOption {
          type = dirKeymapType;
          default = true;
          description = "`true` (`C-h/j/k/l`), `false`, or `{ left, down, up, right }` keymap.";
        };
        swap = lib.mkOption {
          type = dirKeymapType;
          default = false;
          description = "`true` (`C-S-h/j/k/l`), `false`, or `{ left, down, up, right }` keymap.";
        };
        resize = lib.mkOption {
          type = dirKeymapType;
          default = false;
          description = "`true` (`C-A-h/j/k/l`), `false`, or `{ left, down, up, right }` keymap.";
        };
        close = lib.mkOption {
          type = lib.types.either (lib.types.enum [ false ]) lib.types.str;
          default = false;
          description = "`false` or Helix key string for smart close (e.g. `\"A-w\"`).";
        };
        leader = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Bind runner, relay, zoom, and health shortcuts under `<space><key>`.";
          };
          key = lib.mkOption {
            type = lib.types.str;
            default = "r";
            description = "Leader sub-prefix key under `<space>` (default `\"r\"`).";
          };
        };
      };
    };

    rex = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install `rex-hx.lua` to `~/.config/rex/rex-hx.lua`.";
      };

      manageInitLua = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Write `~/.config/rex/init.lua` calling `rex-hx.lua`'s `.setup(...)`.
          Defaults to `false` to avoid overwriting an existing Rex config; set to `true`
          or include `config.programs.rex-hx.generated.rexInitSnippet` in your own config.
        '';
      };

      extraInitLua = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional Lua appended to `~/.config/rex/init.lua` when `manageInitLua = true`.";
      };

      settings = {
        focus = lib.mkOption {
          type = dirKeymapType;
          default = mirrorDirOption (normalizeDirKeymap cfg.helix.keymaps.focus);
          defaultText = lib.literalExpression "mirrored from programs.rex-hx.helix.keymaps.focus";
          description = "Rex focus navigation bindings.";
        };
        move = lib.mkOption {
          type = dirKeymapType;
          default = mirrorDirOption (normalizeDirKeymap cfg.helix.keymaps.swap);
          defaultText = lib.literalExpression "mirrored from programs.rex-hx.helix.keymaps.swap";
          description = "Rex pane-swap bindings.";
        };
        resize = lib.mkOption {
          type = dirKeymapType;
          default = mirrorDirOption (normalizeDirKeymap cfg.helix.keymaps.resize);
          defaultText = lib.literalExpression "mirrored from programs.rex-hx.helix.keymaps.resize";
          description = "Rex pane-resize bindings.";
        };
        close = lib.mkOption {
          type = lib.types.either (lib.types.enum [ false ]) lib.types.str;
          default = mirrorCloseOption cfg.helix.keymaps.close;
          defaultText = lib.literalExpression "mirrored from programs.rex-hx.helix.keymaps.close";
          description = "Rex smart-close key binding (`false` or e.g. `\"alt+w\"`).";
        };
        wrap = lib.mkOption {
          type = lib.types.bool;
          default = cfg.helix.settings.wrap;
          defaultText = lib.literalExpression "config.programs.rex-hx.helix.settings.wrap";
          description = "Wrap around Rex pane edges on focus.";
        };
        preventZoomExit = lib.mkOption {
          type = lib.types.bool;
          default = cfg.helix.settings.preventZoomExit;
          defaultText = lib.literalExpression "config.programs.rex-hx.helix.settings.preventZoomExit";
          description = "Keep zoomed panes zoomed on directional focus/move/resize.";
        };
        resizeAmount = lib.mkOption {
          type = lib.types.ints.between 1 99;
          default = cfg.helix.settings.resizeAmount;
          defaultText = lib.literalExpression "config.programs.rex-hx.helix.settings.resizeAmount";
          description = "Pane resize step percentage.";
        };
        editorNames = lib.mkOption {
          type = lib.types.nullOr (lib.types.listOf lib.types.str);
          default = null;
          description = "Override process names treated as Helix (`null` uses built-in defaults including `.hx-wrapped`).";
        };
        detectProcessGroup = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Fall back to `ps` process-group inspection for non-exec wrapper processes (e.g. `nix-shell`).";
        };
      };
    };

    generated = {
      helixScm = lib.mkOption {
        type = lib.types.lines;
        readOnly = true;
        description = "Generated Steel content for `helix.scm` (useful when composing manually).";
      };
      initScm = lib.mkOption {
        type = lib.types.lines;
        readOnly = true;
        description = "Generated Steel content for `init.scm` (useful when composing manually).";
      };
      rexInitSnippet = lib.mkOption {
        type = lib.types.lines;
        readOnly = true;
        description = "Generated Lua snippet loading and configuring `rex-hx.lua`.";
      };
      luaModulePath = lib.mkOption {
        type = lib.types.path;
        readOnly = true;
        description = "Nix store path to `rex-hx.lua`.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    programs.rex-hx.generated = {
      helixScm = generatedHelixScm;
      initScm = generatedInitScm;
      rexInitSnippet = generatedRexInitSnippet;
      inherit luaModulePath;
    };

    home.packages = lib.mkIf cfg.installHelix [ cfg.helixPackage ];

    xdg.dataFile."steel/cogs/rex-hx".source = "${cfg.package}/share/rex-hx";

    xdg.configFile = lib.mkMerge [
      (lib.mkIf cfg.helix.manageHelixScm {
        "helix/helix.scm".text = generatedHelixScm;
      })
      (lib.mkIf cfg.helix.manageInitScm {
        "helix/init.scm".text = generatedInitScm;
      })
      (lib.mkIf cfg.rex.enable {
        "rex/rex-hx.lua".source = luaModulePath;
      })
      (lib.mkIf cfg.rex.manageInitLua {
        "rex/init.lua".text = generatedRexInitLua;
      })
    ];
  };
}
