local nix = require("lua2nix")

local config = nix.arg("config")
local lib = nix.arg("lib")
local pkgs = nix.arg("pkgs")
local inputs = nix.arg("inputs")
local num = nix.arg("num")
local prefix = nix.arg("prefix")

local increment = nix.fn("x", function(x)
  return x + 1
end)
local multiply = nix.fn({ "a", "b" }, function(a, b)
  return a * b
end)

return {
  packages = nix.list { pkgs.git, pkgs["foo-bar"], pkgs.neovim },
  enabled = lib.mkIf(config.services.openssh.enable, lib.mkDefault("yes")),
  external = inputs.nixpkgs,
  nothing = nix.null,
  raw_value = nix.raw("1 + 2"),
  empty_list = nix.list {},
  attrs_value = nix.attrs { answer = 42 },
  arithmetic = {
    add = num + 1,
    sub = num - 1,
    mul = num * 2,
    div = num / 2,
    neg = -num,
  },
  comparisons = {
    eq = nix.eq(num, 5),
    ne = nix.ne(num, 6),
    lt = nix.lt(num, 10),
    le = nix.le(num, 5),
    gt = nix.gt(num, 1),
    ge = nix.ge(num, 5),
    both = nix.and_(nix.gt(num, 0), nix.lt(num, 10)),
    either = nix.or_(nix.lt(num, 0), nix.gt(num, 5)),
    negated = nix.not_(nix.eq(num, 0)),
  },
  conditional = nix.if_condition(nix.gt(num, 0), "positive", "non-positive"),
  string_concat = nix.concat(prefix, "-suffix"),
  list_concat = nix.list_concat(nix.list { 1, 2 }, nix.list { 3 }),
  attr_update = nix.update(nix.attrs { a = 1 }, nix.attrs { b = 2 }),
  applied_one = increment(num),
  applied_two = multiply(num, 3),
}
