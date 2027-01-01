# User, services, and application configuration for nixtop
{ config, lib, pkgs, inputs, ... }:

let
  tixpkgs = inputs.tixpkgs.packages.${pkgs.stdenv.hostPlatform.system};

  # While a VNC client is connected, hold a logind idle-inhibitor so hypridle
  # can't power the display off mid-capture. That dpms-off tears down wayvnc's
  # cursor-capture session and intermittently segfaults Hyprland in the
  # CCursorshareSession path. With no client connected the inhibitor is
  # released, so the screen still sleeps when the machine is genuinely idle.
  wayvnc-idle-guard = pkgs.writeShellApplication {
    name = "wayvnc-idle-guard";
    runtimeInputs = [ pkgs.wayvnc pkgs.jq pkgs.systemd pkgs.coreutils ];
    text = ''
      inhibit_pid=""

      start_inhibit() {
        if [ -n "$inhibit_pid" ] && kill -0 "$inhibit_pid" 2>/dev/null; then
          return
        fi
        systemd-inhibit --what=idle --who=wayvnc \
          --why="VNC client connected" sleep infinity &
        inhibit_pid=$!
      }

      stop_inhibit() {
        if [ -n "$inhibit_pid" ]; then
          kill "$inhibit_pid" 2>/dev/null || true
          inhibit_pid=""
        fi
      }

      trap stop_inhibit EXIT

      # Re-sync if a client is already connected when this guard starts.
      if [ "$(wayvncctl -j client-list 2>/dev/null | jq 'length' 2>/dev/null || echo 0)" -gt 0 ]; then
        start_inhibit
      fi

      wayvncctl --wait --reconnect -j event-receive | while read -r line; do
        method=$(printf '%s' "$line" | jq -r '.method // empty' 2>/dev/null || true)
        count=$(printf '%s' "$line" | jq -r '.params.connection_count // .connection_count // empty' 2>/dev/null || true)
        # Fresh wayvnc control connection means no clients are attached yet.
        if [ "$method" = "wayvnc-startup" ]; then
          stop_inhibit
        fi
        if [ -n "$count" ]; then
          if [ "$count" -gt 0 ]; then start_inhibit; else stop_inhibit; fi
        fi
      done
    '';
  };

  # Hard-recover the Elgato Wave:3 mic when its USB firmware hangs (kernel logs
  # "usb_set_interface failed (-110)"). A wireplumber restart or the sysfs
  # authorized-toggle can't fix it because VBUS stays powered; only a real port
  # power-cycle resets the device. Wave:3 = hub 3-2.1.1 port 1, StreamDeck = port 3.
  # A deeper wedge exists where the child-hub cycle re-enumerates the device but
  # capture delivers zero frames (source RUNNING, hw_ptr stuck at 0, no kernel
  # errors); that one only clears when the parent hub 3-2.1 port 1 is cycled,
  # which briefly drops the StreamDeck too.
  fix-wave3 = pkgs.writeShellScriptBin "fix-wave3" ''
    export PATH="${pkgs.uhubctl}/bin:${pkgs.pulseaudio}/bin:${pkgs.alsa-utils}/bin:${pkgs.systemd}/bin:${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gawk}/bin:${pkgs.libnotify}/bin:$PATH"

    restore_audio() {
      systemctl --user restart wireplumber
      sleep 2

      # A real power-cycle re-mutes the mic in hardware and drops the card profile,
      # so restore both (mirrors elgato-audio-restart.service below).
      for card in $(pactl list cards short 2>/dev/null | grep -i elgato | awk '{print $2}'); do
        pactl set-card-profile "$card" off 2>/dev/null || true
        sleep 0.3
        pactl set-card-profile "$card" output:analog-stereo+input:mono-fallback 2>/dev/null || true
      done
      sleep 0.5
      amixer -c Wave3 sset Mic 80% 2>/dev/null || true

      src=$(pactl list sources short 2>/dev/null | grep -iE 'input.*wave' | awk '{print $2}' | head -1)
      if [ -n "$src" ]; then
        pactl set-source-mute "$src" 0 2>/dev/null || true
        pactl set-default-source "$src" 2>/dev/null || true
      fi
    }

    # The device can re-enumerate cleanly yet stream nothing, so "source exists"
    # is not enough — count actual captured bytes.
    capture_works() {
      src=$(pactl list sources short 2>/dev/null | grep -iE 'input.*wave' | awk '{print $2}' | head -1)
      [ -n "$src" ] || return 1
      # parec needs ~1.3s to connect and flushes in 64K blocks, so a 2s window
      # reports zero bytes on a healthy mic roughly half the time. 4s is stable.
      bytes=$(timeout 4 parec --device="$src" --raw 2>/dev/null | wc -c)
      [ "$bytes" -gt 0 ]
    }

    # After a port power-cycle the device re-enumerates and wireplumber re-exports
    # the source asynchronously, so a single capture_works call races the recovery
    # and reports a false failure. Poll instead; $1 = attempts, ~4s apart.
    wait_for_capture() {
      i=0
      while [ "$i" -lt "$1" ]; do
        if capture_works; then
          return 0
        fi
        i=$((i + 1))
        sleep 2
      done
      return 1
    }

    echo "Power-cycling Elgato Wave:3 (hub 3-2.1.1 port 1; StreamDeck on port 3 untouched)..."
    sudo uhubctl -l 3-2.1.1 -p 1 -a cycle -d 3
    sleep 4
    restore_audio

    if ! wait_for_capture 5; then
      echo "Wave:3 re-enumerated but captures zero frames - escalating to parent hub 3-2.1 port 1 (StreamDeck drops briefly)..."
      sudo uhubctl -l 3-2.1 -p 1 -a off
      sleep 8
      sudo uhubctl -l 3-2.1 -p 1 -a on
      sleep 6
      restore_audio
    fi

    if wait_for_capture 10; then
      echo "Wave:3 recovered. Default source: $src"
      notify-send -i audio-input-microphone "Wave:3 mic" "Recovered and set as default" 2>/dev/null || true
    else
      echo "Wave:3 still not capturing after parent-hub cycle - unplug/replug it physically." >&2
      notify-send -u critical -i audio-input-microphone "Wave:3 mic" "Still dead after both power-cycles - replug physically" 2>/dev/null || true
    fi
  '';
