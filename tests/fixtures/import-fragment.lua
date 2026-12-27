local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")

return {
  environment = {
    systemPackages = nix.list { pkgs.git },
  };
  imports = nix.list {
    nix.path("./hardware-configuration.nix"),
  };
}
