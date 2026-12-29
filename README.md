# lua2nix

Configure Nix systems from Lua.

Current progress: **milestone 7** (advanced AST builders, compact/formatting
options, helper-library patterns, modules, Lua imports, flake wiring, packaging,
diagnostics, and test coverage). Lua runs as a config-time generator and emits
a NixOS/Home Manager module.

## Usage

```sh
./bin/lua2nix examples/configuration.lua
# writes examples/configuration.nix

./bin/lua2nix examples/home-manager.lua
# writes examples/home-manager.nix

./bin/lua2nix examples/configuration.lua -o -
# print Nix to stdout

./bin/lua2nix examples/configuration.lua --check
# verify the generated file is up to date without writing it

./bin/lua2nix examples/configuration.lua -o - --compact
# compact single-line output

./bin/lua2nix examples/configuration.lua -o /tmp/formatted.nix --format
# format generated Nix with nixfmt (or --formatter <command>)

printf 'return { services.openssh.enable = true }\n' | ./bin/lua2nix - -o -
# read Lua from stdin; -o is required (use -o - for stdout)
```

## Example

```lua
local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")
local lib = nix.arg("lib")

local packages = { pkgs.git, pkgs.neovim, pkgs.firefox }
for _, name in ipairs({ "ripgrep", "fd" }) do
  packages[#packages + 1] = pkgs[name]
end

local cfg = nix.config()

cfg.imports = nix.list {
  nix.path("./hardware-configuration.nix"),
}
cfg.networking.hostName = "pigeon"
cfg.boot.loader["systemd-boot"].enable = lib.mkDefault(true)
cfg.environment.systemPackages = nix.list(packages)
cfg.services.openssh.enable = true
cfg.system.stateVersion = "25.05"

return cfg
```

Generated Nix (abridged):

```nix
{ lib, pkgs, ... }:
{
  boot = {
    loader = {
      systemd-boot = {
        enable = lib.mkDefault true;
      };
    };
  };
  environment = {
    systemPackages = [
      pkgs.git
      pkgs.neovim
      pkgs.firefox
    ];
  };
  # ...
}
```

## API

### Symbolic Nix values

- `nix.arg(name)` — reference a module argument.
  - `config`, `lib`, `pkgs` reference the standard module params directly.
  - Other names (e.g. `inputs`) use `args.<name>`; pass them via
    `specialArgs` (NixOS) or `extraSpecialArgs` (Home Manager).
- `expr.attr` / `expr["attr"]` — symbolic attribute selection (`pkgs.git`).
- `fn(a, b)` on a symbolic function — Nix function application
  (`lib.mkIf cond value`).
- `nix.raw(code)` — insert a raw Nix expression (escape hatch).
- `nix.path(path)` — emit a Nix path literal (`./hardware-configuration.nix`).
- `nix.null` — explicit Nix `null`.
- `nix.list(values)` — force a Lua array table to a Nix list, including empty
  lists.
- `nix.attrs(values)` — force a Lua table to a Nix attrset (rejects array-like
  tables).
- `nix.config()` — return a mutable config table that auto-creates nested
  tables on access, allowing chained assignments instead of deeply nested
  table literals:

  ```lua
  local cfg = nix.config()
  cfg.services.displayManager.sddm.enable = true
  cfg.networking.hostName = "pigeon"
  return cfg
  ```

### Expressions

- Lua `+`, `-`, `*`, `/`, unary `-` on symbolic values map to Nix operators.
- Lua `..` maps to Nix `+` (string concatenation).
- `nix.eq/ne/lt/le/gt/ge(a, b)` — symbolic comparisons.
- `nix.and_/or_(a, b)` and `nix.not_(a)` — symbolic boolean operators.
- `nix.if_condition(cond, then_value, else_value)` (alias `nix.if_`) — Nix
  `if ... then ... else ...`.
- `nix.var("name")` — reference an identifier bound in the surrounding Nix
  scope (a `nix.let` binding, a `nix.with` scope member, a `rec` attrset
  attribute, or a pattern parameter).
- `nix.fn(name_or_names, callback)` — build a Nix lambda.
  - `nix.fn("x", function(x) return x + 1 end)` → `x: x + 1`
  - `nix.fn({"a", "b"}, function(a, b) ... end)` → `a: b: ...`
  - The callback runs at generation time and receives symbolic parameter nodes.
- `nix.fn(spec, callback)` — build a Nix attrset-pattern lambda. `spec` accepts:
  - `params`: array of parameter names or `{ name = "...", default = ... }`
    entries. A `default` may be a value or a function receiving a name→node
    table (for defaults that reference other parameters).
  - `ellipsis = true` to allow extra attributes (`...`).
  - `bind = "args"` to bind the whole argument set (`{ ... }@args:`); the
    callback receives the bound node as its final argument.
