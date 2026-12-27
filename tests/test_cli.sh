#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
repo_root="$(pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/lua2nix-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Generate into another directory: path rewriting and deterministic output.
mkdir -p "$tmp/out" "$tmp/build"
./bin/lua2nix examples/configuration.lua -o "$tmp/out/configuration.nix" >/dev/null
sha1="$(sha256sum "$tmp/out/configuration.nix" | cut -d' ' -f1)"
./bin/lua2nix examples/configuration.lua -o "$tmp/out/configuration.nix" >/dev/null
sha2="$(sha256sum "$tmp/out/configuration.nix" | cut -d' ' -f1)"
[ "$sha1" = "$sha2" ] || fail "generated output is not deterministic"

# Generated imports should be rewritten relative to the output directory.
grep -q 'hardware-configuration.nix' "$tmp/out/configuration.nix" \
  || fail "rewritten hardware-configuration path missing"

# Golden-file comparison against checked-in generated Nix.
./bin/lua2nix tests/fixtures/symbolic.lua -o "$tmp/symbolic.nix" >/dev/null
diff -u tests/golden/symbolic.nix "$tmp/symbolic.nix" >/dev/null \
  || fail "generated symbolic output differs from tests/golden/symbolic.nix"

# --check succeeds when current.
./bin/lua2nix examples/configuration.lua -o "$tmp/out/configuration.nix" --check >/dev/null \
  || fail "--check should succeed for up-to-date output"

# --check fails for missing output.
if ./bin/lua2nix examples/configuration.lua -o "$tmp/missing.nix" --check >/dev/null 2>&1; then
  fail "--check should fail when output is missing"
fi

# --check fails for stale output and leaves it untouched.
printf '\n# stale\n' >> "$tmp/out/configuration.nix"
stale_before="$(cat "$tmp/out/configuration.nix")"
if ./bin/lua2nix examples/configuration.lua -o "$tmp/out/configuration.nix" --check >/dev/null 2>&1; then
  fail "--check should fail for stale output"
fi
stale_after="$(cat "$tmp/out/configuration.nix")"
[ "$stale_before" = "$stale_after" ] || fail "--check modified stale output"

# --check cannot be combined with stdout output.
if ./bin/lua2nix examples/configuration.lua -o - --check >/dev/null 2>&1; then
  fail "--check should reject stdout output"
fi

# CLI imports Lua fragments relative to the config file.
./bin/lua2nix examples/home-manager.lua -o "$tmp/home-manager.nix" >/dev/null
grep -q 'userName = "Pigeon";' "$tmp/home-manager.nix" \
  || fail "imported Home Manager fragment was not generated"

# Rebuild wrapper regenerates first, then runs the given command.
marker="$tmp/rebuilt"
./bin/lua2nix-rebuild examples/home-manager.lua -o "$tmp/rebuild.nix" -- \
  sh -c 'test -f "$1" && printf rebuilt > "$2"' sh "$tmp/rebuild.nix" "$marker"
[ -f "$marker" ] || fail "rebuild wrapper did not run rebuild command after generating"

# Stdin input: file output, stdout output, imports relative to cwd, and
# missing output error.
printf 'local nix = require("lua2nix")\nlocal pkgs = nix.arg("pkgs")\nreturn { environment = { systemPackages = nix.list { pkgs.hello } }; }\n' \
  | ./bin/lua2nix - -o "$tmp/stdin.nix" >/dev/null
grep -Fq 'pkgs.hello' "$tmp/stdin.nix" || fail "stdin config was not generated"

printf 'local nix = require("lua2nix")\nreturn { p = nix.path("./local.nix") };\n' \
  | ./bin/lua2nix - -o - > "$tmp/stdin-stdout.nix"
grep -Fq 'p = ./local.nix;' "$tmp/stdin-stdout.nix" \
  || fail "stdin stdout output or path resolution failed"

if printf 'return { }\n' | ./bin/lua2nix - >/dev/null 2>"$tmp/stdin-missing.err"; then
  fail "stdin input without -o should fail"
fi
grep -Fq 'no output path' "$tmp/stdin-missing.err" \
  || fail "stdin input without -o should report missing output"

