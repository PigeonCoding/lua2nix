# TODO

Goal: configure a Nix system (NixOS, Home Manager, and optionally flake-level
config) from Lua by running Lua as a config-time generator and emitting Nix
expressions/modules.

Approach: execute real Lua (no Lua interpreter in Nix eval) and build a Nix AST
from Lua values + symbolic Nix expressions.

## Milestone 1 — Concrete values to Nix (done)

- [x] Lua string -> Nix string with escaping (`\"`, `\\`, `\n`, `\t`, `${`)
- [x] Lua number -> Nix int/float (reject NaN/inf)
- [x] Lua boolean -> Nix boolean
- [x] Lua nested table -> Nix attrset with sorted keys
- [x] Lua contiguous array table -> Nix list
- [x] Reject mixed array/attribute tables
- [x] Reject sparse array-like tables
- [x] Reject cyclic tables
- [x] Quote non-identifier / keyword attr names
- [x] Wrap returned table as `{ config, lib, pkgs, ... }@args: ...`
- [x] CLI: `bin/lua2nix <file.lua>` writes `<file>.nix` or `-o -` to stdout
- [x] Basic Lua unit tests
- [x] Validate generated example with `nix-instantiate --parse`

## Milestone 2 — Symbolic Nix values (done)

- [x] Nix expression AST node representation
- [x] `nix.arg(name)` for module arguments (`config`, `lib`, `pkgs`, `inputs`, ...)
- [x] Module wrapper handling for arbitrary extra args via `@args`
- [x] Symbolic attribute selection: `pkgs.git`, `pkgs["foo-bar"]`
- [x] Symbolic function application: `lib.mkIf(cond, value)`, `pkgs.stdenv.mkDerivation{...}`
- [x] `nix.raw(code)` escape hatch
- [x] `nix.path("./relative/file.nix")` for Nix path literals
- [x] `nix.null` explicit Nix `null` value
- [x] `nix.list{...}` explicit list constructor (needed for empty list)
- [x] `nix.attrs{...}` explicit attrset constructor
- [x] Rendering parentheses/precedence for selection and application
- [x] Disallow accidental Lua operations on symbolic nodes where unsupported
- [x] Tests for symbolic refs/selection/application/raw/path
- [x] Evaluate generated module with dummy Nix module args using `nix-instantiate --eval`

## Milestone 3 — Control flow and expressions (done)

- [x] `nix.if_condition(cond, then_value, else_value)` (alias `nix.if_`)
- [x] `nix.fn("arg", function(arg) ... end)` for Nix lambdas (curried params)
- [x] Symbolic binary ops: `+`, `-`, `*`, `/`
- [x] Symbolic comparisons: `nix.eq`, `nix.ne`, `nix.lt`, `nix.le`, `nix.gt`, `nix.ge`
- [x] Symbolic boolean ops: `nix.and_`, `nix.or_`, `nix.not_`
- [x] Symbolic string concatenation (`+` via Lua `..` or helper)
- [x] Symbolic list concatenation (`++`) helper (`nix.list_concat`)
- [x] Symbolic attrset update (`//`) helper (`nix.update`)
- [x] Document that Lua `and`/`or`/`not`/`==`/`<` are generation-time only
- [x] Convenience wrappers for common module helpers (`lib.mkIf` etc. already work through symbolic proxies)
- [x] Rendering parentheses/precedence for operators, conditionals, and lambdas
- [x] Tests for lambdas, if, operators, list/attrset ops

## Milestone 4 — Modules, imports, and files (done)

- [x] Support returning multiple Nix modules from one Lua file (wrapped in `imports`)
- [x] Support `nix.module(body)` explicit wrapper
- [x] Support importing other Lua modules/files at generation time (`nix.import` + `require`)
- [x] Generated `imports = [ ... ]` with Nix paths
- [x] Resolve `nix.path` values relative to the Lua config/output file
- [x] Home Manager module output example (`examples/home-manager.lua`)
- [x] NixOS module output example with `hardware-configuration.nix`
- [x] Support `inputs` from flakes via `specialArgs`/`extraSpecialArgs`
- [ ] Optional: generate flake-level config/hosts list from Lua (manual flake wiring documented)
- [x] Optional: document manual flake wiring (see Milestone 5)

## Milestone 5 — Flake / rebuild integration (done)

- [x] Example `flake.nix` importing generated Nix module
- [x] Provide Nix package/shell for Lua runtime + lua2nix (`package.nix`, `shell.nix`, flake outputs)
- [x] CLI option to check generated output is up to date (`--check`)
- [x] Rebuild wrapper that runs lua2nix before `nixos-rebuild`/home-manager (`bin/lua2nix-rebuild`)
- [x] Decide and document workflow:
  - [x] pre-generated/committed `.nix` output (default, simple, pure flake)
  - [x] optional IFD mode (generate during Nix evaluation) with tradeoff docs
- [x] Ensure generated files are deterministic for clean diffs

## Milestone 6 — Diagnostics, testing, and polish (done)

- [x] Better Lua error messages with input file and stack trace
- [x] Conversion errors include attribute path (e.g. `foo.bar[2]`)
- [x] CLI handles stdin (`-`) and missing output consistently
- [x] Golden-file tests for generated Nix (`tests/golden/symbolic.nix`)
- [x] Run generated Nix through `nix-instantiate --parse` in test script
- [x] Add test runner script (`./test`)
- [x] Test on Lua 5.4 (Nixpkgs default) in addition to local Lua version
- [x] Add `.luarc.json` or type stubs for editor completion if useful
- [x] Document supported Lua/Nix feature mapping and escape hatches

## Milestone 7 — Advanced / stretch (core done)

- [x] `nix.fn` with attrset-pattern arguments
- [x] `nix.let` / `nix.with` raw AST builders
- [x] `nix.var(name)` for let/with/rec/pattern-bound identifiers
- [x] Nix string interpolation helper with embedded expressions
- [x] Nix `rec` attrsets support
- [x] `inherit` emission support
- [x] Nix derivation/package helper DSL on top of `pkgs.stdenv.mkDerivation`
- [x] Reusable `nix.wrap_program` (`wrapProgram`/`makeWrapper`) wrapper helper
- [x] Chained dotted config assignment via auto-vivifying `nix.config()` table
- [x] Overlay helpers using `nix.fn("final", ...)` / `prev`
- [x] Dynamic attribute names (`nix.dynamic_key(expr)`)
- [ ] Source maps / line references to original Lua file in generated Nix comments (deferred; runtime errors include Lua file/line)
- [x] Pretty-printer options (compact vs expanded, configurable indent)
- [x] Nix formatting integration (`nixfmt`/`alejandra`) optional
- [x] Lua config modules with helper libraries and documented patterns

## Explicitly out of scope

- Running a Lua interpreter inside pure Nix evaluation
- Faithful translation of arbitrary Lua programs
- Lua `io`, `os`, `debug`, `coroutine`, `goto`, FFI, metatables, or dynamic `load`
- Translating Lua stdlib/pattern matching to Nix language semantics
- Reimplementing Nixpkgs/module system in Lua; Lua generates Nix and Nix does the Nix work
