# PiFinder update infrastructure from the pifinder-server flake input: the
# Attic cache at cache.pifinder.io and the delta server at deltas.pifinder.io.
# The .eu names stay as aliases, because devices in the field use them.
{ options, pkgs, ... }:
{
  services.pifinder-attic = {
    enable = true;
    domain = "cache.pifinder.io";
  };
  services.caddy.virtualHosts."cache.pifinder.io".serverAliases = [ "cache.pifinder.eu" ];

  services.pifinder-differ = {
    enable = true;
    domain = "deltas.pifinder.io";
    monitoring.prometheus = true;
    monitoring.grafanaDashboard = true;
    # With nixpkgs 2786a2a (2026-11-21) the link of pifinder-differ stops with
    # "cannot find -lsqlite3". The sqlite library from nixpkgs fixes the link.
    # Move this to modules/pifinder-differ.nix in the pifinder-server repo.
    package = options.services.pifinder-differ.package.default.overrideAttrs (old: {
      buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.sqlite ];
    });
  };
  services.caddy.virtualHosts."deltas.pifinder.io".serverAliases = [ "deltas.pifinder.eu" ];
}
