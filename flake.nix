{
  description = "Darwin system flake";

  inputs = {
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixos-25.11";
    # Main package set tracks nixos-unstable, not nixpkgs-unstable.
    #
    # Both branches carry the same commits; they differ in what Hydra must
    # finish before the branch moves. nixpkgs-unstable advances without gating
    # on the full package set, so it can hand you a rev whose builds are still
    # queued — then they compile locally. Thunderbird 155.0 did exactly that on
    # 2026-09-03. nixos-unstable gates on the `tested` job, so its builds are
    # done and in cache.nixos.org by the time the branch moves. It trails by
    # roughly two days.
    #
    # When two days is too long for one package, pin that package to a newer
    # nixpkgs rev via an overlay, the way overlays/ollama.nix does.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Temporary: an old patchelf for anydesk (see overlays/anydesk.nix). Do not
    # move this rev: a newer patchelf breaks the anydesk binary.
    nixpkgs-master.url = "github:NixOS/nixpkgs/4c1ce41ae6abea5c8895e698356ecb84ff4f5385";
    # Temporary: ollama 0.40.25 only (see overlays/ollama.nix). Pinned to a rev
    # rather than the master branch to keep the lock stable. Drop this input and
    # the overlay once nixpkgs-unstable carries 0.40.25 or newer.
    nixpkgs-ollama.url = "github:NixOS/nixpkgs/f01bbf08959285e6fa0205e81292089af3cf9987";
    nix-darwin.url = "github:LnL7/nix-darwin";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/master";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    omarchy-nix = {
      # Default to upstream so hosts without a local checkout (servers, nixair)
      # evaluate cleanly. nixtop builds against the local dev checkout via
      # --override-input, baked into the nixsw/nixup aliases (hostname-gated in
      # modules/home-manager/default.nix). The override is ephemeral and never
      # touches flake.lock, so it can't leak the local path into commits.
      url = "github:mrosseel/omarchy-nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.quickshell.inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-mailserver = {
      url = "gitlab:simple-nixos-mailserver/nixos-mailserver/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    # home-manager.url = "github:nix-community/home-manager/release-24.05";
    # home-manager.inputs.nixpkgs.follows
    # pifinder = {
    #   url = "/Users/mike/dev/business/pifinder.eu/website";  # or use a git URL if it's in a repository
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };

    # nixpkgs source for kernel + linux-firmware (kept separate from main nixpkgs
    # so we can roll the kernel independently when chasing Strix Halo amdgpu fixes).
    nixpkgs-kernel.url = "github:NixOS/nixpkgs/8c91a71d13451abc40eb9dae8910f972f979852f";

    copyparty.url = "github:9001/copyparty";

    # nix-minecraft has no release branches. Its overlay builds with our
    # nixpkgs, so its own nixpkgs pin follows ours and does not go stale.
    nix-minecraft = {
      url = "github:Infinidoge/nix-minecraft";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # PiFinder server infra (attic cache + delta server) — own repo, consumed
    # as NixOS modules on general-server. The modules also write the Caddy
    # vhosts, the scrape job and the dashboard (pifinder-server.nix).
    pifinder-server = {
      url = "github:mrosseel/pifinder-server";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # claude-code: tracks upstream releases faster than nixpkgs does. Keep it
    # for that lead time; nixpkgs trails by a patch release or two.
    claude-code.url = "github:sadjow/claude-code-nix";
    codex-cli-nix.url = "github:sadjow/codex-cli-nix";
    # llm-agents: daily CI updates for antigravity-cli (agy), with prebuilt
    # binaries on cache.numtide.com. Keep its own nixpkgs pin so cache hits stay
    # intact. Update with `nix flake update llm-agents`.
    llm-agents.url = "github:numtide/llm-agents.nix";

    # hunk: review-first terminal diff viewer. Home-manager module wired in
    # modules/home-manager/hunk.nix (shared across all hosts).
    # hunk's flake enumerates x86_64-darwin in its systems list, and importing
    # its home-manager module forces flake-parts to evaluate that perSystem.
    # Our nixpkgs (26.11) and hunk's own pin both dropped x86_64-darwin, so
    # follow nixpkgs-stable (25.11), which still has it — hunk evals, and nixtop
    # only builds hunk's x86_64-linux package.
    hunk = {
      url = "github:modem-dev/hunk";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    # rex: the Rex terminal multiplexer from Superlogical. It is not in
    # nixpkgs. This is Superlogical's own flake. It packages the release
    # binary (unfree) and allows only rex as unfree. The stable channel URL
    # moves, but flake.lock records the exact release. Update with
    # `nix flake update rex`. Used on nixtop in modules/home-manager/rex.nix.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # grower: daily directory-size inventory. Published so every host (incl.
    # the Mac) can fetch it. Override locally during dev with:
    #   --override-input grower path:/home/mike/dev/grower
    grower = {
      url = "github:mrosseel/grower";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # 1901: a face-to-face Diplomacy adjudicator. Served on general-server at
    # 1901.miker.be (machines/general-server/1901.nix). The repo's default
    # branch is master; there is no main branch. The input cannot be called
    # "1901": `nix flake update` rejects an all-digit input name.
    #
    # No `inputs.nixpkgs.follows` here: 1901's go.mod needs a newer Go than
    # our nixpkgs carries, so it keeps the nixpkgs its own flake pins.
    diplomacy1901.url = "github:mrosseel/1901/master";

    # Nightsky.pics: astronomy image website. Served on general-server at
    # nightsky.pics (machines/general-server/nightsky.nix). The repo's
    # default branch is master. Its nixpkgs follows ours, and its uv2nix
    # inputs follow its own nixpkgs, so they follow ours too.
    nightsky = {
      url = "github:mrosseel/nightsky";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # tixpkgs: the ArtCraft apps (deckcraft-bin, pdfcraft-bin, photocraft-bin,
    # lightcraft-bin)
    # on nixtop. A bot in that repo bumps them within hours of each upstream
    # release, so `nix flake update tixpkgs` gets the latest versions. The
    # waterfox input is a nixpkgs PR that we do not use. It follows nixpkgs so
    # that the lock does not fetch a second nixpkgs.
    tixpkgs = {
      url = "github:74k1/tixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-waterfox.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Herdr UI (was herdr-gpui): a desktop client for the local herdr daemon,
    # on nixtop. The flake builds it from source. Upstream releases each day,
    # and `nix flake update herdr-ui` gets the newest commit.
    herdr-ui = {
      url = "github:penso/herdr-gpui";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # gufo: LLM engine for Strix Halo (gfx1151), on nixtop. See modules/gufo.nix.
    # No `inputs.nixpkgs.follows`: gufo qualifies its own ROCm toolchain pin.
    # Pinned to a release: test gufo-muse with a new release before an update.
    gufo.url = "github:gufo-org/gufo/v0.45.0";
    # gufo extension for Muse Glimmer 1.5. Community code: read the diff before
    # an update.
    gufo-muse = {
      url = "github:franzmoca/muse-glimmer-gufo-extension/v0.6.1";
      flake = false;
    };

    # sketchybar config
    sketchybar = {
      url = "github:FelixKratz/dotfiles";
      flake = false;
    };
  };

  outputs = inputs@{ self, home-manager, nix-darwin, nixpkgs, nixpkgs-stable, nixos-mailserver, omarchy-nix, disko, nixos-hardware, ...}:
  let
    nixpkgsConfig = {
      allowUnfree = true;
      allowUnsupportedSystem = false;
      permittedInsecurePackages = [
        "libsoup-2.74.3"
        "ventoy-1.1.18"
        "electron-39.8.10"
        "electron-40.10.5"  # vesktop 1.6.5 (Electron Discord client); EOL but low-risk
      ];
      vivaldi = {
        proprietaryCodecs = true;
        enableWideVine = true;
      };
    };
    overlays = with inputs; [
      claude-code.overlays.default
      (import ./overlays/brave.nix)
      (import ./overlays/ollama.nix nixpkgs-ollama)
      (import ./overlays/azure-cli.nix nixpkgs-stable)
      (import ./overlays/anydesk.nix nixpkgs-master)
    ];
    user = "mike";
    # Shared bits applied to every NixOS host (Darwin uses `configuration` below).
    nixosBase = {
      nix.settings.experimental-features = [ "nix-command" "flakes" ];
      # Trust the wheel group so closures built on another host (e.g. nixtop)
      # can be pushed here via `nixos-rebuild --target-host` without signing.
      nix.settings.trusted-users = [ "root" "@wheel" ];
      # Generic flake-output cache, wanted on every host. The Hyprland cache
      # lives in omarchy-nix instead (it owns the hyprland flake dependency),
      # so only omarchy hosts carry it. Appends to the default cache.nixos.org.
      nix.settings.extra-substituters = [
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
      ];
      nix.settings.extra-trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };
    configuration = { pkgs, ... }: {
      # List packages installed in system profile. To search by name, run:
      # $ nix-env -qaP | grep wget
      environment.systemPackages =
        [ pkgs.vim
        ];

      # Auto upgrade nix package and the daemon service.
      nix.enable = true;

      nix = {
        # enable flakes per default
        package = pkgs.nix;
        settings = {
          allowed-users = [ user ];
          experimental-features = [ "nix-command" "flakes" ];
        };
        # pin the flake registry https://yusef.napora.org/blog/pinning-nixpkgs-flake/
        registry.nixpkgs.flake = nixpkgs;
      };
      nixpkgs.config = nixpkgsConfig;
      nixpkgs.overlays = overlays;

      # Create /etc/zshrc that loads the nix-darwin environment.
      programs.zsh.enable = true; 

      home-manager.backupFileExtension = "backup";

      # Set Git commit hash for darwin-version.
      system.configurationRevision = self.rev or self.dirtyRev or null;

      # Used for backwards compatibility, please read the changelog before changing.
      # $ darwin-rebuild changelog
      system.stateVersion = 4;
    };
  in
  {
    # Build darwin flake using:
    # $ darwin-rebuild build --flake .#airelon
    darwinConfigurations.airelon = nix-darwin.lib.darwinSystem {
      specialArgs = { inherit inputs home-manager;};
      modules = [
        { nixpkgs.hostPlatform = "aarch64-darwin"; }
        configuration
        home-manager.darwinModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            extraSpecialArgs = { inherit inputs; hostname = "airelon"; };
            users.${user} = {
              imports = [ ./modules/home-manager ];
            };
          };
        }
        ./modules/darwin
        ./modules/python.nix
        # grower: daily directory-size inventory. Default scans the home dir
        # (no sudo/firmlink issues); `sudo grower scan --root /` does the whole
        # machine, and the excludes below already cover APFS firmlinks.
        #
        # Scheduling on a laptop: launchd's StartCalendarInterval silently skips
        # runs that fall while the machine is asleep, which for a 04:00 slot is
        # most nights. StartInterval instead fires on wake once the interval has
        # elapsed, and `grower scan` is idempotent (at most one snapshot per
        # local day, no-op if today's already exists) — so a 6h tick lands
        # exactly one scan on the first wake of each day.
        ({ pkgs, inputs, ... }: {
          nixpkgs.overlays = [ inputs.grower.overlays.default ];
          environment.systemPackages = [ pkgs.grower ];
          launchd.user.agents.grower = {
            command = "${pkgs.grower}/bin/grower scan";
            serviceConfig = {
              StartInterval = 21600; # 6h; idempotency collapses this to 1/day
              RunAtLoad = true;
              LowPriorityIO = true;
              Nice = 10;
              StandardOutPath = "/Users/mike/.local/share/grower/scan.log";
              StandardErrorPath = "/Users/mike/.local/share/grower/scan.log";
            };
          };
          environment.etc."grower/config.toml".text = ''
            db_path = "/Users/mike/.local/share/grower/grower.db"
            roots = ["/Users/mike"]
            excludes = ["/System/Volumes", "/Volumes", "/dev", "/private/var/vm", "/Users/mike/Library/Mobile Documents", "/Users/mike/.Trash"]
            threshold = "10MiB"
            one_filesystem = false
            follow_symlinks = false
            hostname = "airelon"
          '';
        })
        # inputs.pifinder.darwinModules.default
        # {
        #   services.pifinderWebServer = {
        #     enable = true;
        #     user = "mike";
        #     workingDirectory = "/Users/mike/dev/business/pifinder.eu/website";
        #   };
        # }
	# ./modules/desktop.nix
        ];
    };
    # Expose the package set, including overlays, for convenience.
    #darwinPackages = self.darwinConfigurations."airelon".pkgs;

    nixosConfigurations."nix270" = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        nixosBase
        {
          nixpkgs.config = nixpkgsConfig;
          nixpkgs.overlays = overlays;
        }
        ./modules/nix-github-token.nix
        ./machines/nix270/configuration.nix
        ./machines/nix270/hardware-configuration.nix
	./modules/default-browser.nix
	./modules/desktop.nix
	./modules/openssh.nix
	./modules/printing.nix
        ./modules/linux/avahi.nix
        ./modules/automatic-nix-gc.nix
        { services.automatic-nix-gc.enable = true; }
        ./modules/rclone-gdrive.nix
        omarchy-nix.nixosModules.default
        home-manager.nixosModules.home-manager
        {
          # Configure omarchy
          omarchy = {
            username = "mike";
            full_name = "Mike Rosseel";
            email_address = "mike.rosseel@gmail.com";
            theme = "tokyo-night";
            scale = 1;
            browser = "brave";
            terminal = "kitty";
            # Upstream went opt-in for the docker group (it is root-equivalent);
            # keep passwordless docker here. Remove to get the prompt-gated default.
            containers.sudoless_docker = true;
            seamless_boot = {
              enable = true;
              username = "mike";
            };
          };

          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "backup";
            extraSpecialArgs = { hostname = "nix270"; inherit inputs; };
            users.${user} = {
              imports = [
                ./modules/home-manager
                omarchy-nix.homeManagerModules.default
                ./machines/nix270/omarchy-idle.nix
              ];

              # Override keyboard layout to Dvorak (omarchy-nix defaults to us)
              wayland.windowManager.hyprland.settings.input.kb_layout = "us";
              wayland.windowManager.hyprland.settings.input.kb_variant = "dvorak";
            };
          };
        }
      ];
    };
    # nixair - plain GNOME desktop (Finn's machine)
    nixosConfigurations."nixair" = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs nixpkgs-stable; };
      modules = [
        nixosBase
	{
	  nixpkgs.config = nixpkgsConfig;
	  nixpkgs.overlays = overlays;
	}
        ./modules/nix-github-token.nix
        ./machines/nixair/configuration.nix
        ./machines/nixair/hardware-configuration.nix
        ./modules/linux/avahi.nix
	./modules/default-browser.nix
	./modules/openssh.nix
        ./modules/python.nix
	./modules/ai.nix
	./modules/printing.nix
        ./modules/automatic-nix-gc.nix
        { services.automatic-nix-gc.enable = true; }
        home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "backup";
            extraSpecialArgs = { hostname = "nixair"; inherit inputs; };
            users.${user} = {
              imports = [
                ./modules/home-manager
              ];
            };
          };
        }
      ];
    };
    nixosConfigurations."general-server" = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        nixosBase
        nixos-mailserver.nixosModules.mailserver
        ./modules/nix-github-token.nix
        ./machines/general-server/configuration.nix
        ./machines/general-server/hardware-configuration.nix
        ./machines/general-server/caddy-service.nix
        ./machines/general-server/auto-update.nix
        ./machines/general-server/systemd.nix
        ./machines/general-server/backup-vault.nix
        ./machines/general-server/monitoring.nix
        ./machines/general-server/memory.nix
        ./machines/general-server/asterisms-votes.nix
        ./machines/general-server/spain2026-weather.nix
        ./machines/general-server/pifinder-prs.nix
        ./machines/general-server/phpfpm-joeri.nix
        ./machines/general-server/1901.nix
        inputs.nightsky.nixosModules.default
        ./machines/general-server/nightsky.nix
        ./machines/general-server/testalon.nix
        ./machines/general-server/runner.nix
        inputs.pifinder-server.nixosModules.default
        ./machines/general-server/pifinder-server.nix
        ./modules/simple-mail-server.nix
        ./modules/nightsky-mail.nix
        ./modules/python.nix
	./modules/openssh.nix
	./modules/fail2ban.nix
        ./modules/automatic-nix-gc.nix
        { services.automatic-nix-gc.enable = true; }
        home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "backup";
            extraSpecialArgs = { hostname = "general-server"; inherit inputs; };
            users.${user} = {
              imports = [ ./modules/home-manager ];
            };
          };
        }
      ];
    };
    nixosConfigurations."nixtop" = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        nixosBase
        {
          nixpkgs.config = nixpkgsConfig;
          nixpkgs.overlays = overlays;
        }
        ./modules/nix-github-token.nix
        ./machines/nixtop/configuration.nix
        ./machines/nixtop/config.nix
        disko.nixosModules.disko
        nixos-hardware.nixosModules.framework-desktop-amd-ai-max-300-series
        ./modules/default-browser.nix
        ./modules/desktop.nix
        ./modules/openssh.nix
        ./modules/python.nix
        ./modules/ai.nix
        ./modules/gufo.nix
        ./modules/printing.nix
        ./modules/scanning.nix
        ./modules/games.nix
        ./modules/linux/avahi.nix
        ./modules/linux/pifinder-telemetry-server.nix
        ./modules/rclone-gdrive.nix
        ./modules/anydesk.nix
        ./modules/dropbox.nix
        ./modules/automatic-nix-gc.nix
        { services.automatic-nix-gc.enable = true; }
        {
          nixpkgs.overlays = [
            inputs.grower.overlays.default
            # With nixpkgs 2786a2a (2026-11-21) the link of grower stops with
            # "cannot find -lsqlite3". The sqlite library from nixpkgs fixes the
            # link. Move this to the grower repo.
            (final: prev: {
              grower = prev.grower.overrideAttrs (old: {
                buildInputs = (old.buildInputs or [ ]) ++ [ final.sqlite ];
              });
            })
          ];
        }
        inputs.grower.nixosModules.default
        {
          services.grower = {
            enable = true;
            # Run as mike (with CAP_DAC_READ_SEARCH from the module) so the DB
            # lives in mike's home and `grower report`/`diff` need no sudo.
            user = "mike";
            group = "users";
            dbDir = "/home/mike/.local/share/grower";
            # Whole machine, but skip what isn't local disk or would double-count.
            # one_filesystem stays false: btrfs gives each subvolume (/home, /nix,
            # /persist) a distinct st_dev, so excludes — not device boundaries —
            # are the right tool here.
            excludes = [
              "/proc" "/sys" "/dev" "/run"  # pseudo-filesystems
              "/.snapshots"                 # btrfs snapshots — would double-count live subvolumes
              "/mnt"                        # external/network/removable mounts (openclaw, rigel-music, pifinder, usb, sdcard, …)
              "/home/mike/GoogleDrive"      # rclone Google Drive (remote)
            ];
          };
        }
        omarchy-nix.nixosModules.default
        home-manager.nixosModules.home-manager
        {
          # Configure omarchy
          omarchy = {
            username = "mike";
            full_name = "Mike Rosseel";
            email_address = "mike.rosseel@gmail.com";
            theme = "tokyo-night";
            scale = 1;
            browser = "brave";
            terminal = "kitty";
            # Upstream went opt-in for the docker group (it is root-equivalent);
            # keep passwordless docker here. Remove to get the prompt-gated default.
            containers.sudoless_docker = true;
            seamless_boot = {
              enable = true;
              username = "mike";
            };
            voxtype = {
              enable = true;
              # Personal dictation vocabulary (initial_prompt + replacements for
              # PiFinder, Hyprland, NixOS...). Seeded once; edits at runtime stick.
              config_file = ./machines/nixtop/voxtype.toml;
            };
            # Hex is the dictation backend here. Voxtype stays installed as the
            # fallback. Select it with `omarchy default dictation hex`.
            hex.enable = true;
            # Bound below as SUPER + F1..F10; this only teaches the bar to show them.
            shell.workspace_count = 20;
            # Replaces the old linuxPackages_7_0 pin in machines/nixtop/configuration.nix.
            # "omarchy" would build upstream 7.2.5 here instead, about 37 minutes a time.
            kernel = "zen";
          };

          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "backup";
            extraSpecialArgs = { hostname = "nixtop"; inherit inputs; };
            users.${user} = {
              imports = [
                ./modules/home-manager
                ./modules/home-manager/thunderbird.nix
                ./modules/home-manager/rex.nix
                omarchy-nix.homeManagerModules.default
              ];

              # Override keyboard layout to Dvorak (omarchy-nix defaults to us)
              wayland.windowManager.hyprland.settings.input.kb_layout = "us";
              wayland.windowManager.hyprland.settings.input.kb_variant = "dvorak";

              # Capture full Hyprland logs to diagnose AMDGPU/SMU-induced renderer aborts
              wayland.windowManager.hyprland.settings.debug.disable_logs = false;

              # Put the saved windows back after every login, a crash included.
              # The log is in ~/.local/state/hypr-session/restore.log.
              wayland.windowManager.hyprland.settings."exec-once" = [ "/home/mike/.local/bin/hypr-restore-session --auto" ];

              # Omarchy's capture flow owns Print; only redirect where it saves.
              wayland.windowManager.hyprland.settings.env = [ "OMARCHY_SCREENSHOT_DIR,/home/mike/Downloads" ];

              # Window rules. They cannot go in extraConfig: omarchy-nix
              # translates that line by line and only understands bind and
              # exec directives, so a windowrule would come out as
              # "-- [hm-untranslated 'windowrule']" and do nothing. Hyprland
              # 0.55 loads Lua only, and the require list in hyprland.lua is
              # fixed, so this file is pulled in from monitors.lua below.
              xdg.configFile."hypr/windows.lua".text = ''
                -- Window rules, loaded from monitors.lua.
                -- See https://wiki.hypr.land/Configuring/Basics/Window-Rules/

                -- The Android emulator opens two windows and both are class
                -- Emulator: the phone, and a narrow strip of controls beside
                -- it. Tiled, the phone takes a whole column of the workspace
                -- for something that only needs to be glanced at, so both
                -- float and the phone gets a size that suits a 1920x1200
                -- screen.
                o.window({ class = "^Emulator$", title = "^Android Emulator" }, {
                  float = true,
                  size = { 380, 800 },
                  center = true,
                })

                o.window({ class = "^Emulator$", title = "^Emulator$" }, {
                  float = true,
                })

                -- The browser Claude tests pages with (Playwright, configured
                -- in ~/.claude/playwright-mcp.json) starts with this class. It
                -- opens on workspace 11 and does not take the focus, so a
                -- test does not land on the screen being worked on. Go to
                -- workspace 11 to watch it.
                o.window({ class = "^claude-test-browser$" }, {
                  workspace = "11 silent",
                })
              '';

              # Managing this file here makes it read-only, so the omarchy-menu
              # Setup > Monitors editor cannot write to it anymore.
              xdg.configFile."hypr/monitors.lua".text = ''
                -- See https://wiki.hypr.land/Configuring/Basics/Monitors/
                -- List current monitors and supported resolutions with: hyprctl monitors all

                -- hyprland.lua has a fixed require list and no slot for window
                -- rules, so they are bootstrapped from here. They live in
                -- hypr/windows.lua, not in this file.
                require("hypr.windows")

                local omarchy_gdk_scale = 1
                local omarchy_monitor_scale = 1

                hl.env("GDK_SCALE", tostring(omarchy_gdk_scale))
                hl.monitor({ output = "", mode = "preferred", position = "auto", scale = omarchy_monitor_scale })

                -- Scratchpad override: cover 90% of the screen instead of the default 50%.
                -- This file loads after default/hypr/qconsole.lua, so these handlers run
                -- after its fit() on the same events and the rule written here wins.
                local share = 0.9
                local covering = nil

                local function cover(bottom)
                  if covering == bottom then
                    return
                  end
                  covering = bottom

                  hl.workspace_rule({
                    workspace = "special:scratchpad",
                    gaps_in = 0,
                    gaps_out = { top = 0, right = 0, bottom = bottom, left = 0 },
                    no_border = true,
                    on_created_empty = "[workspace special:scratchpad silent] omarchy-agent",
                  })
                end

                local function fit()
                  local monitor = hl.get_active_monitor()
                  if not monitor or not monitor.scale or monitor.scale <= 0 then
                    return
                  end

                  local reserved = monitor.reserved or { top = 0, bottom = 0 }
                  local usable = monitor.height / monitor.scale - reserved.top - reserved.bottom

                  cover(math.max(0, math.floor(usable * (1 - share))))
                end

                fit()
                hl.on("monitor.layout_changed", fit)
                hl.on("monitor.focused", fit)
              '';

              # Hyprwhspr speech-to-text keybinding
              wayland.windowManager.hyprland.extraConfig = ''
                bindd = SUPER ALT, D, Speech-to-text, exec, bash -c 'if [[ -f ~/.config/hyprwhspr/recording_status && $(cat ~/.config/hyprwhspr/recording_status) == "true" ]]; then echo stop > ~/.config/hyprwhspr/recording_control; else echo start > ~/.config/hyprwhspr/recording_control; fi'

                # Hard-recover the Wave:3 mic if its USB firmware hangs (-110); fix-wave3 lives in nixtop/config.nix
                bindd = SUPER CTRL, R, Fix Wave3 mic, exec, fix-wave3

                # The Voxtype dictation keys, now for any backend. Upstream moved
                # dictation to Alt + Space and Right Alt, and its migration
                # 1793477875 keeps these keys for existing users in bindings.lua.
                # Here bindings.lua is generated, so the keys are set here.
                bindd = SUPER CTRL, X, Toggle dictation, exec, omarchy-dictation toggle
                bindd = , F9, Start dictation (push-to-talk), exec, omarchy-dictation start
                binddr = , F9, Stop dictation (push-to-talk), exec, omarchy-dictation stop

                # Second workspace bank. Omarchy binds SUPER + 1..0 to workspaces
                # 1-10 and ships no more, so the function row drives 11-20 with the
                # same three actions. Pairs with omarchy.shell.workspace_count = 20.
                bindd = SUPER, F1, Switch to workspace 11, workspace, 11
                bindd = SUPER SHIFT, F1, Move window to workspace 11, movetoworkspace, 11
                bindd = SUPER SHIFT ALT, F1, Move window silently to workspace 11, movetoworkspacesilent, 11
                bindd = SUPER, F2, Switch to workspace 12, workspace, 12
                bindd = SUPER SHIFT, F2, Move window to workspace 12, movetoworkspace, 12
                bindd = SUPER SHIFT ALT, F2, Move window silently to workspace 12, movetoworkspacesilent, 12
                bindd = SUPER, F3, Switch to workspace 13, workspace, 13
                bindd = SUPER SHIFT, F3, Move window to workspace 13, movetoworkspace, 13
                bindd = SUPER SHIFT ALT, F3, Move window silently to workspace 13, movetoworkspacesilent, 13
                bindd = SUPER, F4, Switch to workspace 14, workspace, 14
                bindd = SUPER SHIFT, F4, Move window to workspace 14, movetoworkspace, 14
                bindd = SUPER SHIFT ALT, F4, Move window silently to workspace 14, movetoworkspacesilent, 14
                bindd = SUPER, F5, Switch to workspace 15, workspace, 15
                bindd = SUPER SHIFT, F5, Move window to workspace 15, movetoworkspace, 15
                bindd = SUPER SHIFT ALT, F5, Move window silently to workspace 15, movetoworkspacesilent, 15
                bindd = SUPER, F6, Switch to workspace 16, workspace, 16
                bindd = SUPER SHIFT, F6, Move window to workspace 16, movetoworkspace, 16
                bindd = SUPER SHIFT ALT, F6, Move window silently to workspace 16, movetoworkspacesilent, 16
                bindd = SUPER, F7, Switch to workspace 17, workspace, 17
                bindd = SUPER SHIFT, F7, Move window to workspace 17, movetoworkspace, 17
                bindd = SUPER SHIFT ALT, F7, Move window silently to workspace 17, movetoworkspacesilent, 17
                bindd = SUPER, F8, Switch to workspace 18, workspace, 18
                bindd = SUPER SHIFT, F8, Move window to workspace 18, movetoworkspace, 18
                bindd = SUPER SHIFT ALT, F8, Move window silently to workspace 18, movetoworkspacesilent, 18
                bindd = SUPER, F9, Switch to workspace 19, workspace, 19
                bindd = SUPER SHIFT, F9, Move window to workspace 19, movetoworkspace, 19
                bindd = SUPER SHIFT ALT, F9, Move window silently to workspace 19, movetoworkspacesilent, 19
                bindd = SUPER, F10, Switch to workspace 20, workspace, 20
                bindd = SUPER SHIFT, F10, Move window to workspace 20, movetoworkspace, 20
                bindd = SUPER SHIFT ALT, F10, Move window silently to workspace 20, movetoworkspacesilent, 20
              '';
            };
          };
        }
      ];
    };
    nixosConfigurations."proxnix" = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; copyparty = inputs.copyparty; };
      modules = [
        nixosBase
        ./modules/nix-github-token.nix
        ./machines/proxnix/configuration.nix
        ./machines/proxnix/config.nix
        ./machines/proxnix/copyparty.nix
        ./machines/proxnix/samba.nix
        ./machines/proxnix/music-mirror.nix
        ./machines/proxnix/couchdb.nix
        ./machines/proxnix/minecraft.nix
        ./machines/proxnix/homepage.nix
        ./machines/proxnix/lnd-backup.nix
        inputs.nix-minecraft.nixosModules.minecraft-servers
        { nixpkgs.overlays = [ inputs.nix-minecraft.overlay ]; }
        ./modules/openssh.nix
        ./modules/fail2ban.nix
        ./modules/linux/avahi.nix
        ./modules/automatic-nix-gc.nix
        { services.automatic-nix-gc.enable = true; }
        home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            backupFileExtension = "backup";
            extraSpecialArgs = { hostname = "proxnix"; inherit inputs; };
            users.${user} = {
              imports = [ ./modules/home-manager ];
            };
          };
        }
      ];
    };
    homeManagerConfigurations."piDSC" = home-manager.lib.homeManagerConfiguration {
      pkgs = nixpkgs.legacyPackages."aarch64-linux";
      extraSpecialArgs = { inherit inputs; };
      modules = [
        ./modules/home-manager
        {
          home.stateVersion = "23.11";
        }
      ];
    };
  };
}
