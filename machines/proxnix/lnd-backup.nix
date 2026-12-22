{ pkgs, ... }:

let
  port = 2222;
  start9 = "192.168.5.59";
  stateDir = "/var/lib/sshd-lndbackup";

  # A separate sshd with only an ed25519 host key. The LND package accepts
  # only classic host key types, and the main sshd also offers
  # ssh-mldsa44-ed25519.
  config = pkgs.writeText "sshd_lndbackup_config" ''
    Port ${toString port}
    ListenAddress 192.168.5.12
    HostKey ${stateDir}/ssh_host_ed25519_key
    PidFile /run/sshd-lndbackup.pid
    AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
    AllowUsers lndbackup
    PermitRootLogin no
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    UsePAM yes
    LogLevel VERBOSE
    Subsystem sftp internal-sftp
    ChrootDirectory /srv/lnd-backup
    ForceCommand internal-sftp -d /lnd
    AllowTcpForwarding no
    AllowAgentForwarding no
    X11Forwarding no
    PermitTTY no
  '';
in
{
  # SFTP target for the continuous channel backup of LND on the Start9.
  # The account can only use SFTP, inside /srv/lnd-backup, and the key
  # works only from the Start9.
  users.groups.lndbackup = { };
  users.users.lndbackup = {
    isSystemUser = true;
    group = "lndbackup";
    home = "/srv/lnd-backup";
    shell = "${pkgs.shadow}/bin/nologin";
    description = "SFTP account for the LND channel backup";
    openssh.authorizedKeys.keys = [
      "restrict,from=\"${start9}\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGYysWpyG+utJK6vQR8OMrw7a2u8yjSjRxA8QflCj8Hm lnd@start9-channel-backup"
    ];
  };

  # The chroot must be owned by root and not writable by the account.
  systemd.tmpfiles.rules = [
    "d /srv/lnd-backup 0755 root root -"
    "d /srv/lnd-backup/lnd 0700 lndbackup lndbackup -"
    "d ${stateDir} 0700 root root -"
  ];

  systemd.services.sshd-lndbackup = {
    description = "SFTP for the LND channel backup";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    preStart = ''
      if [ ! -f ${stateDir}/ssh_host_ed25519_key ]; then
        ${pkgs.openssh}/bin/ssh-keygen -q -t ed25519 -N "" -f ${stateDir}/ssh_host_ed25519_key
      fi
    '';
    serviceConfig = {
      ExecStart = "${pkgs.openssh}/bin/sshd -D -e -f ${config}";
      Restart = "always";
    };
  };

  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp -s ${start9} --dport ${toString port} -j nixos-fw-accept
  '';

  # The main sshd also knows the account. Keep it locked to SFTP there too.
  services.openssh.extraConfig = ''
    Match User lndbackup
      ChrootDirectory /srv/lnd-backup
      ForceCommand internal-sftp -d /lnd
      AllowTcpForwarding no
      X11Forwarding no
      PermitTTY no
  '';
}
