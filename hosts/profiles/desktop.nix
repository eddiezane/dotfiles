# Desktop/workstation profile: GUI + laptop bundle layered on top of the
# server-safe base (hosts/common.nix). Imported by interactive hosts only
# (tehunicorn); headless hosts like tehfox leave it out.
{ pkgs, ... }:

{
  imports = [
    ../../modules/system/audio.nix
    ../../modules/system/bluetooth.nix
    ../../modules/system/desktop.nix        # Hyprland / greetd / portals
    ../../modules/system/fonts.nix
    ../../modules/system/printing.nix
    ../../modules/system/virtualization.nix # docker + libvirt + virt-manager (GUI)
    ../../modules/system/security.nix        # gnome-keyring, 1Password GUI, fprint/u2f PAM
    ../../modules/system/smartcard.nix
    ../../modules/system/stylix.nix
    ../../modules/system/hardware.nix        # fprintd, PPD, upower, bolt, IIO sensors
    ../../modules/system/hosts.nix           # hand-managed /etc/hosts (dev overrides)
    ../../modules/system/dns-local.nix       # loopback dnsmasq for wildcard dev/internal domains
    ../../modules/system/gaming.nix          # Steam, Proton, Gamescope, gaming tools
    # ../../modules/system/snapshots.nix     # snapper — opt in when wanted
  ];

  programs.nm-applet.enable = true; # NetworkManager tray applet (GUI)

  # Framework laptop CLI. Useless off a Framework.
  environment.systemPackages = [ pkgs.framework-tool ];

  # Layer the desktop home profile onto eddiezane's base home.
  home-manager.users.eddiezane.imports = [ ../../home/eddiezane/desktop.nix ];

  # Keep dconf activation from starting GVFS before login and leaving a stale ~/.gvfs mount.
  # TODO: Remove once the pinned Home Manager includes the fix:
  # https://github.com/nix-community/home-manager/issues/10203
  systemd.services.home-manager-eddiezane.environment.GIO_USE_VFS = "local";
}
