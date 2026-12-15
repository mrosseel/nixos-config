{ inputs, ... }:

{
  # Rex on Linux is the server and the CLI. The Mac, iPhone and Windows apps
  # connect to the personal server over ssh: ssh://mike@nixtop.
  imports = [ inputs.rex.homeManagerModules.default ];

  # Installs rex and the xterm-rex terminfo entry.
  programs.rex.enable = true;

  # The ssh guard goes into ~/.ssh/config through programs.ssh, but
  # home-manager does not manage that file here (programs.ssh.enable is
  # false). Without the guard, the server does not claim xterm-rex, so ssh
  # from a Rex session sends a TERM that other hosts know. To get xterm-rex,
  # run `rex terminfo setup` once. It adds the guard to ~/.ssh/config.
  programs.rex.sshGuard = false;

  # The personal server, a systemd user service. It stops at logout and
  # ends the sessions. `loginctl enable-linger` keeps it running.
  services.rex.enable = true;
}
