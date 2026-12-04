# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, lib, nixpkgs-stable, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
    ];
  boot.kernelParams = [ "radeon.cik_support=0" "amdgpu.cik_support=1" ];
  # R9 290 (Hawaii/DCE8) DisplayPort black screen: amdgpu DP-blank bug on 6.12.
  # A newer kernel fixes it; GNOME Wayland needs amdgpu+DC, so dc=0 is not an option.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # AMD GPU hardware acceleration (updated for NixOS 26.05)
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  # Bootloader.
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/sda";
  boot.loader.grub.useOSProber = true;

  networking.hostName = "nixair"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = "Europe/Brussels";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_GB.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "nl_BE.UTF-8";
    LC_IDENTIFICATION = "nl_BE.UTF-8";
    LC_MEASUREMENT = "nl_BE.UTF-8";
    LC_MONETARY = "nl_BE.UTF-8";
    LC_NAME = "nl_BE.UTF-8";
    LC_NUMERIC = "nl_BE.UTF-8";
    LC_PAPER = "nl_BE.UTF-8";
    LC_TELEPHONE = "nl_BE.UTF-8";
    LC_TIME = "nl_BE.UTF-8";
  };

  # GNOME desktop with GDM login.
  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  # Do not suspend while idle at the login screen; it takes the
  # machine off the network (breaks SSH/RDP).
  services.displayManager.gdm.autoSuspend = false;
  services.desktopManager.gnome.enable = true;
  # qwerty for finn, dvorak for mike; Alt+Shift toggles (also at the
  # GDM login screen).
  services.xserver.xkb.layout = "us,us";
  services.xserver.xkb.variant = ",dvorak";
  services.xserver.xkb.options = "grp:alt_shift_toggle";

  # Drop GNOME's bundled web browser so Brave is the only browser.
  environment.gnome.excludePackages = with pkgs; [ epiphany gnome-tour ];

  # BT keyboard (Redragon Draconic Pro via ASUS BT-400 dongle) drops keys
  # when the btusb adapter autosuspends.
  boot.extraModprobeConfig = ''
    options btusb enable_autosuspend=0
  '';

  # GNOME Remote Desktop (RDP). Enable per-user in Settings > System >
  # Remote Desktop, or with grdctl. Port open on LAN only via firewall.
  services.gnome.gnome-remote-desktop.enable = true;
  # grdctl --system flips "enabled" by enabling this unit; /etc is
  # read-only on NixOS, so wire it declaratively instead.
  systemd.services.gnome-remote-desktop.wantedBy = [ "graphical.target" ];
  # System-mode settings. Credentials live in
  # /var/lib/gnome-remote-desktop (set once with grdctl --system).
  environment.etc."gnome-remote-desktop/grd.conf".text = ''
    [RDP]
    enabled=true
    view-only=false
    tls-key=/var/lib/gnome-remote-desktop/rdp-tls.key
    tls-cert=/var/lib/gnome-remote-desktop/rdp-tls.crt
  '';

  # Pop!_OS-style always-on bottom dock with apps pinned.
  programs.dconf.profiles.user.databases = [
    {
      settings = {
        "org/gnome/shell" = {
          enabled-extensions = [ "dash-to-dock@micxgx.gmail.com" ];
          favorite-apps = [
            "brave-browser.desktop"
            "steam.desktop"
            "org.gnome.Nautilus.desktop"
            "org.gnome.Console.desktop"
            "org.gnome.Settings.desktop"
          ];
        };
        "org/gnome/shell/extensions/dash-to-dock" = {
          dock-position = "BOTTOM";
          dock-fixed = true;
          extend-height = false;
        };
      };
    }
  ];


  # Configure console keymap
  console.keyMap = "us";

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    #jack.enable = true;

    # use the example session manager (no others are packaged yet so this is enabled by default,
    # no need to redefine it in your config for now)
    #media-session.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;
  
  programs.zsh.enable = true;
  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.mike = {
    isNormalUser = true;
    description = "Mike Rosseel";
    extraGroups = [ "networkmanager" "wheel" "video" "input" "render" ];
    shell = pkgs.zsh ;
    packages = with pkgs; [
    #  thunderbird
    ];
  };
  # Password set imperatively (mutableUsers = true) to keep it out of this public repo.
  users.users.finn = {
    isNormalUser = true;
    description = "Finn";
    extraGroups = [ "networkmanager" "video" "input" "render" "audio" ];
  };
  programs.xwayland.enable = true;

  # Steam (gaming).
  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    brave
    vlc
    gnome-tweaks
    gnomeExtensions.pop-shell # Pop!_OS-style auto-tiling (opt-in)
    gnomeExtensions.dash-to-dock # Pop!_OS-style bottom dock
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # for devenv caching
  nix.settings.trusted-users = [ "root" "mike" ];

  # Passwordless sudo for nixos-rebuild so this host can be rebuilt non-interactively
  security.sudo.extraRules = [
    {
      users = [ "mike" ];
      commands = [
        {
          command = "${pkgs.nixos-rebuild}/bin/nixos-rebuild";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  # List services that you want to enable:
  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    # require public key authentication for better security
    settings.PasswordAuthentication = false;
    settings.KbdInteractiveAuthentication = false;
    settings.X11Forwarding = lib.mkForce true;
    settings.PermitRootLogin = lib.mkForce "yes";
  };
  users.users.root.openssh.authorizedKeys.keys = [
    # ''ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCh8r6wZSXIWftEm6FvYVU0dk0lLo4yC5iw0gink9VCEyGEgS90D5T6s3CQb42HTssCoUdzRn0lv7fSfU4vPyEa6fAbAIIC0YYChP5y9uvttqo5GIjf/+OrpP79PF90/auKuaHUs41fjEYK7w2h6ZDY8+oQdDWvtGpjkG0PQBOC4GPLEwX95tBOZK3BsxnLXCMIdFrCrOb4RoJY45u1C8MtZZ5Zh4g6wzGz543LcX40kuprhgmqqskR7FkrZUL6Jch1GHQSQsK8O1RCcAivXWMilcrmGAvPUk+cR6oP6PAzt1jRbgEnoYxCjvo5AJHFXxg/Z+eSmx6y/x0mLOGItwi5 mike@Macintosh-2.local''
    # ''ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGrPg9hSgxwg0EECxXSpYi7t3F/w/BgpymlD1uUDedRz mike@nixtop''
  ];
  users.users.mike.openssh.authorizedKeys.keys = [
    # ''ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCh8r6wZSXIWftEm6FvYVU0dk0lLo4yC5iw0gink9VCEyGEgS90D5T6s3CQb42HTssCoUdzRn0lv7fSfU4vPyEa6fAbAIIC0YYChP5y9uvttqo5GIjf/+OrpP79PF90/auKuaHUs41fjEYK7w2h6ZDY8+oQdDWvtGpjkG0PQBOC4GPLEwX95tBOZK3BsxnLXCMIdFrCrOb4RoJY45u1C8MtZZ5Zh4g6wzGz543LcX40kuprhgmqqskR7FkrZUL6Jch1GHQSQsK8O1RCcAivXWMilcrmGAvPUk+cR6oP6PAzt1jRbgEnoYxCjvo5AJHFXxg/Z+eSmx6y/x0mLOGItwi5 mike@Macintosh-2.local''
    # ''ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGrPg9hSgxwg0EECxXSpYi7t3F/w/BgpymlD1uUDedRz mike@nixtop''
  ];

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [ 24800 3389 ]; # Barrier, RDP
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.05"; # Did you read the comment?

}
