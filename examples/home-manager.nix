{ config, lib, pkgs, ... }@args:
{
  home = {
    homeDirectory = "/home/pigeon";
    packages = [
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
      pkgs.fd
      pkgs.ripgrep
    ];
    stateVersion = "25.05";
    username = "pigeon";
  };
  programs = {
    ssh = {
      enable = true;
    };
  };
}
