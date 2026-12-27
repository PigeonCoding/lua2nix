# lua2nix

Configure Nix systems from Lua.

Current progress is intentionally small: **milestone 1** evaluates a Lua file
returning a concrete table and emits a NixOS/Home Manager module.

## Usage

```sh
./bin/lua2nix examples/configuration.lua
# writes examples/configuration.nix

./bin/lua2nix examples/configuration.lua -o -
# print Nix to stdout
```

Example Lua config:

```lua
return {
  networking = { hostName = "pigeon" };
  services.openssh = { enable = true };
  system.stateVersion = "25.05";
}
```

Generated Nix:

```nix
{ config, lib, pkgs, ... }@args:
{
  networking = {
    hostName = "pigeon";
  };
  services = {
    openssh = {
      enable = true;
    };
  };
  system = {
    stateVersion = "25.05";
  };
}
```

## Current limitations

- No references to `pkgs`, `lib`, `config`, or other Nix values yet.
- No functions/derivations yet.
- Tables with both integer and string keys are rejected.
- Empty tables become Nix attribute sets `{ }`.
- Lua `nil` table values simply do not exist in Lua tables; explicit `null` is not supported yet.

## Tests

```sh
lua tests/test.lua
```
