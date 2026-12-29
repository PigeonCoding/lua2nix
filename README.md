# lua2nix

Write Nix configs in Lua. Runs at config-time and emits a NixOS/Home Manager module.

## Usage

```sh
./bin/lua2nix examples/configuration.lua        # writes examples/configuration.nix
./bin/lua2nix examples/configuration.lua -o -   # print to stdout
./bin/lua2nix examples/configuration.lua --check  # verify up to date
./bin/lua2nix examples/configuration.lua -o - --compact
echo 'return { services.openssh.enable = true }' | ./bin/lua2nix - -o -
```

Flags: `--compact`, `--format` (pipes through `nixfmt`), `--formatter <cmd>`, `-o <path>`.

## Example

```lua
local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")
local lib = nix.arg("lib")

local cfg = nix.config()
cfg.imports = nix.list { nix.path("./hardware-configuration.nix") }
cfg.networking.hostName = "pigeon"
cfg.boot.loader["systemd-boot"].enable = lib.mkDefault(true)
cfg.environment.systemPackages = nix.list { pkgs.git, pkgs.neovim, pkgs.firefox }
cfg.services.openssh.enable = true
cfg.system.stateVersion = "25.05"
return cfg
```

Generated Nix (abridged):

```nix
{ lib, pkgs, ... }:
{
  boot.loader.systemd-boot.enable = lib.mkDefault true;
  environment.systemPackages = [ pkgs.git pkgs.neovim pkgs.firefox ];
  networking.hostName = "pigeon";
  services.openssh.enable = true;
  system.stateVersion = "25.05";
}
```

## API

### Values

- `nix.arg(name)` — module argument (`config`, `lib`, `pkgs` direct; others via `args.<name>`, passed through `specialArgs`/`extraSpecialArgs`).
- `nix.raw(code)`, `nix.null`, `nix.path(p)`.
- `nix.list(v)`, `nix.attrs(v)` — force list/attrset (disambiguates empty tables).
- `nix.config()` — auto-vivifying table for chained assignment.
- `nix.var(name)` — reference a bound Nix identifier.

### Expressions

- Operators `+ - * /` and unary `-` work on symbolic values; `..` maps to Nix `+`.
- `nix.eq/ne/lt/le/gt/ge`, `nix.and_/or_/not_`, `nix.if_condition` (alias `nix.if_`).
- `nix.concat`, `nix.list_concat`, `nix.update` — folds over `+`, `++`, `//`.
- `nix.interpolate(...)` — string with `${...}` parts.
- `nix.rec_attrs(t)` / `nix.rec`, `nix.inherit([source])`, `nix.dynamic_key(expr)`.
- `nix.let(bindings, body)` / `nix.let_`, `nix.with(scope, body)`.
- `nix.fn(name_or_names, cb)` — lambda. `nix.fn({ params = ..., ellipsis = true, bind = "args" }, cb)` — attrset-pattern lambda.
- `nix.overlay(cb)` — `final: prev: ...`.
- `nix.mk_derivation(pkgs, attrs)` — `pkgs.stdenv.mkDerivation attrs`.
- `nix.wrap_program(pkgs, program, opts)` — wrapper via `pkgs.symlinkJoin` + `wrapProgram`. Options: `name`, `binary`, `path`/`runtimeInputs`, `env`/`set`, `unset`, `flags`/`addFlags`.

**Note:** Lua `and`, `or`, `not`, `==`, `~=`, `<`, `<=`, `>`, `>=` run at generation time and can't operate on symbolic values — use the `nix.*` helpers.

### Modules and composition

- Return a table → single module. Return an array of tables / `nix.list { ... }` → wrapper module with `imports`.
- `nix.module(body)` — explicit module wrapper.
- `nix.import(path, ...)` — run another Lua file at generation time.
- `nix.merge(a, b, ...)` (alias `nix.import_merge`) — deep-merge tables and Lua file paths into one output module. Attrsets merge recursively; arrays concatenate; scalars override.
- `nix.path(...)` paths are rewritten relative to the generated `.nix` file.
- CLI adds the config directory to `package.path`, so `require("helpers")` loads sibling modules.

### Rendering

`nix.render(value, opts)` / `nix.render_module(value, opts)` with:
- `compact = true`
- `indent = N` (default 2)
- `input_dir` / `output_dir` (for path rewriting)

## Lua/Nix mapping (selected)

| Lua / lua2nix | Nix |
| --- | --- |
| string/number/boolean | primitives |
| array table / `nix.list` | `[ ... ]` |
| string-keyed table / `nix.attrs` | `{ ... }` |
| `nix.path("./f.nix")` | rewritten path literal |
| `nix.arg("pkgs")` | `pkgs` / `args.<name>` |
| `pkgs.git` | attribute selection |
| `lib.mkIf(c, v)` | function application |
| `nix.eq/lt/...` | `==`, `<`, ... |
| `nix.and_/or_/not_` | `&&`, `\|\|`, `!` |
| `nix.fn(...)` | lambda |
| `nix.let` / `nix.with` | `let ... in` / `with ...;` |
| `nix.interpolate(...)` | `"a${expr}b"` |
| `nix.inherit(...)` | `inherit` / `inherit (src)` |
| `nix.rec_attrs { ... }` | `rec { ... }` |
| `nix.dynamic_key(e)` | `${e} = ...` |
| `nix.wrap_program(...)` | `symlinkJoin` wrapper |

Escape hatch: `nix.raw("...")` for anything else.

## Limitations

- No `%`, `^`, `//`, bitwise, or length ops on symbolic values.
- Tables mixing integer and string keys are rejected.
- Empty tables become `{ }`; use `nix.list({})` for an empty list.
- `nil` values are absent from Lua tables; use `nix.null` for Nix `null`.
- No source-map comments linking Nix back to Lua (runtime errors do include file/line).
