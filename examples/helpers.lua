-- Small Lua-side helper library shared by example configs.
-- `require("helpers")` works because the CLI adds the config directory to
-- package.path before evaluating the config.
local nix = require("lua2nix")

local M = {}

function M.systemPackages(pkgs, names)
  local packages = {}
  for _, name in ipairs(names) do
    packages[#packages + 1] = pkgs[name]
  end
  return nix.list(packages)
end

function M.ssh_service(opts)
  opts = opts or {}
  local settings = {
    PasswordAuthentication = false;
    PermitRootLogin = "no";
  }
  for key, value in pairs(opts.settings or {}) do
    settings[key] = value
  end
  return {
    openssh = {
      enable = true;
      ports = opts.ports or { 22 };
      settings = settings;
    };
  };
end

return M