- `nix.let(bindings, body)` (alias `nix.let_`) — Nix `let ... in ...`.
- `nix.with(scope, body)` — Nix `with scope; body`.
- `nix.interpolate(...)` — Nix double-quoted string with embedded expressions;
  string arguments are literal text, other arguments become `${...}`.
- `nix.rec_attrs(table)` (alias `nix.rec`) — Nix `rec { ... }` attrset.
- `nix.inherit(source)` — use as an attrset or `let` value to emit
  `inherit name;` (`nix.inherit()`) or `inherit (source) name;`
  (`nix.inherit(expr)`), using the Lua table key as the attribute name.
- `nix.dynamic_key(expr)` — use as a Lua table key to emit `${expr} = value;`.
- `nix.overlay(function(final, prev) ... end)` — `final: prev: ...` overlay
  lambda.
- `nix.mk_derivation(pkgs, attrs)` (alias `nix.mkDerivation`) — convenience
  wrapper for `pkgs.stdenv.mkDerivation attrs`.
- `nix.wrap_program(pkgs, program, opts)` (alias `nix.wrapProgram`) — build a
  reusable package wrapper around an executable using Nixpkgs `makeWrapper`
  (`pkgs.symlinkJoin` + `wrapProgram`). `program` is a package attribute name or
  a symbolic package expression; pass `binary` when it cannot be inferred from
  the package name. Options:
  - `name` — wrapped package name (default `<binary>-wrapped`).
  - `binary` / `bin` — executable in `$out/bin` to wrap.
  - `path` / `runtimeInputs` — packages added to `PATH` via
    `--prefix PATH : ${pkgs.lib.makeBinPath [...]}`. Entries may be symbolic
    packages or package attribute names.
  - `env` / `set` — table of environment variables emitted as `--set KEY VALUE`.
  - `unset` — string or array of environment variable names emitted as
    `--unset KEY`.
  - `flags` / `addFlags` — string or array of extra CLI flags emitted as
    `--add-flags`.

  This makes it easy to keep one reusable Lua module per customized program and
  use it from multiple system configs. See `examples/programs/git.lua`, which is
  shared by both `examples/configuration.lua` and `examples/home-manager.lua`:

  ```lua
  -- programs/git.lua
  local nix = require("lua2nix")
  local pkgs = nix.arg("pkgs")

  return nix.wrap_program(pkgs, "git", {
    path = { pkgs.openssh };
    env = { GIT_PAGER = "cat" };
    flags = { "--no-pager" };
  })
  ```

  ```lua
  -- configuration.lua
  local nix = require("lua2nix")
  local pkgs = nix.arg("pkgs")
  local git = require("programs.git")

  return {
    environment = {
      systemPackages = nix.list { git, pkgs.firefox };
    };
  }
  ```
- `nix.concat(...)` — fold string/number concatenation with Nix `+`.
- `nix.list_concat(...)` — fold list concatenation with Nix `++`.
- `nix.update(...)` — fold attrset update with Nix `//`.

**Important:** Lua `and`, `or`, `not`, `==`, `~=`, `<`, `<=`, `>`, `>=`
operate on generation-time Lua values and cannot overload symbolic Nix
expressions (`<`/`<=` metamethods are coerced to booleans by Lua, and `==`
does not dispatch for mixed types). Use the `nix.*` helpers for symbolic
logic and comparisons.

Plain Lua values still work: strings, numbers, booleans, tables (attrset/list),
and arrays. Loops/functions/conditionals in Lua run at generation time.

### Modules, imports, and paths

- Returning a table produces a single module. The generated module header only
  includes module arguments that the body actually references (`config`, `lib`,
  `pkgs`), plus `@args` when extra arguments are used.
- Returning an array of modules (or `nix.list { ... }`) produces a wrapper
  module whose `imports` contains each generated module.
- `nix.module(body)` wraps a body explicitly; useful inside module lists.
- `nix.import(path, ...)` runs another Lua file at generation time and returns
  its results. Relative paths resolve against the file currently executing.
  The CLI also adds the config directory to `package.path`, so regular
  `require("module")` works for sibling Lua modules.
- `nix.merge(...)` (alias `nix.import_merge(...)`) deep-merges config/module
  tables into one output module. String arguments are Lua file paths imported
  and merged at generation time (relative to the current file), so compiling
  only the main file also compiles everything it merges. Attribute sets merge
  recursively, array values and `nix.list` values concatenate, and later
  non-table values override earlier ones:

  ```lua
  -- main.lua
  local nix = require("lua2nix")
  return nix.merge({
    networking = { hostName = "pigeon" };
  }, "fragments/git.lua", "fragments/ssh.lua")
  ```

  `./bin/lua2nix main.lua` writes a single `main.nix` with the merged contents;
  no separate fragment compilation or generated import of Lua fragments is
  needed.
