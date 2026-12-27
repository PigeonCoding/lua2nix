local nix = require("lua2nix")

-- Symbolic module arguments: these become references to the NixOS/Home
-- Manager module arguments in the generated Nix file.
local pkgs = nix.arg("pkgs")
local lib = nix.arg("lib")

-- Ordinary Lua code runs at generation time.
local extra_packages = { "git", "neovim", "ripgrep" }
local system_packages = { pkgs.firefox }
for _, name in ipairs(extra_packages) do
  system_packages[#system_packages + 1] = pkgs[name]
end

return {
  imports = nix.list {
    nix.path("./hardware-configuration.nix"),
  };

  boot = {
    loader = {
      ["systemd-boot"] = {
        enable = lib.mkDefault(true),
      };
      efi = {
        canTouchEfiVariables = true;
      };
    };
  };

  networking = {
    hostName = "pigeon";
    networkmanager = {
      enable = true;
    };
  };

  users = {
    users = {
      pigeon = {
        isNormalUser = true;
        extraGroups = { "wheel", "networkmanager" };
      };
    };
  };

  environment = {
    systemPackages = nix.list(system_packages);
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

  system = {
    stateVersion = "25.05";
  };
}
