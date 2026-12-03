{ pkgs, inputs, lib, ... }:
let
  authorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOvpuaWhiyWISrRYXtOpBLo6Fo/+NzZ0812RHlorSuNF mike.rosseel@gmail.com"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGrPg9hSgxwg0EECxXSpYi7t3F/w/BgpymlD1uUDedRz mike@nixtop"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAKaG5LnWy8A0kPHbgisuxk7THjtMDBmSfpyDY5JcFdL mike@nixos"  # nix270
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAYbs9NnLpLIOS79qWuzeSCDBYBr/SoejODHH2Pslput7yBlowt5q5P803Iq2z1YaSQTXNtFsh6R52S32KkDy7Kzdaa6quWGHW2DLJsd+VeKAGqXStczfrzrgsrgfqnJKlP0DNjS0opwA4pXozoH8LQr5JnJNCjhQuX1jPiV0gU0MvPsmhEAPpUm8/RIs99MQRdSndnZ9WwEDcX4PI0RCDcVz/IjTN3f7b7dy0fBbs5ek/P7yGkN9rE6kiWh4dQfzHLe9LJLXecOKpTiG/+1NWGjPkBKL/Eh/7akldhzBDg+rP7USTYOMwHEHozutrLXw0DRmLNN/OMuepkxn+tjdfS1MR4RvFUTA8Hlfw5+cMmxuvTfRBYYZumjUsjufTq6fJlTxN0rZutaxl6tPnSbm7luQKfy8i3CaSJruaVefj8T55gVuq9PUUMgRn9/FVVhU9luZ7MIbRNMzcL1bYtQrWryIBwtJia2ttlXNX/vqolXrG1fbaeLicMTiQ0fqU+WVKqlQvsmoc8Quc06RljHeRxXQq5ZAQTOne5q6FBfvNZKh+/ggg8DVNZL3mxMDNriYqugAOmmOXrVfJz/q/jdnXRBhKklHo7vn2AcxX/xc0bKRNPYPQeY7LOqnqVaXgdBGyHQ5j/MCUa+Y5VuJd8XMq9tmxEoLdhTquX+LLdumxFu4EU3Y2oMGSbbixfAAN3+eHdXHfuYpUiWDSkQDJPhtj+W4TXe/YSCHTKzg8E5z+VuEBhm/YTCv0bx2TVDnO2WmIsWV2w8CaNN0iZ5X5Rnj6ivHDnZQG7ZqUx8OOBCm8JLlsH1oK5iMo61ea2XYPkEm5ijKpgm4hRgejiqvRYSJSZo/9RjMkQd3YP32PHHzkF7FtzfWCGKiaTTNM4IoOANuYKHlZqM/3GPML1eFjfJTIY+ySCgSQE+sqo9zYs05RR+Et5LGyjP0kRjCnbFBNOhcei1nhkF1WTZYvWEu+3E05Nz58JDyHpt8kXtuNehOI0eAsoIYXyEy1HAcmEX3axWrBIJ6Fh7UOdiJgf2+/cV91XQytK8nzmxtOdfg4ErJ8uIZyFh/ZdFVotIhIug51o72QSAazwxTu3tibRKp8+hfPBkNtFBjdz5Vz4Uf/+7ZBuK4KzfC9TTsPQ61vFl5cbudDILDzKi7JIOymTtnz1IEr+jFDAlYX2jYYCJcEZCkLIf7fL8UsA5/VZp2BFNk/30B8YOhbq6hUffgYlIqejmtEINlS3h29A9v2ROwrPObqEokH5dr+TX5HzF5jHcoBKXgb06V2ROZEqhFR+W6FhKpR1BQxotw7vJvYhGEJ9qFp31tpTKCZfPEk0xaQBbPlurG/+0Fw6vPWv99qEyPIVdf9FZ8UKLj34xu1vMx1k9piCE5kWCCGQAyIvqhJC2On9SRbc3q4KiKKUrTwyRDlbmllu92Z3NALloRkP5L8GwjWeBtxng8ydz57wLzGUXFvG6yR9oQrrn7PV1qnKjHZye1xGs931M6pgMCcGY/Lx9JgYLuXT2pXvwAehNMEOKkmYZFLALcWzP3uXJ9OdazpoC77ZSMEUiD6Fp9N45CvgCh5qe/E7OGJFUj/rr2n/iHSENXAYC+04RcgIseCD9PCcgGa0IokS47sJpbvSnOmIt+3MYnKNXiRDzrzqGBo3B/RZyICbH52SMBV4y8qpEWuJm5CuKwtqFcnxweLhhn9WxxUly/bfmTiVGXoTZACi3cdJe3kjyDfmXDbrVI1ywsnr1Gh9aBf3KjCD4HARgjuIibTDKOsnpJfmmymWvF/VMhCLeYr mike@nixtop-pq"  # post-quantum (ML-DSA-44 + Ed25519)
  ];
in
{
  services.openssh = {
    enable = true;
    # require public key authentication for better security
    settings.PasswordAuthentication = lib.mkDefault false;
    settings.KbdInteractiveAuthentication = false;
    settings.X11Forwarding = lib.mkDefault false;
    settings.PermitRootLogin = lib.mkDefault "no";
    settings.ClientAliveInterval = 30;
    settings.ClientAliveCountMax = 10;
  };
  users.users.root.openssh.authorizedKeys.keys = authorizedKeys;
  users.users.mike.openssh.authorizedKeys.keys = authorizedKeys;
}