- `nix.path("...")` paths are written relative to the Lua file that created
  them and rewritten relative to the generated Nix file's directory. Absolute
  paths are left unchanged.
- For flake inputs, pass `inputs` (or selected inputs) through
  `specialArgs = { inherit inputs; };` in `nixosSystem`, or
  `extraSpecialArgs = { inherit inputs; };` in Home Manager; then use
  `nix.arg("inputs")` in Lua.

### Home Manager

The generated module format works for both NixOS and Home Manager. See
`examples/home-manager.lua` and `examples/configuration.lua`.

### Lua helper libraries

Because configs are real Lua programs, shared helpers can live in ordinary Lua
modules next to the config. The CLI adds the config directory to `package.path`,
so `require("helpers")` loads `helpers.lua` (or `helpers/init.lua`).

```lua
-- helpers.lua
local nix = require("lua2nix")
local M = {}

function M.systemPackages(pkgs, names)
  local packages = {}
  for _, name in ipairs(names) do
    packages[#packages + 1] = pkgs[name]
  end
  return nix.list(packages)
end

return M
```

```lua
-- config.lua
local nix = require("lua2nix")
local helpers = require("helpers")
local pkgs = nix.arg("pkgs")

return {
  environment = {
    systemPackages = helpers.systemPackages(pkgs, { "git", "ripgrep" });
  };
}
```

Ordinary helper libraries can use `require`. See `examples/programs/git.lua` for
a shared per-program module loaded this way. Use `nix.import("fragment.lua")`
when the helper is a Lua config fragment returning a module or value.

## Rendering options

`lua2nix.render(value, opts)` and `lua2nix.render_module(value, opts)` accept:

- `compact = true` — emit single-line Nix (`{ a = 1; b = [ 1 2 ]; }`).
- `indent = N` — number of spaces per indentation level (default `2`).
- `input_dir` / `output_dir` — base directories for relative path rewriting.

CLI flags:

- `--compact` — compact single-line output.
- `--format` — pipe the generated module through `nixfmt` (or the command
  given with `--formatter <command>`). Formatting is optional and external;
  `package.nix` does not depend on `nixfmt`. `--check` compares the formatted
  output when combined with `--format`.

## Diagnostics and errors

- Lua config runtime errors are reported with the input file (or `stdin`),
  line number, and stack traceback.
- Rendering/conversion errors include the Lua table path, for example:

```text
lua2nix: cannot convert Lua value at foo.bar[2]: cannot convert Lua value of type function to Nix
```

  Paths use `.name` for identifiers and `["..."]` for keys that are not plain
  Nix identifiers.
- Missing input files, missing output paths for stdin, and stale `--check`
  output produce explicit errors and non-zero exit codes.
- The CLI reads Lua from stdin with `-`; `-o` is required in that mode because
  there is no input filename to derive an output path from.

## Lua/Nix feature mapping

| Lua / lua2nix | Generated Nix |
| --- | --- |
| strings, numbers, booleans | strings, integers/floats, booleans |
| array table / `nix.list { ... }` | list `[ ... ]` |
| string-keyed table / `nix.attrs { ... }` | attrset `{ ... }` |
| `nix.config()` chained assignment | nested attrsets |
| `nix.null` | `null` |
| `nix.path("./file.nix")` | path literal, rewritten relative to output |
| `nix.arg("pkgs")` | `pkgs` (or `args.<name>` for extra args) |
| `pkgs.git` / `pkgs["foo-bar"]` | `pkgs.git` / `pkgs.foo-bar` |
| `lib.mkIf(cond, value)` | `lib.mkIf cond value` |
| Lua `+`, `-`, `*`, `/`, unary `-`, `..` on symbolic values | Nix `+`, `-`, `*`, `/`, unary `-`, string `+` |
| `nix.eq/ne/lt/le/gt/ge` | `==`, `!=`, `<`, `<=`, `>`, `>=` |
| `nix.and_/or_/not_` | `&&`, `||`, `!` |
| `nix.concat`, `nix.list_concat`, `nix.update` | `+`, `++`, `//` |
| `nix.if_condition` / `nix.if_` | `if ... then ... else ...` |
| `nix.fn("x", function(x) ... end)` | lambda `x: ...` |
| `nix.fn({ params = ..., ellipsis = ..., bind = ... }, fn)` | attrset-pattern lambda `{ a, b ? default, ... }@args: ...` |
| `nix.var("x")` | Nix identifier `x` |
| `nix.let(bindings, body)` / `nix.with(scope, body)` | `let ... in ...` / `with ...; ...` |
| `nix.interpolate("a", expr, "b")` | `"a${expr}b"` |
| `nix.rec_attrs { ... }` / `nix.rec { ... }` | `rec { ... }` |
| `nix.inherit(source)` as a binding value | `inherit name;` / `inherit (source) name;` |
| `nix.dynamic_key(expr)` as a table key | `${expr} = value;` |
| `nix.overlay(fn)` | `final: prev: ...` |
| `nix.mk_derivation(pkgs, attrs)` | `pkgs.stdenv.mkDerivation attrs` |
| `nix.wrap_program(pkgs, program, opts)` | `pkgs.symlinkJoin { ... postBuild = "wrapProgram ..."; }` |
| table / list of module tables | module wrapper with `imports` |
| `nix.import("file.lua")` / `require` | runs Lua at generation time (no Nix code emitted) |
| `nix.merge(table, "fragment.lua", ...)` | imports and deep-merges config fragments into one output module |

