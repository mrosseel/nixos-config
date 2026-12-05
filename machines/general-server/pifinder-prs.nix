{ pkgs, ... }:

# PR data behind the PRs and Releases tabs of https://builds.pifinder.eu .
#
# The page is a plain file_server and reads the GitHub API in the browser.
# GitHub allows 60 requests per hour without a login, and the browser cannot
# ask git which commits a branch holds. So a timer writes the data as static
# JSON. The script keeps a commits-only git mirror (a few MB) in the state
# directory and uses about 2 API requests per run. It needs no token.
#
# Output: /var/www/builds.pifinder.eu/data/prs.json
# deploy.sh of the site leaves data/ alone.

let
  webRoot = "/var/www/builds.pifinder.eu";
in {
  # ReadWritePaths fails at NAMESPACE on a directory that does not exist.
  systemd.tmpfiles.rules = [
    "d ${webRoot}/data 0755 mike users - -"
  ];

  systemd.services.pifinder-prs = {
    description = "Write the PR data of builds.pifinder.eu";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.git ];
    serviceConfig = {
      Type = "oneshot";
      User = "mike";
      Group = "users";
      ExecStart = "${pkgs.python3}/bin/python3 ${./pifinder-prs.py}";
      StateDirectory = "pifinder-prs";
      Environment = [
        "PRS_STATE=/var/lib/pifinder-prs"
        "PRS_OUT=${webRoot}/data/prs.json"
        # ProtectSystem=strict leaves urllib and git without a CA bundle.
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "GIT_SSL_CAINFO=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "HOME=/var/lib/pifinder-prs"
      ];
      TimeoutStartSec = "10m";
      # The server has little free memory. A run needs about 100 MB.
      MemoryMax = "300M";
      Nice = 10;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "${webRoot}/data" ];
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
