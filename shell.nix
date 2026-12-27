{ pkgs ? import <nixpkgs> { } }:

pkgs.mkShell {
  packages = [
    pkgs.lua5_4
    (pkgs.callPackage ./package.nix { })
  ];
}