Escape hatches:

- `nix.raw("...")` inserts raw Nix code when no builder exists yet.
- `nix.arg("name")` accesses extra module arguments (`args.name`).
- Plain Lua control flow, loops, functions, tables, and string work run at
  generation time; Nix control flow is built only through `nix.*` helpers.

## Flake and rebuild workflow

### Default: pre-generated, committed Nix

The default and recommended workflow is to generate Nix files with Lua and
commit them next to their Lua sources. Nix evaluation stays pure and fast; Lua
is only needed when regenerating the `.nix` files.

- `flake.nix` in this repo is a working example: it imports
  `examples/configuration.nix` as `nixosConfigurations.example`, passes flake
  inputs via `specialArgs = { inherit inputs; };`, and also exposes
  `packages.default` and `devShells.default`.
- `examples/hardware-configuration.nix` is a placeholder; replace it with a
  real hardware configuration before rebuilding a machine.
- Generated output is deterministic (attribute keys are sorted, no timestamps
  are emitted), so unchanged Lua produces no diff. Use `lua2nix --check` in CI
  or pre-commit to catch stale generated files.
- Rebuild with the wrapper so the generated module is refreshed first:

```sh
# NixOS
./bin/lua2nix-rebuild examples/configuration.lua -- nixos-rebuild switch --flake .#example

# Home Manager (with your own flake defining the home configuration)
./bin/lua2nix examples/home-manager.lua -o path/to/home-manager.nix
./bin/lua2nix-rebuild examples/home-manager.lua -o path/to/home-manager.nix -- \
  home-manager switch --flake .#pigeon
```

The wrapper defaults to `nixos-rebuild switch --flake .` when no command is
given after `--`.

### Packaging and development shell

The repo provides a Nix package and shell:

```sh
nix build .#default       # or: nix-build -E 'with import <nixpkgs> {}; callPackage ./package.nix {}'
nix develop               # or: nix-shell
```

`package.nix` installs the Lua module and CLI, and wraps `lua2nix` with a Lua
runtime in `PATH`. It does not require a Lua interpreter during Nix evaluation
of the generated module.

### Optional IFD mode (not enabled by default)

An alternative is import-from-derivation: build a derivation that runs
`lua2nix` during Nix evaluation and `import` its generated output. This is
intentionally **not** the default. It requires
`allow-import-from-derivation = true`, adds a build step and Lua runtime to
evaluation, makes evaluation/rebuilds slower and harder to debug, and means
pure flake evaluation depends on a build. Pre-generated files are simpler,
faster, inspectable in diffs, and pure; use IFD only if avoiding committed
generated files is more important than those tradeoffs.

## Current limitations

- No `%`, `^`, `//`, bitwise, or length operators on symbolic values.
- No source-map comments linking generated Nix attributes back to Lua source
  lines; Lua runtime errors do include file and line information.
- IFD generation is not implemented; the default is pre-generated `.nix` files.
- Tables with both integer and string keys are rejected.
- Empty tables become Nix attribute sets `{ }`; use `nix.list({})` for an empty
  list.
- `nil` table values simply do not exist in Lua tables; use `nix.null` for an
  explicit Nix `null`.

## Tests

```sh
./test
```

`./run-tests` runs the Lua unit tests on the current `lua` interpreter and on
`lua5.4` when available (Nixpkgs' default Lua), then runs the CLI test script.
The CLI tests cover deterministic generation, golden-file output
(`tests/golden/symbolic.nix`, `tests/golden/advanced.nix`), `--check`,
`--compact`, optional `--format` with `nixfmt`, stdin input, Lua imports and
helper libraries, error diagnostics, and the rebuild wrapper. They also run
generated Nix and repo Nix files through `nix-instantiate --parse` and evaluate
the advanced fixture with dummy module arguments when `nix-instantiate` is
available.

For editor completion, `.luarc.json` configures Lua Language Server for Lua 5.4
with the `lua/` library path.
