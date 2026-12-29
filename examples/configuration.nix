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
      (pkgs.symlinkJoin {
        buildInputs = [
          pkgs.makeWrapper
        ];
        name = "git-wrapped";
        paths = [
          pkgs.git
        ];
        postBuild = "wrapProgram \"$out/bin/git\" \\\n  --prefix PATH : \"${pkgs.lib.makeBinPath [ pkgs.openssh ]}\" \\\n  --set GIT_PAGER 'cat' \\\n  --add-flags '--no-pager'";
      })
      pkgs.firefox
      pkgs.neovim
      pkgs.ripgrep
    ];
  };
  imports = [
    ./hardware-configuration.nix
  ];
  networking = {
    hostName = "pigeon";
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
