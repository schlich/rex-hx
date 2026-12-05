#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

STEEL_BIN="${STEEL_BIN:-steel}"
LUA_BIN="${LUA_BIN:-lua}"

if ! command -v "$STEEL_BIN" >/dev/null 2>&1; then
  echo "error: '$STEEL_BIN' not found (run inside 'nix develop' or set STEEL_BIN)" >&2
  exit 1
fi
if ! command -v "$LUA_BIN" >/dev/null 2>&1; then
  echo "error: '$LUA_BIN' not found (run inside 'nix develop' or set LUA_BIN)" >&2
  exit 1
fi

echo "==> Checking Steel syntax for all .scm files..."
for f in cog.scm rex/core.scm tests/dump-lua-scripts.scm tests/test-core.scm; do
  "$STEEL_BIN" ast "$f" >/dev/null
  echo "  ok (ast): $f"
done

# Helix runtime modules import helix/core/* builtins only present inside the
# Steel-enabled Helix binary, so verify S-expression syntax via Steel's reader.
tmpread="$(mktemp --suffix=.scm)"
tmpjson="$(mktemp)"
trap 'rm -f "$tmpread" "$tmpjson"' EXIT
cat <<'EOF' > "$tmpread"
(define (check-file path)
  (let ([port (open-input-file path)])
    (let loop ([count 0])
      (let ([expr (read port)])
        (if (eof-object? expr)
            (begin
              (close-input-port port)
              count)
            (loop (+ count 1)))))))

(for-each (lambda (path)
            (let ([n (check-file path)])
              (displayln "  ok (read" n "forms):" path)))
          '("rex.scm" "rex/navigator.scm" "rex/runner.scm" "rex/relay.scm" "rex/health.scm"))
EOF
"$STEEL_BIN" "$tmpread"

echo "==> Running Steel unit tests..."
"$STEEL_BIN" tests/test-core.scm

echo "==> Dumping embedded Lua scripts and running Lua unit tests..."
"$STEEL_BIN" tests/dump-lua-scripts.scm > "$tmpjson"
"$LUA_BIN" tests/test_rex_lua.lua "$tmpjson"

if command -v rex >/dev/null 2>&1; then
  echo "==> Validating rex/rex-hx.lua with 'rex config check'..."
  REX_CONFIG=/dev/stdin rex config check <<EOF
dofile("$ROOT/rex/rex-hx.lua").setup({
  move = true,
  resize = true,
  close = "alt+w",
})
EOF
else
  echo "==> Skipping 'rex config check' (rex not on PATH)"
fi

echo "==> All checks passed!"
