local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")

-- Lua fragments can be imported at generation time, relative to this file.
local git = nix.import("fragments/git.lua")

-- Returning an array of modules generates a wrapper module whose `imports`
-- contains each module.
return {
  nix.module {
    home = {
      username = "pigeon";
      homeDirectory = "/home/pigeon";
      stateVersion = "25.05";
      packages = nix.list { pkgs.ripgrep, pkgs.fd };
    };
    programs = {
      ssh = {
        enable = true;
      };
    };
  };
  git,
}
