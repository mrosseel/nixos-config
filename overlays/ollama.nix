# overlays/ollama.nix
#
# TEMPORARY. Pulls ollama from a pinned nixpkgs master rev instead of the
# nixpkgs-unstable channel.
#
# Reason: muse-glimmer-1.5 needs ollama 0.40.25. As of 2026-12-24
# nixpkgs-unstable is on 0.40.22 and master is on 0.40.25.
#
# Both attributes are overridden together: ollama-rocm is the server
# (services.ollama.package in modules/ai.nix) and ollama is the CLI client on
# PATH. Overriding only one leaves a client/server version skew.
#
# Remove this overlay, its import in flake.nix, and the nixpkgs-ollama input
# once nixpkgs-unstable reaches 0.40.25 or newer.
pin: final: prev: {
  ollama = pin.legacyPackages.${prev.system}.ollama;
  ollama-rocm = pin.legacyPackages.${prev.system}.ollama-rocm;
}
