{ config, lib, pkgs, ... }@args:
{
  dynamic = {
    fixed = true;
    ${args.name} = "value";
  };
  inherited = let
    bar = 1;
  in
  {
    inherit bar;
    inherit (pkgs) lib;
  };
  interpolation = "hello ${args.name}! literal \${kept}";
  let_value = let
    answer = base + 2;
    base = 40;
  in
  answer;
  overlay = final: prev: prev // {
    extra = final.hello;
  };
  package = pkgs.stdenv.mkDerivation {
    pname = "lua2nix-demo";
    version = "1.0.0";
  };
  pattern = { stdenv, lib ? pkgs.lib, pname ? "demo", ... }@args: {
    buildInputs = [
      lib
    ];
    extra = args.extra;
    pname = pname;
  };
  recursive = rec {
    a = 2;
    b = a * 3;
  };
  with_scope = with lib; mkDefault true;
}
