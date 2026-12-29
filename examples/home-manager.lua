local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")
local git = require("programs.git")

return {
  home = {
    username = "pigeon";
    homeDirectory = "/home/pigeon";
    stateVersion = "25.05";
    packages = nix.list {
      git;
      pkgs.fd;
      pkgs.ripgrep;
    };
  };

  programs = {
    ssh = { enable = true };
  };
}
