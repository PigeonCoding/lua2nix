local nix = require("lua2nix")

local pkgs = nix.arg("pkgs")
local lib = nix.arg("lib")
local name = nix.arg("name")

local helper = nix.fn({
  params = {
    "stdenv",
    { name = "lib", default = pkgs.lib },
    { name = "pname", default = "demo" },
  },
  ellipsis = true,
  bind = "args",
}, function(stdenv, lib, pname, args)
  return {
    pname = pname;
    buildInputs = nix.list { lib };
    extra = args.extra;
  }
end)

return {
  pattern = helper;
  let_value = nix.let({
    base = 40;
    answer = nix.var("base") + 2;
  }, nix.var("answer"));
  inherited = nix.let({
    bar = 1;
  }, {
    bar = nix.inherit();
    lib = nix.inherit(pkgs);
  });
  interpolation = nix.interpolate("hello ", name, "! literal ${kept}");
  recursive = nix.rec_attrs({
    a = 2;
    b = nix.var("a") * 3;
  });
  dynamic = {
    [nix.dynamic_key(name)] = "value";
    fixed = true;
  };
  with_scope = nix.with(lib, nix.var("mkDefault")(true));
  overlay = nix.overlay(function(final, prev)
    return nix.update(prev, { extra = final.hello; });
  end);
  package = nix.mk_derivation(pkgs, {
    pname = "lua2nix-demo";
    version = "1.0.0";
  });
}
