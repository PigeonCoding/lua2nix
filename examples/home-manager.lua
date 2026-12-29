local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")
local git = require("programs.git")

local cfg = nix.config()

cfg.home.username = "pigeon"
cfg.home.homeDirectory = "/home/pigeon"
cfg.home.stateVersion = "25.05"
cfg.home.packages = nix.list {
  git;
  pkgs.fd;
  pkgs.ripgrep;
}

cfg.programs.ssh.enable = true

return cfg
