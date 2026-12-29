local nix = require("lua2nix")
local lib = nix.arg("lib")
local pkgs = nix.arg("pkgs")
local git = require("programs.git")

return {
  imports = nix.list {
    nix.path("./hardware-configuration.nix"),
  };

  boot = {
    loader = {
      ["systemd-boot"] = { enable = lib.mkDefault(true) };
      efi = { canTouchEfiVariables = true };
    };
  };

  networking = { hostName = "pigeon" };

  environment = {
    systemPackages = nix.list {
      git;
      pkgs.firefox;
      pkgs.neovim;
      pkgs.ripgrep;
    };
  };

  services = {
    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };

  system = { stateVersion = "25.05" };
}
