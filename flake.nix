{
  description = "Helix (Steel) plugin and companion Rex Lua module for Rex terminal workspace integration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Keep mattwparas/helix's own nixpkgs lock so its pinned tree-sitter grammars
    # (e.g. tree-sitter-perl vs glibc 2.44 C23 bsearch) and Rust toolchain stay compatible.
    helix-steel.url = "github:mattwparas/helix/steel-event-system";
  };

  outputs =
    {
      self,
      nixpkgs,
      helix-steel,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f {
            inherit system;
            pkgs = nixpkgs.legacyPackages.${system};
          }
        );

      mkRexHx =
        pkgs:
        pkgs.stdenvNoCC.mkDerivation {
          pname = "rex-hx";
          version = "0.1.0";
          src = self;
          dontBuild = true;
          installPhase = ''
            runHook preInstall
            mkdir -p "$out/share/rex-hx/rex"
            cp cog.scm rex.scm LICENSE README.md "$out/share/rex-hx/"
            cp rex/*.scm rex/*.lua "$out/share/rex-hx/rex/"
            runHook postInstall
          '';
          passthru = {
            luaModule = "share/rex-hx/rex/rex-hx.lua";
          };
          meta = {
            description = "Helix (Steel) plugin for the Rex terminal workspace";
            license = pkgs.lib.licenses.mit;
            platforms = pkgs.lib.platforms.all;
          };
        };

      mkHelixWithRex =
        {
          pkgs,
          helixPkg,
          rexHxPkg,
        }:
        pkgs.runCommand "helix-with-rex-${helixPkg.version}"
          {
            inherit (helixPkg) version meta;
            passthru = {
              inherit (helixPkg) unwrapped grammars;
              rex-hx = rexHxPkg;
            };
          }
          ''
            cp -r ${helixPkg.unwrapped} "$out"
            chmod -R u+w "$out"
            mkdir -p "$out/libexec/helix/runtime"
            ln -s ${helixPkg.runtimeDir}/* "$out/libexec/helix/runtime/"
            ln -s "${rexHxPkg}/share/rex-hx" "$out/libexec/helix/runtime/rex-hx"
            for f in "$out"/bin/*; do
              mv "$f" "$out/libexec/helix/"
              ln -s "../libexec/helix/$(basename "$f")" "$f"
            done
          '';

      hmModule = import ./nix/home-manager.nix self;
    in
    {
      packages = forAllSystems (
        { system, pkgs }:
        let
          rex-hx = mkRexHx pkgs;
          helixSteelPkg = helix-steel.packages.${system}.helix;
          helix-with-rex = mkHelixWithRex {
            inherit pkgs;
            helixPkg = helixSteelPkg;
            rexHxPkg = rex-hx;
          };
        in
        {
          default = rex-hx;
          inherit rex-hx helix-with-rex;
          helix-steel = helixSteelPkg;
        }
      );

      overlays = {
        rex-hx = final: _prev: {
          rex-hx = self.packages.${final.stdenv.hostPlatform.system}.rex-hx;
          helix-steel = self.packages.${final.stdenv.hostPlatform.system}.helix-steel;
          helix-with-rex = self.packages.${final.stdenv.hostPlatform.system}.helix-with-rex;
        };
        default = self.overlays.rex-hx;
      };

      homeManagerModules = {
        rex-hx = hmModule;
        default = hmModule;
      };

      devShells = forAllSystems (
        { pkgs, ... }:
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.steel
              pkgs.lua
            ];
          };
        }
      );

      checks = forAllSystems (
        { system, pkgs }:
        let
          evalHm =
            extraConfig:
            nixpkgs.lib.evalModules {
              specialArgs = { inherit pkgs; };
              modules = [
                (
                  { lib, ... }:
                  {
                    options = {
                      home.packages = lib.mkOption {
                        type = lib.types.listOf lib.types.package;
                        default = [ ];
                      };
                      xdg.dataFile = lib.mkOption {
                        type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
                        default = { };
                      };
                      xdg.configFile = lib.mkOption {
                        type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
                        default = { };
                      };
                    };
                  }
                )
                hmModule
                extraConfig
              ];
            };

          hmTestEval = evalHm {
            programs.rex-hx = {
              enable = true;
              helix = {
                settings = {
                  wrap = false;
                  resizeAmount = 8;
                  runnerSplit = "right";
                  runnerRatio = 35;
                };
                keymaps = {
                  focus = {
                    left = "A-h";
                    down = "A-j";
                    up = "A-k";
                    right = "A-l";
                  };
                  swap = true;
                  resize = true;
                  close = "A-w";
                };
              };
              rex.manageInitLua = true;
            };
          };

          helixScmFile = pkgs.writeText "helix.scm" hmTestEval.config.xdg.configFile."helix/helix.scm".text;
          initScmFile = pkgs.writeText "init.scm" hmTestEval.config.xdg.configFile."helix/init.scm".text;
          initLuaFile = pkgs.writeText "init.lua" hmTestEval.config.xdg.configFile."rex/init.lua".text;
        in
        {
          tests = pkgs.runCommand "rex-hx-tests" {
            src = self;
            nativeBuildInputs = [
              pkgs.steel
              pkgs.lua
            ];
          } ''
            cp -r "$src" work
            chmod -R u+w work
            cd work
            export HOME="$TMPDIR"
            export STEEL_HOME="$TMPDIR/steel"
            bash tests/run.sh
            touch "$out"
          '';

          home-manager-eval = pkgs.runCommand "rex-hx-hm-eval" {
            nativeBuildInputs = [
              pkgs.steel
              pkgs.lua
            ];
          } ''
            export HOME="$TMPDIR"
            export STEEL_HOME="$TMPDIR/steel"

            # Verify generated helix.scm and init.scm are valid Steel S-expressions
            cat <<'EOF' > check_scm.scm
            (define (read-all path)
              (let ([p (open-input-file path)])
                (let loop ([n 0])
                  (let ([e (read p)])
                    (if (eof-object? e)
                        (begin (close-input-port p) n)
                        (loop (+ n 1)))))))
            (displayln "helix.scm forms:" (read-all "${helixScmFile}"))
            (displayln "init.scm forms:" (read-all "${initScmFile}"))
            EOF
            steel check_scm.scm

            # Verify generated init.lua loads rex-hx.lua and mirrors Helix keymaps
            cat <<'EOF' > check_lua.lua
            local bound = {}
            local actions = {}
            _G.rex = {
              bind = function(k, fn) bound[k] = fn end,
              unbind = function() end,
              action = function(spec) actions[spec.name] = spec end,
            }
            dofile("${initLuaFile}")
            assert(bound["alt+h"], "expected mirrored focus left binding alt+h")
            assert(bound["alt+j"], "expected mirrored focus down binding alt+j")
            assert(bound["alt+k"], "expected mirrored focus up binding alt+k")
            assert(bound["alt+l"], "expected mirrored focus right binding alt+l")
            assert(bound["ctrl+shift+h"], "expected mirrored move left binding ctrl+shift+h")
            assert(bound["ctrl+alt+h"], "expected mirrored resize left binding ctrl+alt+h")
            assert(bound["alt+w"], "expected mirrored close binding alt+w")
            assert(actions["rex_hx_focus"], "expected rex_hx_focus action")
            assert(actions["rex_hx_move"], "expected rex_hx_move action")
            assert(actions["rex_hx_resize"], "expected rex_hx_resize action")
            print("Home Manager generated init.lua verified!")
            EOF
            lua check_lua.lua

            touch "$out"
          '';
        }
      );
    };
}
