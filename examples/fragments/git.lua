local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")

return {
  programs = {
    git = {
      enable = true;
      userName = "Pigeon";
      userEmail = "pigeon@example.com";
    };
  };
  home = {
    packages = nix.list { pkgs.git };
  };
}
