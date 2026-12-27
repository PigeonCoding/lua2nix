{ config, lib, pkgs, ... }@args:
{
  environment = {
    systemPackages = [
      pkgs.git
      pkgs.ripgrep
    ];
  };
  networking = {
    hostName = "pigeon-helper";
  };
  services = {
    openssh = {
      enable = true;
      ports = [
        2222
      ];
      settings = {
        KbdInteractiveAuthentication = false;
        PasswordAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };
}
