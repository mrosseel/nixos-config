# Herdr UI: the native GPUI client for the herdr daemon (modules/home-manager/herdr.nix).
#
# Upstream's flake builds only the Linux backend, so on macOS we repackage the
# signed, notarized release DMG. The DMG is APFS, which undmg cannot read, so
# 7-Zip unpacks it. nix-darwin then copies Herdr.app to /Applications/Nix Apps.
#
# The in-app updater cannot write to the store. To update, bump version and
# hash below. The hash is the sha256 from the release's .dmg.sha256 asset:
#   nix hash convert --hash-algo sha256 --to sri <hex>
{ pkgs, ... }:
let
  herdr-ui = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "herdr-ui";
    version = "20261012.1";

    src = pkgs.fetchurl {
      url = "https://github.com/penso/herdr-gpui/releases/download/v${version}/Herdr-${version}-universal-apple-darwin.dmg";
      hash = "sha256-IhX1LGBqOso60TRj6msZo7iSwL0qkn3um8YR1RQ02aE=";
    };

    nativeBuildInputs = [ pkgs._7zz ];
    sourceRoot = ".";
    unpackPhase = ''
      runHook preUnpack
      7zz x -snld "$src" -o"$TMPDIR/dmg"
      cp -R "$(find "$TMPDIR/dmg" -maxdepth 2 -name Herdr.app -type d | head -n1)" .
      runHook postUnpack
    '';

    # Patching or stripping would break the code signature.
    dontPatch = true;
    dontConfigure = true;
    dontBuild = true;
    dontFixup = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/Applications
      cp -R Herdr.app $out/Applications/
      runHook postInstall
    '';

    meta = {
      description = "Native GUI client for an existing local Herdr daemon";
      homepage = "https://herdrui.dev";
      sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
      platforms = pkgs.lib.platforms.darwin;
    };
  };
in
{
  environment.systemPackages = [ herdr-ui ];
}
