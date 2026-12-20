# User-level packages. Per-project devShells (flake.nix + nix-direnv) cover
# language toolchains for individual repos; this list is for things that
# should be globally available.
{ pkgs, ... }:

{
  home.packages = with pkgs; [
    # CLI utilities
    bat
    btop
    eza
    gnupg
    htop
    inotify-tools
    jq
    noti
    picocom
    pinentry-gnome3
    pwgen
    openssl
    ripgrep
    rsync
    sshfs
    tree
    yq-go

    # Development tools
    claude-code
    codex
    docker-compose
    glow
    google-cloud-sdk
    pnpm
    uv

    # Go
    go
    gopls
    gotools

    # Default Rust toolchain; project-specific toolchains come from devShells.
    rustc
    cargo
    rustfmt
    clippy
    rust-analyzer
  ];
}
