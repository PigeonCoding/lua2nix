{ config, lib, pkgs, ... }@args:
{
  imports = [
    ({ config, lib, pkgs, ... }@args:
    {
      home = {
        homeDirectory = "/home/pigeon";
        packages = [
          pkgs.ripgrep
          pkgs.fd
        ];
        stateVersion = "25.05";
        username = "pigeon";
      };
      programs = {
        ssh = {
          enable = true;
        };
      };
    })
    ({ config, lib, pkgs, ... }@args:
    {
      home = {
        packages = [
          pkgs.git
        ];
      };
      programs = {
        git = {
          enable = true;
          userEmail = "pigeon@example.com";
          userName = "Pigeon";
        };
      };
    })
  ];
}
