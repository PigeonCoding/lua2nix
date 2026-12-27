local nix = require("lua2nix")
local helpers = require("helpers")

local pkgs = nix.arg("pkgs")

return {
  networking = {
    hostName = "pigeon-helper";
  };
  environment = {
    systemPackages = helpers.systemPackages(pkgs, { "git", "ripgrep" });
  };
  services = helpers.ssh_service({
    ports = { 2222 };
    settings = {
      KbdInteractiveAuthentication = false;
    };
  });
}
