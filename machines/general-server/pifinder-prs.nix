{ config, pkgs, ... }:

# PR data behind the PRs and Releases tabs of https://builds.pifinder.eu .
#
# The page is a plain file_server and reads the GitHub API in the browser.
# GitHub allows 60 requests per hour without a login, and the browser cannot
# ask git which commits a branch holds. So a timer writes the data as static
# JSON. The script keeps a commits-only git mirror (a few MB) in the state
# directory and uses about 2 API requests per run. It needs no token.
#
# The same run builds the Sphinx docs of each open testable brickbots PR when
# its head commit changes. Sphinx runs only in the Nix build sandbox
# (pifinder-docs.nix), because conf.py is code of the PR author. One build at a
# time, at most 3 per run, 10 minutes each. Caddy serves the result at
# https://builds.pifinder.eu/docs/<PR number>/ .
#
# Output: /var/www/builds.pifinder.eu/data/prs.json
#         /var/www/builds.pifinder.eu/docs/<PR number> (links into /nix/store)
# deploy.sh of the site leaves data/ and docs/ alone.

let
  webRoot = "/var/www/builds.pifinder.eu";
  # Sphinx for pifinder-docs.nix. docs/source/requirements.txt of PiFinder
  # names Sphinx 7.2.6, sphinx-rtd-theme 1.3.0 and sphinxcontrib-mermaid
  # 0.9.2. nixpkgs has newer versions, which build the same docs.
  docsPython = pkgs.python3.withPackages (ps: [
    ps.sphinx
    ps.sphinx-rtd-theme
    ps.sphinxcontrib-mermaid
  ]);
in {
  # ReadWritePaths fails at NAMESPACE on a directory that does not exist.
  systemd.tmpfiles.rules = [
    "d ${webRoot}/data 0755 mike users - -"
    "d ${webRoot}/docs 0755 mike users - -"
  ];

  systemd.services.pifinder-prs = {
    description = "Write the PR data of builds.pifinder.eu";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.git config.nix.package ];
    serviceConfig = {
      Type = "oneshot";
      User = "mike";
      Group = "users";
      ExecStart = "${pkgs.python3}/bin/python3 ${./pifinder-prs.py}";
      StateDirectory = "pifinder-prs";
      Environment = [
        "PRS_STATE=/var/lib/pifinder-prs"
        "PRS_OUT=${webRoot}/data/prs.json"
        "PRS_DOCS_DIR=${webRoot}/docs"
        "PRS_DOCS_NIX=${./pifinder-docs.nix}"
        "PRS_DOCS_PYTHON=${docsPython}"
        "PRS_DOCS_BASH=${pkgs.bash}"
        "PRS_DOCS_COREUTILS=${pkgs.coreutils}"
        "PRS_DOCS_MAX_BUILDS=3"
        # ProtectSystem=strict leaves urllib and git without a CA bundle.
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "GIT_SSL_CAINFO=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "HOME=/var/lib/pifinder-prs"
      ];
      # 3 docs builds of at most 11 minutes each, and the PR data.
      TimeoutStartSec = "45m";
      # The server has little free memory. A run needs about 100 MB. The
      # docs build runs in nix-daemon, which has its own limits (runner.nix).
      MemoryMax = "300M";
      Nice = 10;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "${webRoot}/data" "${webRoot}/docs" ];
      ProtectHome = "read-only";
      NoNewPrivileges = true;
    };
  };

  systemd.timers.pifinder-prs = {
    description = "Write the PR data of builds.pifinder.eu every 15 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "3m";
      OnUnitActiveSec = "15m";
      RandomizedDelaySec = "60s";
    };
  };
}
