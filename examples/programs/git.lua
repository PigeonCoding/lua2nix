-- A reusable per-program wrapper module. Any config can `require("programs.git")`
-- to use the same customized `git` package.
local nix = require("lua2nix")
local pkgs = nix.arg("pkgs")

return nix.wrap_program(pkgs, "git", {
  path = { pkgs.openssh };
  env = { GIT_PAGER = "cat" };
  flags = { "--no-pager" };
})
