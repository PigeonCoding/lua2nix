{ lib, stdenvNoCC, bash, lua5_4, makeWrapper }:

stdenvNoCC.mkDerivation {
  pname = "lua2nix";
  version = "0.1.0";
  src = ./.;

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 bin/lua2nix "$out/bin/lua2nix"
    install -Dm755 bin/lua2nix-rebuild "$out/bin/lua2nix-rebuild"
    install -Dm644 lua/lua2nix/init.lua "$out/lua/lua2nix/init.lua"

    wrapProgram "$out/bin/lua2nix" \
      --prefix PATH : ${lib.makeBinPath [ lua5_4 ]}

    sed -i "1s|^#!.*|#!${bash}/bin/bash|" "$out/bin/lua2nix-rebuild"

    runHook postInstall
  '';

  meta = {
    description = "Configure NixOS and Home Manager from Lua";
    mainProgram = "lua2nix";
    platforms = lib.platforms.unix;
  };
}
