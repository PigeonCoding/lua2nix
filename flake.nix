{
  description = "lua2nix — configure NixOS and Home Manager from Lua";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = inputs@{ self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f:
        nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      lua2nixFor = pkgs: pkgs.callPackage ./package.nix { };
    in
    {
      packages = forAllSystems (pkgs: {
        default = lua2nixFor pkgs;
        lua2nix = lua2nixFor pkgs;
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            (lua2nixFor pkgs)
            pkgs.lua5_4
          ];
        };
      });

      # Example flake wiring: the generated Nix module lives in the repo and
      # is imported here. Flake inputs are exposed to modules via specialArgs.
      nixosConfigurations.example = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [ ./examples/configuration.nix ];
      };
    };
}
