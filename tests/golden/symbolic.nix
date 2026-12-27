{ config, lib, pkgs, ... }@args:
{
  applied_one = (x: x + 1) args.num;
  applied_two = (a: b: a * b) args.num 3;
  arithmetic = {
    add = args.num + 1;
    div = args.num / 2;
    mul = args.num * 2;
    neg = - args.num;
    sub = args.num - 1;
  };
  attr_update = {
    a = 1;
  } // {
    b = 2;
  };
  attrs_value = {
    answer = 42;
  };
  comparisons = {
    both = (args.num > 0) && (args.num < 10);
    either = (args.num < 0) || (args.num > 5);
    eq = args.num == 5;
    ge = args.num >= 5;
    gt = args.num > 1;
    le = args.num <= 5;
    lt = args.num < 10;
    ne = args.num != 6;
    negated = ! (args.num == 0);
  };
  conditional = if (args.num > 0) then "positive" else "non-positive";
  empty_list = [ ];
  enabled = lib.mkIf config.services.openssh.enable (lib.mkDefault "yes");
  external = args.inputs.nixpkgs;
  list_concat = [
    1
    2
  ] ++ [
    3
  ];
  nothing = null;
  packages = [
    pkgs.git
    pkgs.foo-bar
    pkgs.neovim
  ];
  raw_value = 1 + 2;
  string_concat = args.prefix + "-suffix";
}
