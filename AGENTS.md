# AGENTS.md

NixOS and nix-darwin configuration for all machines, as one flake. home-manager manages the dotfiles on every machine.

## Layout

- `flake.nix`: inputs and one output per machine.
- `machines/<name>/`: configuration for one machine.
- `modules/`: shared modules. `modules/darwin/` is for macOS only. `modules/home-manager/` is the user environment for all machines.
- `config/`: app configuration that home-manager links into place (`nvim/`, `streamdeck/`, `scripts/`).
- `overlays/`: package fixes and overrides.

## Machines

- `airelon`: macOS (aarch64), nix-darwin with Homebrew for casks.
- `nixtop`: NixOS desktop with omarchy. Framework Desktop, AMD Ryzen AI 395, 128 GB RAM. Runs the local AI workloads.
- `nix270`: NixOS desktop with omarchy.
- `nixair`: NixOS desktop with GNOME.
- `general-server`: NixOS server. Caddy, mail, web apps, auto-update.
- `proxnix`: NixOS VM on Proxmox. copyparty, Samba, CouchDB, music mirror.
- `piDSC`: home-manager only, aarch64 Linux (`homeManagerConfigurations.piDSC`).

## Commands

```bash
sudo darwin-rebuild switch --flake ~/nixos-config/.#airelon   # alias: nixswmac
sudo nixos-rebuild switch --flake ~/nixos-config/.#<machine>  # alias: nixsw
sudo nixos-rebuild build --flake ~/nixos-config/.#<machine>   # build only
nix flake update                                              # aliases nixup / nixupmac also switch
```

## Rules

- Build before you switch.
- Never change files in `~/.config` or other dotfiles directly. Put the configuration in this repo through home-manager.
- The home-manager modules are shared by all machines. Guard platform-specific settings with `isDarwin` or `lib.optionals`.
