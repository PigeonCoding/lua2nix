local nix = require("lua2nix")

local config = nix.arg("config")
local lib = nix.arg("lib")
local pkgs = nix.arg("pkgs")
local inputs = nix.arg("inputs")

return {
  packages = nix.list { pkgs.git, pkgs["foo-bar"], pkgs.neovim },
  enabled = lib.mkIf(config.services.openssh.enable, lib.mkDefault("yes")),
  external = inputs.nixpkgs,
  nothing = nix.null,
  raw_value = nix.raw("1 + 2"),
  empty_list = nix.list {},
  attrs_value = nix.attrs { answer = 42 },
}