in

{
  # /bin/chmod symlink needed by VelociDrone patcher
  # Override x11.conf D! rule that deletes X11 sockets after 10d,
  # which breaks Steam/bubblewrap when XWayland socket gets cleaned
  systemd.tmpfiles.rules = [
    "L+ /bin/chmod - - - - ${pkgs.coreutils}/bin/chmod"
    "d /tmp/.X11-unix 1777 root root -"
  ];

  # Time zone and locale
  time.timeZone = "Europe/Brussels";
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

  # Console keyboard
  console.keyMap = "dvorak";

  # System-wide XKB layout. Needed so the SDDM greeter's Hyprland compositor
  # picks up dvorak (the greeter can't read the personal Home-Manager Hyprland
  # kb_variant override, so without this it falls back to us/qwerty and rejects
  # the password at login).
  services.xserver.xkb = {
    layout = "us";
    variant = "dvorak";
  };

  # Enable aarch64 emulation for cross-building RPi images
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Increase inotify limits for Electron apps (Obsidian, Claude Code, Spotify, etc.)
  boot.kernel.sysctl."fs.inotify.max_user_watches" = 1048576;
  boot.kernel.sysctl."fs.inotify.max_user_instances" = 8192;

  # Sound with pipewire
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # Fix Elgato Wave 3: keep mic processing active to prevent silence when playback starts first
    # Also set pro-audio profile so mic works on connect
    wireplumber.extraConfig."51-elgato-wave" = {
      "monitor.alsa.rules" = [
        {
          matches = [
            { "node.name" = "~alsa_input.usb-Elgato_Systems_Elgato_Wave_3_*"; }
          ];
          actions = {
            update-props = {
              "node.always-process" = true;
            };
          };
        }
      ];
    };
    # Audio output priorities: XM4 highest, HD Audio low, Elgato output lowest
    wireplumber.extraConfig."50-audio-priorities" = {
      "monitor.alsa.rules" = [
        {
          matches = [
            { "node.name" = "~alsa_output.pci-*"; }
          ];
          actions = {
            update-props = {
              "priority.session" = 100;
            };
          };
        }
        {
          matches = [
            { "node.name" = "~alsa_output.usb-Elgato*"; }
          ];
          actions = {
            update-props = {
              "priority.session" = 50;
            };
          };
        }
      ];
      "monitor.bluez.rules" = [
        {
          matches = [
            { "device.name" = "~bluez_card.80_99_E7_8E_77_37"; }
          ];
          actions = {
            update-props = {
              "bluez5.auto-connect" = [ "a2dp_sink" ];
              "bluez5.profile" = "a2dp-sink";
            };
          };
        }
        {
          matches = [
            { "node.name" = "~bluez_output.80_99_E7_8E_77_37*"; }
          ];
          actions = {
            update-props = {
              "priority.session" = 2000;
            };
          };
        }
      ];
    };
  };

  # Enable Wayland support
  programs.xwayland.enable = true;

  # Mesa from the nixpkgs of the Hyprland flake. A Mesa from the system
  # nixpkgs needs a newer glibc than Hyprland has, so Hyprland could not load
  # it and did not start. Remove this when Hyprland uses the system nixpkgs.
  hardware.graphics = let
    hyprPkgs = inputs.omarchy-nix.inputs.hyprland.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  in {
    package = hyprPkgs.mesa;
    package32 = hyprPkgs.pkgsi686Linux.mesa;
  };

  # Bluetooth
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  # Enable firmware for MediaTek MT7925 and other devices
  hardware.enableRedistributableFirmware = true;

  # User configuration
  programs.zsh.enable = true;  # Keep as fallback
  environment.shells = with pkgs; [ nushell zsh bash ];
  users.users.mike = {
    isNormalUser = true;
    description = "Mike Rosseel";
    extraGroups = [ "networkmanager" "wheel" "video" "input" "render" "plugdev" "scanner" "dialout" ];
    shell = pkgs.nushell;
    openssh.authorizedKeys.keys = [
      # herdr Android app (Z Fold8): Ed25519 only, tailnet only
      ''from="100.64.0.0/10" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBhZ51s5o22V4u33sINUI5YyWRnJJZELKwvPnpMzIB9R herdr-mobile''
      # "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCh8r6wZSXIWftEm6FvYVU0dk0lLo4yC5iw0gink9VCEyGEgS90D5T6s3CQb42HTssCoUdzRn0lv7fSfU4vPyEa6fAbAIIC0YYChP5y9uvttqo5GIjf/+OrpP79PF90/auKuaHUs41fjEYK7w2h6ZDY8+oQdDWvtGpjkG0PQBOC4GPLEwX95tBOZK3BsxnLXCMIdFrCrOb4RoJY45u1C8MtZZ5Zh4g6wzGz543LcX40kuprhgmqqskR7FkrZUL6Jch1GHQSQsK8O1RCcAivXWMilcrmGAvPUk+cR6oP6PAzt1jRbgEnoYxCjvo5AJHFXxg/Z+eSmx6y/x0mLOGItwi5 mike@Macintosh-2.local"
    ];
  };

  # Root user SSH keys
  users.users.root.openssh.authorizedKeys.keys = [
    # "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCh8r6wZSXIWftEm6FvYVU0dk0lLo4yC5iw0gink9VCEyGEgS90D5T6s3CQb42HTssCoUdzRn0lv7fSfU4vPyEa6fAbAIIC0YYChP5y9uvttqo5GIjf/+OrpP79PF90/auKuaHUs41fjEYK7w2h6ZDY8+oQdDWvtGpjkG0PQBOC4GPLEwX95tBOZK3BsxnLXCMIdFrCrOb4RoJY45u1C8MtZZ5Zh4g6wzGz543LcX40kuprhgmqqskR7FkrZUL6Jch1GHQSQsK8O1RCcAivXWMilcrmGAvPUk+cR6oP6PAzt1jRbgEnoYxCjvo5AJHFXxg/Z+eSmx6y/x0mLOGItwi5 mike@Macintosh-2.local"
  ];

  # Trusted users for devenv caching
  nix.settings.trusted-users = [ "root" "mike" ];

  # Limit build CPU usage so the machine stays responsive during rebuilds
  # (Ryzen AI 395: 16 cores / 32 threads). Total load ≈ max-jobs × cores.
  nix.settings.max-jobs = 4;   # parallel build jobs
  nix.settings.cores = 6;      # cores per job (0 = all)

  # Limit nix-daemon memory to prevent OOM during large builds (e.g. aarch64 cross-compilation)
  systemd.services.nix-daemon.serviceConfig = {
    MemoryMax = "64G";
    MemoryHigh = "48G";
  };

  # Suppress "channels does not exist" warning (using flakes, not channels)
  nix.nixPath = [];

  # Firefox
  programs.firefox.enable = true;

  # StreamDeck custom daemon with HA integration
  # Direct hardware control with real-time Home Assistant updates via websocket
  systemd.user.services.streamdeck-daemon = {
    description = "StreamDeck Daemon";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    path = with pkgs; [
      curl
      playerctl
      wireplumber
      grim
      slurp
      wl-clipboard
      systemd
      libnotify
    ];
    serviceConfig = {
      Environment = "PYTHONUNBUFFERED=1";
      ExecStart = "${pkgs.python3.withPackages (ps: [ ps.aiohttp ps.pillow ps.streamdeck ])}/bin/python3 /home/mike/.local/bin/streamdeck-daemon.py";
      Restart = "always";
      RestartSec = 5;
    };
  };

  # WayVNC remote desktop server
  systemd.user.services.wayvnc = {
    description = "WayVNC Server";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.wayvnc}/bin/wayvnc 0.0.0.0 5900";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Holds an idle-inhibitor while a VNC client is connected (see wayvnc-idle-guard above)
  systemd.user.services.wayvnc-idle-guard = {
    description = "Inhibit idle while a wayvnc client is connected";
    after = [ "wayvnc.service" "graphical-session.target" ];
    wants = [ "wayvnc.service" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${wayvnc-idle-guard}/bin/wayvnc-idle-guard";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Restart services after resume from suspend
  powerManagement.resumeCommands = ''
    # Wait for USB devices to settle
    sleep 3

    # Reset Elgato USB devices (Wave:3 and StreamDeck) to recover from bad state
    for dev in /sys/bus/usb/devices/*/idVendor; do
      dir=$(dirname "$dev")
      if [ -f "$dir/idVendor" ] && [ "$(cat "$dir/idVendor" 2>/dev/null)" = "0fd9" ]; then
        echo 0 > "$dir/authorized" 2>/dev/null || true
        sleep 0.5
        echo 1 > "$dir/authorized" 2>/dev/null || true
      fi
    done

    sleep 2

    # Stop audio services cleanly first
    ${pkgs.systemd}/bin/systemctl --user -M mike@ stop pipewire-pulse wireplumber pipewire 2>/dev/null || true
    sleep 1

    # Start in correct order
    ${pkgs.systemd}/bin/systemctl --user -M mike@ start pipewire || true
    sleep 1
    ${pkgs.systemd}/bin/systemctl --user -M mike@ start wireplumber || true
    sleep 1
    ${pkgs.systemd}/bin/systemctl --user -M mike@ start pipewire-pulse || true

    # Restart StreamDeck daemon
    sleep 1
    ${pkgs.systemd}/bin/systemctl --user -M mike@ restart streamdeck-daemon || true

    # Re-run Elgato audio fix now that pipewire is fully up
    sleep 2
    ${pkgs.systemd}/bin/systemctl --user -M mike@ start elgato-audio-restart || true
  '';

  # Extra nix-ld libraries for Python venvs (Qt, numpy, etc.) and Tauri apps (OpenCode)
  programs.nix-ld.libraries = with pkgs; [
    zlib
    glib
    libGL
    fontconfig
    freetype
    libx11
    libxext
    libxrender
    libxcb
    libxi
    dbus
    libxkbcommon
    wayland
    gtk2
    gtk3
    gdk-pixbuf
    cairo
    libsoup_3
    webkitgtk_4_1
    gsettings-desktop-schemas
    pango
  ];

  # System packages
  programs.mosh.enable = true;
  # mosh-server keeps running after the client goes away. Without a timeout the
  # detached servers accumulate. Exit after 7 days with no client contact.
  environment.sessionVariables.MOSH_SERVER_NETWORK_TMOUT = "604800";

  # GSettings schemas for GTK apps (OpenCode desktop, etc.)
  environment.sessionVariables.XDG_DATA_DIRS = ["${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}" "${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"];
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  environment.systemPackages = with pkgs; [
    gsettings-desktop-schemas
    cifs-utils
    sqlite
    bun          # the Discord plugin of Claude Code runs on it
    (azure-cli.withExtensions [ azure-cli.extensions.ssh ])
    mullvad-browser
    tor-browser
    xrandr

    lm_sensors
    # ArtCraft apps from tixpkgs (see the tixpkgs input in flake.nix)
    tixpkgs.deckcraft-bin
    tixpkgs.lightcraft-bin
    tixpkgs.pdfcraft-bin
    tixpkgs.photocraft-bin
    # Herdr UI, desktop client for herdr (see the herdr-ui input in flake.nix)
    # With nixpkgs 2786a2a (2026-11-21) the link stops with "unable to find
    # library -lsqlite3". The sqlite library from nixpkgs fixes the link.
    (inputs.herdr-ui.packages.${pkgs.stdenv.hostPlatform.system}.herdr-gpui.overrideAttrs (old: {
      buildInputs = (old.buildInputs or [ ]) ++ [ sqlite ];
      # Omarchy has a terminal launcher with the name "Herdr" too.
      postFixup = (old.postFixup or "") + ''
        substituteInPlace $out/share/applications/so.pen.herdr-gpui.desktop \
          --replace-fail "Name=Herdr" "Name=Herdr UI"
      '';
    }))
    darktable
    gimp
    blender
    image_optim
    playerctl
    grim
    slurp
    ventoy
    popsicle
    # scantpaper is the successor of gscan2pdf. With nixpkgs 2786a2a
    # (2026-11-21) test_analyse_blank and test_analyse_dark fail with an
    # IndexError, so the tests do not run. Remove this when nixpkgs fixes it.
    (scantpaper.overridePythonAttrs { doCheck = false; })
    wayvnc
    pulseaudio   # for pactl (hyprwhspr needs this)
    wtype        # for text input with Dvorak support (hyprwhspr needs this)
    wl-clipboard # for wl-copy/wl-paste (hyprwhspr needs this)
    vulkan-loader
    vulkan-tools # vulkaninfo, vkcube

    # ROCm for AMD GPU compute (voxtype parakeet, etc.)
    rocmPackages.rocminfo
    rocmPackages.rocm-smi
    rocmPackages.clr  # HIP runtime

    freecad-wayland
    calibre
    trezor-suite
    portfolio  # Portfolio Performance - investment portfolio tracker
    fix-wave3  # power-cycle recovery for the Wave:3 mic (USB -110 firmware hang)
  ];

  # Trezor: udev rules + bridge daemon so Trezor Suite can reach the device over USB
  services.trezord.enable = true;

  # Mullvad VPN (requires systemd-resolved)
  services.resolved.enable = true;
  services.mullvad-vpn = {
    enable = true;
    gui.enable = true;
  };

  # Syncthing
  services.syncthing = {
    enable = true;
    user = "mike";
    dataDir = "/home/mike/Documents";
    configDir = "/home/mike/.config/syncthing";
    overrideDevices = false;  # Let Syncthing manage devices
    overrideFolders = false;  # Let Syncthing manage folders
    settings = {
      options = {
        # Optimize for LAN performance
        relaysEnabled = true;
        localAnnounceEnabled = true;
        globalAnnounceEnabled = true;
        # Aggressive performance settings for LAN
        maxSendKbps = 0;  # No upload limit
        maxRecvKbps = 0;  # No download limit
        reconnectionIntervalS = 10;
        databaseTuning = "auto";  # Let Syncthing optimize DB
      };
      defaults.folder = {
        # Aggressive performance settings for fast LAN sync
        copiers = 16;  # More parallel file copy operations
        hashers = 16;  # More parallel hash operations (use those CPU cores!)
        weakHashThresholdPct = 25;  # Use weak hashing for speed
        # Increase scanning performance
        fsWatcherEnabled = true;
        fsWatcherDelayS = 1;
      };
    };
  };

  # SSH configuration
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
    settings.KbdInteractiveAuthentication = false;
    settings.X11Forwarding = true;
    settings.PermitRootLogin = "yes";
  };

  # Allow passwordless sudo for GPU VRAM management
  # Also allow ALL for mike (needed for migration testing with loop devices)
  security.sudo.extraRules = [
    {
      users = [ "mike" ];
      commands = [
        {
          command = "ALL";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  # QMK udev rules: user access to keyboard bootloaders (Planck atmel-dfu 03eb:2ff4)
  # so `qmk flash` works without sudo
  hardware.keyboard.qmk.enable = true;

  # Elgato device udev rules (both Wave:3 and StreamDeck MK.2)
  # - Disable USB autosuspend to prevent random disconnects
  # - Restart services when devices are reconnected after power cycle
  services.udev.extraRules = ''
    # Elgato Wave:3 (0fd9:0070)
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0fd9", ATTR{idProduct}=="0070", ATTR{power/autosuspend}="-1"
    ACTION=="add", SUBSYSTEM=="sound", ATTRS{idVendor}=="0fd9", ATTRS{idProduct}=="0070", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}="elgato-audio-restart.service"

    # StreamDeck MK.2 (0fd9:0080)
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0fd9", ATTR{idProduct}=="0080", ATTR{power/autosuspend}="-1"
    ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="0fd9", ATTRS{idProduct}=="0080", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}="streamdeck-restart.service"
  '';

  # Service to fix Elgato Wave 3 audio on connect (follows omarchy-fix-usb-audio pattern)
  #
  # Re-seating the card profile is not enough on its own: the Wave:3 can
  # re-enumerate cleanly, expose a source that pactl reports as RUNNING, and
  # still deliver zero capture frames, with nothing logged by the kernel or by
  # PipeWire. The only reliable signal is to capture a sample and count the
  # bytes, so this service verifies capture before it reports success and
  # escalates through wireplumber, then the whole PipeWire stack, if the
  # sample comes back empty. fix-wave3 (USB port power-cycle) stays the manual
  # last resort for the firmware-level hang that no restart can clear.
  systemd.user.services.elgato-audio-restart = {
    description = "Fix Elgato Wave 3 audio";
    # gawk/gnugrep are required by the card-profile loop below; without them it
    # fails silently ("awk: command not found") and no profile is ever reset.
    path = [
      pkgs.pulseaudio
      pkgs.alsa-utils
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.systemd
      pkgs.libnotify
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "fix-elgato-audio" ''
        wave_source() {
          pactl list sources short 2>/dev/null | grep -iE 'input.*wave' | awk '{print $2}' | head -1
        }

        reset_audio() {
          # Reset profile like omarchy-fix-usb-audio
          for card in $(pactl list cards short 2>/dev/null | grep -i elgato | awk '{print $2}'); do
            pactl set-card-profile "$card" off 2>/dev/null
            sleep 0.3
            pactl set-card-profile "$card" output:analog-stereo+input:mono-fallback 2>/dev/null
          done
          sleep 0.5
          # Set mic volume and unmute (USB reset causes hardware mute)
          amixer -c Wave3 sset Mic 80% 2>/dev/null
          src=$(wave_source)
          if [ -n "$src" ]; then
            pactl set-source-mute "$src" 0 2>/dev/null
            # Set as default source
            pactl set-default-source "$src" 2>/dev/null
          fi
        }

        # A source that exists is not a source that records, so count real bytes.
        # parec needs ~1.3s to connect and flushes in 64K blocks, so a 2s window
        # reports zero on a healthy mic roughly half the time; 4s is stable.
        capture_works() {
          src=$(wave_source)
          [ -n "$src" ] || return 1
          bytes=$(timeout 4 parec --device="$src" --raw 2>/dev/null | wc -c)
          [ "$bytes" -gt 0 ]
        }

        sleep 2
        reset_audio

        if capture_works; then
          exit 0
        fi

        echo "Wave:3 exposes a source but captures nothing - restarting wireplumber" >&2
        systemctl --user restart wireplumber
        sleep 3
        reset_audio

        if capture_works; then
          echo "Wave:3 capture recovered after wireplumber restart" >&2
          exit 0
        fi

        echo "Still no capture - restarting the full PipeWire stack" >&2
        systemctl --user restart pipewire pipewire-pulse wireplumber
        sleep 4
        reset_audio

        if capture_works; then
          echo "Wave:3 capture recovered after PipeWire restart" >&2
          exit 0
        fi

        echo "Wave:3 still captures zero frames after both restarts" >&2
        notify-send -u critical -i audio-input-microphone \
          "Wave:3 mic" "Captures nothing after a PipeWire restart. Run fix-wave3." 2>/dev/null || true
        exit 1
      '';
    };
  };

  # Brave always reopens the last windows and tabs, also after a crash.
  # hypr-restore-session starts it at login and then places the windows.
  environment.etc."brave/policies/managed/session-restore.json".text = builtins.toJSON {
    RestoreOnStartup = 1;
  };

  # Brave/Chromium's audio service does not re-enumerate capture devices after the
  # PulseAudio server (pipewire-pulse) drops and returns, so the mic silently
  # vanishes from the browser until Brave restarts. Every wireplumber/pipewire-pulse
  # restart here (Wave:3 USB recovery, resume, rebuild) triggers that. Respawning
  # just Brave's audio child process makes Chromium re-scan devices with no lost tabs.
  systemd.user.services.brave-audio-recover = {
    description = "Respawn Brave's audio service after a PipeWire/Pulse restart";
    after = [ "pipewire-pulse.service" "wireplumber.service" ];
    partOf = [ "pipewire-pulse.service" "wireplumber.service" ];
    wantedBy = [ "pipewire-pulse.service" "wireplumber.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "poke-brave-audio" ''
        ${pkgs.coreutils}/bin/sleep 3
        ${pkgs.procps}/bin/pkill -f 'brave.*--utility-sub-type=audio' || true
      '';
    };
  };

  # Service to restart StreamDeck daemon when device is connected
  systemd.user.services.streamdeck-restart = {
    description = "Restart StreamDeck daemon";
    serviceConfig = {
      Type = "oneshot";
      ExecStartPre = "${pkgs.coreutils}/bin/sleep 2";
      ExecStart = "${pkgs.systemd}/bin/systemctl --user restart streamdeck-daemon";
    };
  };

  # A daily copy of the Nightsky production database from general-server. It
  # is the only backup until the S3 backup of ADR 0087 runs. The dumps are in
  # /home/mike/backups/nightsky for 30 days. pg_restore --list checks each
  # dump. A broken dump stays as a .part file. The page-comments store goes
  # next to it as a tar (ADR 0133).
  systemd.services.nightsky-db-pull = {
    description = "Copy a dump of the Nightsky database from general-server";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.openssh pkgs.coreutils pkgs.findutils pkgs.gnutar pkgs.postgresql_17 ];
    serviceConfig = {
      Type = "oneshot";
      User = "mike";
      UMask = "0077";
    };
    script = ''
      set -euo pipefail
      dir=/home/mike/backups/nightsky
      mkdir -p "$dir"
      part="$dir/nightsky-$(date +%F).dump.part"
      ssh -o BatchMode=yes -o ConnectTimeout=30 mike@pifinder.eu \
        'sudo -n -u postgres pg_dump --format=custom nightsky' > "$part"
      pg_restore --list "$part" > /dev/null
      mv "$part" "''${part%.part}"
      part="$dir/comments-$(date +%F).tar.part"
      ssh -o BatchMode=yes -o ConnectTimeout=30 mike@pifinder.eu \
        'sudo -n tar -C /var/lib/private -cf - nightsky-comments' > "$part"
      tar -tf "$part" > /dev/null
      mv "$part" "''${part%.part}"
      find "$dir" \( -name 'nightsky-*.dump' -o -name 'comments-*.tar' \) -mtime +30 -delete
    '';
  };
  systemd.timers.nightsky-db-pull = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:00:00";
      # nixtop is sometimes off at 04:00. Then the copy runs at the next boot.
      Persistent = true;
    };
  };

  # A copy of the Nightsky files that the site cannot make again: originals,
  # profile and setup photos, logos, blog images, movies (ADR 0133). Only new
  # and changed files come over SSH; nixtop needs no R2 key. A changed or
  # deleted file moves to removed/<date>/ and goes after 180 days. The files
  # are in /home/mike/backups/nightsky-files.
  systemd.services.nightsky-files-pull = {
    description = "Copy the new Nightsky files from general-server";
    after = [ "network-online.target" "nightsky-db-pull.service" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.openssh ];
    serviceConfig = {
      Type = "oneshot";
      User = "mike";
      UMask = "0077";
      Nice = 10;
      IOSchedulingClass = "idle";
      ExecStart = "${pkgs.python3}/bin/python3 ${inputs.nightsky}/backend/scripts/mirror_pull.py"
        + " --root /home/mike/backups/nightsky-files --ssh mike@pifinder.eu";
    };
  };
  systemd.timers.nightsky-files-pull = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 04:15:00";
      Persistent = true;
    };
  };

  # Samba share automounts, guest access. The short timeouts make an access to
  # a powered-off host fail after 5s instead of blocking yazi or a shell for 90s.
  # rigel (Unraid NAS) is often off, its shares go under /mnt/rigel. The device
  # uses rigel's fixed IP: with rigel.local the mount hangs until the timeout,
  # although the name resolves.
  fileSystems = builtins.listToAttrs (map ({ mountPoint, device }: {
    name = mountPoint;
    value = {
      inherit device;
      fsType = "cifs";
      options = [
        "noauto"
        "x-systemd.automount"
        "x-systemd.idle-timeout=60"
        "x-systemd.device-timeout=5s"
        "x-systemd.mount-timeout=5s"
        "guest"
        "uid=1000"
        "gid=100"
        "file_mode=0664"
        "dir_mode=0775"
      ];
    };
  }) ([
    { mountPoint = "/mnt/openclaw"; device = "//openclaw.local/openclaw"; }
  ] ++ map (share: {
    mountPoint = "/mnt/rigel/${share}";
    device = "//192.168.5.9/${share}";
  }) [ "content" "backups" "downloads" "transfer" "isos" ]));

  # Firmware updates (fwupdmgr)
  services.fwupd.enable = true;

  # Flatpak — for SplashMapper (xyz.splashmapper.Splash), which is not in
  # nixpkgs. xdg.portal is already provided by the omarchy/Hyprland module.
  services.flatpak.enable = true;

  # btrfs is mounted with discard=async, which continuously trims.
  # Disable the weekly fstrim timer to avoid redundant work.
  services.fstrim.enable = false;

  # Force the WiFi radio on at every boot. NetworkManager persists a
  # WirelessEnabled=false flag if the radio ever gets toggled off, which
  # silently hides the WiFi from the bar/panel; this guarantees it comes back.
  systemd.services.wifi-always-on = {
    wantedBy = [ "multi-user.target" ];
    after = [ "NetworkManager.service" ];
    serviceConfig.Type = "oneshot";
    script = "${pkgs.networkmanager}/bin/nmcli radio wifi on";
  };

  # Tailscale VPN
  services.tailscale.enable = true;
  services.tailscale.extraUpFlags = [ "--accept-routes" ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # Prevent Tailscale from hijacking LAN traffic when on the same subnet
  # OPNsense advertises 192.168.5.0/24 for remote access, but when home
  # we need to use the local interface directly
  systemd.services.tailscale-lan-fix = {
    description = "Ensure LAN traffic bypasses Tailscale subnet routes";
    after = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash -c '${pkgs.iproute2}/bin/ip rule del to 192.168.5.0/24 lookup main priority 100 2>/dev/null; ${pkgs.iproute2}/bin/ip rule add to 192.168.5.0/24 lookup main priority 100'";
      ExecStop = "${pkgs.iproute2}/bin/ip rule del to 192.168.5.0/24 lookup main priority 100";
    };
  };

  # Firewall
  # Telemetry of my PiFinders. Port 5140, only from the home network. Files in /var/lib/pifinder-telemetry.
  services.pifinder-telemetry-server = {
    enable = true;
    user = "mike";
    # The home network. Tailscale is a trusted interface.
    network = "192.168.5.0/24";
  };

  networking.firewall.allowedTCPPorts = [
    24800  # Barrier
    22000  # Syncthing sync
    8888   # Jupyter notebook
  ];
  networking.firewall.allowedUDPPorts = [
    21027  # Syncthing discovery
  ];
}
