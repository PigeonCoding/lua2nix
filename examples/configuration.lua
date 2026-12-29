local nix = require("lua2nix")
local lib = nix.arg("lib")
local pkgs = nix.arg("pkgs")
local git = require("programs.git")

local cfg = nix.config()

cfg.imports = nix.list {
  nix.path("./hardware-configuration.nix"),
}

cfg.boot.loader["systemd-boot"].enable = lib.mkDefault(true)
cfg.boot.loader.efi.canTouchEfiVariables = true
cfg.networking.hostName = "pigeon"

cfg.environment.systemPackages = nix.list {
  git;
  pkgs.firefox;
  pkgs.neovim;
  pkgs.ripgrep;
}

cfg.services.openssh.enable = true
cfg.services.openssh.settings.PasswordAuthentication = false
cfg.services.openssh.settings.PermitRootLogin = "no"

cfg.system.stateVersion = "25.05"

return cfg
