-- Example Lua configuration.
-- Milestone 1 supports concrete data only (no pkgs/lib references yet).
return {
  boot = {
    loader = {
      ["systemd-boot"] = {
        enable = true,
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
