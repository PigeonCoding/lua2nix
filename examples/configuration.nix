{ config, lib, pkgs, ... }@args:
{
  boot = {
    loader = {
      efi = {
        canTouchEfiVariables = true;
      };
      systemd-boot = {
        enable = lib.mkDefault true;
      };
    };
  };
  environment = {
    systemPackages = [
      pkgs.firefox
      pkgs.git
      pkgs.neovim
      pkgs.ripgrep
    ];
  };
  imports = [
    ./hardware-configuration.nix
  ];
  networking = {
    hostName = "pigeon";
    networkmanager = {
      enable = true;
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
  users = {
    users = {
      pigeon = {
        extraGroups = [
          "wheel"
          "networkmanager"
        ];
        isNormalUser = true;
      };
    };
  };
}
