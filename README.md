# lua2nix

Configure Nix systems from Lua.

Current progress: **milestone 2** (concrete values + symbolic Nix expressions).
Lua runs as a config-time generator and emits a NixOS/Home Manager module.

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

Plain Lua values still work: strings, numbers, booleans, tables (attrset/list),
and arrays. Loops/functions/conditionals in Lua run at generation time.

## Current limitations

- Symbolic operators (`+`, `..`, comparisons, `and`/`or`/`not`, `if`) are not
  implemented yet; use `nix.raw(...)` or wait for milestone 3.
- Lua `and`/`or`/`not`/`==` only operate on generation-time Lua values.
- No Nix lambdas (`nix.fn`) yet.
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
