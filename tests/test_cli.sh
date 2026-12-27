#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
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

echo "all CLI tests passed"
