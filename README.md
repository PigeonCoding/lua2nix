# lua2nix

Configure Nix systems from Lua.

Current progress: **milestone 3** (concrete values, symbolic Nix expressions,
and control-flow/expression building). Lua runs as a config-time generator and
emits a NixOS/Home Manager module.

## Usage

```sh
./bin/lua2nix examples/configuration.lua
# writes examples/configuration.nix

./bin/lua2nix examples/configuration.lua -o -
# print Nix to stdout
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

return {
  imports = nix.list {
    nix.path("./hardware-configuration.nix"),
  };
  networking = { hostName = "pigeon" };
  boot = {
    loader = {
      ["systemd-boot"] = { enable = lib.mkDefault(true) };
    };
  };
  environment = {
    systemPackages = nix.list(packages);
  };
  services.openssh = { enable = true };
  system.stateVersion = "25.05";
}
```

Generated Nix (abridged):

```nix
{ config, lib, pkgs, ... }@args:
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
  - Other names (e.g. `inputs`) use `args.<name>`; pass them via `specialArgs`/`extraSpecialArgs`.
- `expr.attr` / `expr["attr"]` — symbolic attribute selection (`pkgs.git`).
- `fn(a, b)` on a symbolic function — Nix function application (`lib.mkIf cond value`).
- `nix.raw(code)` — insert a raw Nix expression (escape hatch).
- `nix.path(path)` — emit a Nix path literal (`./hardware-configuration.nix`).
- `nix.null` — explicit Nix `null`.
- `nix.list(values)` — force a Lua array table to a Nix list, including empty lists.
- `nix.attrs(values)` — force a Lua table to a Nix attrset (rejects array-like tables).

### Expressions

- Lua `+`, `-`, `*`, `/`, unary `-` on symbolic values map to Nix operators.
- Lua `..` maps to Nix `+` (string concatenation).
- `nix.eq/ne/lt/le/gt/ge(a, b)` — symbolic comparisons.
- `nix.and_/or_(a, b)` and `nix.not_(a)` — symbolic boolean operators.
- `nix.if_condition(cond, then_value, else_value)` (alias `nix.if_`) — Nix `if ... then ... else ...`.
- `nix.fn(name_or_names, callback)` — build a Nix lambda.
  - `nix.fn("x", function(x) return x + 1 end)` → `x: x + 1`
  - `nix.fn({"a", "b"}, function(a, b) ... end)` → `a: b: ...`
  - The callback runs at generation time and receives symbolic parameter nodes.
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

## Current limitations

- No `%`, `^`, `//`, bitwise, or length operators on symbolic values.
- `nix.fn` only supports curried identifier parameters, not attrset patterns.
- No Nix string interpolation helper / `let` / `with` / `rec` builders yet.
- `nix.path` contents are emitted as written; relative path resolution against
  the generated output file is not handled yet.
- Tables with both integer and string keys are rejected.
- Empty tables become Nix attribute sets `{ }`; use `nix.list({})` for an empty
  list.
- `nil` table values simply do not exist in Lua tables; use `nix.null` for an
  explicit Nix `null`.

## Tests

```sh
lua tests/test.lua
```

The generated example is also checked with `nix-instantiate --parse`, and a
symbolic fixture is evaluated with dummy module arguments.
