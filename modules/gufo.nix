# Gufo: an LLM inference engine for AMD Strix Halo (gfx1151). nixtop only.
# Upstream: https://github.com/gufo-org/gufo
#
# Each model is a systemd service with an OpenAI-compatible API on localhost.
# The services do not start at boot. Start one by hand:
#   sudo systemctl start gufo-qwen4    # http://127.0.0.1:8080/v1, fast
#   sudo systemctl start gufo-muse     # http://127.0.0.1:8081/v1, best quality
#
# The services conflict, so a start of one stops the other. Together they can
# exceed the 64 GiB GPU limit (ttm pages_limit in machines/nixtop).
#
# The weights are not in the Nix store. They live in /var/lib/gufo-models.
# Download them with:
#   cd /var/lib/gufo-models
#   nix shell nixpkgs#python3Packages.huggingface-hub
#   hf download unsloth/Qwen4-35B-A3B-GGUF \
#     --revision 3260a77d6f04ad2a5b227b1915b6a1d148140fad \
#     --include "UD-Q4_K_XL/*" \
#     --include mmproj-BF16.gguf --local-dir qwen4-35b-a3b
#   hf download gufo-org/Qwen4-35B-A3B-DFlash2-GGUF \
#     --revision 66d7eb473e4a26ce6331e7cf78a2551b439e341a \
#     Qwen4-35B-A3B-DFlash2-Q4_K_M.gguf --local-dir qwen4-35b-a3b
#   hf download meta-models/Muse-Glimmer-1.5-30B-INT4 \
#     --revision a40eef960bfbb0afd41ced4ba1fc168f46d968bf \
#     --local-dir muse-glimmer-1.5/INT4
#   hf download meta-models/Muse-Glimmer-1.5-30B-INT4-assistant \
#     --revision 1966a87abdb368b106ae19d1382667ecf6d0b928 \
#     --local-dir muse-glimmer-1.5/assistant
{ pkgs, inputs, ... }:
let
  system = pkgs.stdenv.hostPlatform.system;
  gufo = inputs.gufo.packages.${system}.default.override {
    extensions = [ inputs.gufo-muse.outPath ];
  };
  mkServe = inputs.gufo.lib.${system}.mkServe;
  models = "/var/lib/gufo-models";

  mkGufoService = { description, conflicts, serve }: {
    inherit description conflicts;
    after = [ "network.target" ];
    environment.HOME = "/var/lib/gufo";
    serviceConfig = {
      ExecStart = mkServe ({
        gufoPackage = gufo;
        host = "127.0.0.1";
        sessions = 2;
        context = 131072;
        speculative = "dflash2";
      } // serve);
      DynamicUser = true;
      StateDirectory = "gufo";
      SupplementaryGroups = [ "render" "video" ];
      LimitMEMLOCK = "infinity";
      Restart = "on-failure";
      RestartSec = 10;
      # Loading a large model takes minutes.
      TimeoutStartSec = 600;
    };
  };
in
{
  environment.systemPackages = [ gufo ];

  # mike owns the model directory so that downloads need no sudo.
  systemd.tmpfiles.rules = [ "d ${models} 0755 mike users -" ];

  systemd.services.gufo-qwen4 = mkGufoService {
    description = "Gufo Qwen4 35B-A3B (Q4, DFlash2)";
    conflicts = [ "gufo-muse.service" ];
    serve = {
      port = 8080;
      servedModelName = "qwen4-35b-a3b";
      cacheDisk = "/var/lib/gufo/cache-qwen4";
      model = "${models}/qwen4-35b-a3b/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf";
      dflashModel = "${models}/qwen4-35b-a3b/Qwen4-35B-A3B-DFlash2-Q4_K_M.gguf";
      extraArgs = [ "--mmproj" "${models}/qwen4-35b-a3b/mmproj-BF16.gguf" ];
    };
  };

  # The INT4 directory contains the vision encoder, so it needs no mmproj.
  systemd.services.gufo-muse = mkGufoService {
    description = "Gufo Muse Glimmer 1.5 30B (INT4, DFlash2)";
    conflicts = [ "gufo-qwen4.service" ];
    serve = {
      port = 8081;
      servedModelName = "muse-glimmer-1.5-30b";
      cacheDisk = "/var/lib/gufo/cache-muse";
      model = "${models}/muse-glimmer-1.5/INT4";
      dflashModel = "${models}/muse-glimmer-1.5/assistant";
    };
  };
}