mkdir -p "$tmp/stdin-project"
printf 'return { value = 42 }\n' > "$tmp/stdin-project/helper.lua"
(
  cd "$tmp/stdin-project"
  printf 'local nix = require("lua2nix")\nlocal imported = nix.import("helper.lua")\nlocal required = require("helper")\nreturn { imported = imported.value, required = required.value };\n' \
    | "$repo_root/bin/lua2nix" - -o -
) > "$tmp/stdin-import.nix"
grep -Fq 'imported = 42;' "$tmp/stdin-import.nix" \
  || fail "stdin nix.import relative to cwd failed"
grep -Fq 'required = 42;' "$tmp/stdin-import.nix" \
  || fail "stdin require relative to cwd failed"

# Error diagnostics: input file, line/stack trace, and conversion path.
cat > "$tmp/bad-runtime.lua" <<'LUA'
local function boom()
  error("kaboom")
end
boom()
LUA
if ./bin/lua2nix "$tmp/bad-runtime.lua" -o "$tmp/bad.nix" >/dev/null 2>"$tmp/bad-runtime.err"; then
  fail "runtime error config should fail"
fi
grep -Fq 'error while evaluating' "$tmp/bad-runtime.err" \
  || fail "runtime error should identify evaluation phase"
grep -Fq 'bad-runtime.lua:2:' "$tmp/bad-runtime.err" \
  || fail "runtime error should include input file and line"
grep -Fq 'stack traceback' "$tmp/bad-runtime.err" \
  || fail "runtime error should include stack traceback"

cat > "$tmp/bad-convert.lua" <<'LUA'
local nix = require("lua2nix")
return { foo = { bar = { "ok", function() end } } }
LUA
if ./bin/lua2nix "$tmp/bad-convert.lua" -o "$tmp/bad.nix" >/dev/null 2>"$tmp/bad-convert.err"; then
  fail "conversion error config should fail"
fi
grep -Fq 'error while rendering' "$tmp/bad-convert.err" \
  || fail "conversion error should identify rendering phase"
grep -Fq 'foo.bar[2]' "$tmp/bad-convert.err" \
  || fail "conversion error should include attribute path"

if ./bin/lua2nix "$tmp/does-not-exist.lua" -o "$tmp/missing.nix" >/dev/null 2>"$tmp/load.err"; then
  fail "missing input file should fail"
fi
grep -Fq 'cannot load' "$tmp/load.err" \
  || fail "load error should be reported"

# Parse generated Nix and repo Nix files with nix-instantiate when available.
if command -v nix-instantiate >/dev/null 2>&1; then
  parse_flags=()
  if [ -n "${LUA2NIX_NIX_STORE:-}" ]; then
    parse_flags=(--store "$LUA2NIX_NIX_STORE")
  elif ! nix-instantiate --parse --expr '1' >/dev/null 2>&1; then
    mkdir -p "$tmp/nixstore"
    parse_flags=(--store "$tmp/nixstore")
  fi
  parse_file() {
    local file="$1"
    nix-instantiate "${parse_flags[@]}" --parse --expr "$(cat "$file")" >/dev/null \
      || fail "nix-instantiate --parse failed for $file"
  }
  parse_file "$tmp/out/configuration.nix"
  parse_file "$tmp/home-manager.nix"
  parse_file "$tmp/symbolic.nix"
  parse_file "$tmp/stdin.nix"
  parse_file tests/golden/symbolic.nix
  parse_file flake.nix
  parse_file package.nix
  parse_file shell.nix
else
  echo "note: nix-instantiate not found; skipping Nix parse checks" >&2
fi

# The library and CLI should also work on Lua 5.4 (Nixpkgs' default Lua).
if command -v lua5.4 >/dev/null 2>&1; then
  lua5.4 bin/lua2nix examples/configuration.lua -o "$tmp/lua54.nix" >/dev/null
  grep -q 'hostName = "pigeon";' "$tmp/lua54.nix" \
    || fail "CLI failed under Lua 5.4"
fi

echo "all CLI tests passed"
