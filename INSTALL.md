# Installing

End-to-end recipe for laying this flake down on a NixOS host. Most steps
generalize; the bits that don't (NVMe device name, hostname, real name, etc.)
are called out.

If you're adapting this to a different machine:

- Add `hosts/<your-host>/` (mirror `hosts/tehunicorn/`).
- Update `mkHost { hostname = "..."; }` in `flake.nix`.
- Adjust `users.nix` (name, SSH keys, `hashedPasswordFile` path).
- Pick an appropriate `nixos-hardware` module for the target laptop.

---

## 1. Boot the installer

Flash a NixOS minimal ISO to a USB stick. Boot the laptop from it (F12 on
Framework's boot menu).

## 2. Get the flake onto the installer

```sh
# (a) Clone from GitHub (if it lives there)
mkdir -p /tmp/nl && cd /tmp/nl
git clone https://github.com/<you>/<repo>.git .

# (b) Copy from a USB stick
sudo mount /dev/sdX1 /mnt && rsync -av /mnt/<repo>/ /tmp/nl/

# (c) rsync from another machine on the LAN
rsync -avz --exclude='.git' <user>@<host>:<path>/ /tmp/nl/
```

## 3. Write the install LUKS passphrase to a file

disko's non-interactive mode needs the passphrase in a file (cryptsetup
otherwise reads `/dev/tty`, which a script can't drive):

```sh
echo -n "<install-passphrase>" | sudo tee /tmp/disko-passphrase >/dev/null
sudo chmod 600 /tmp/disko-passphrase
```

This passphrase will be replaced post-install (step B).

## 4. Format + mount via disko

⚠ Confirm the target disk before running. This wipes it.

```sh
cd /tmp/nl
lsblk     # confirm nvme0n1 is the right disk; adjust hosts/<host>/default.nix's diskoArgs if not
sudo nix --experimental-features 'nix-command flakes' \
  run 'github:nix-community/disko/latest#disko' -- \
  --mode destroy,format,mount \
  --flake '.#<host>' \
  --yes-wipe-all-disks
```

Resulting layout: ESP + LUKS → BTRFS subvols (`@`, `@home`, `@nix`, `@log`,
`@swap`), all mounted under `/mnt`.

## 5. Write the password hash

`users.nix` references `/etc/nixos-secrets/<user>` via `hashedPasswordFile`,
so no hash lives in the repo. Write it while `/mnt` is still mounted:

```sh
sudo mkdir -p /mnt/etc/nixos-secrets
mkpasswd -m sha-512 | sudo tee /mnt/etc/nixos-secrets/<user> >/dev/null
sudo chmod 600 /mnt/etc/nixos-secrets/<user>
```

If this file is missing at activation, `nixos-install` fails — by design,
to avoid silently creating a password-less account.

## 6. Build + install

nix has a long-standing bug with `path:` flake inputs that aborts mid-build
during install. Workaround: ship the flake as a tarball.

```sh
tar --exclude='.git' --mtime='2026-01-01' -czf /tmp/flake.tar.gz .

SYSTEM=$(sudo nix --experimental-features 'nix-command flakes' build \
  "tarball+file:///tmp/flake.tar.gz#nixosConfigurations.<host>.config.system.build.toplevel" \
  --store /mnt --no-write-lock-file --no-link --print-out-paths --refresh)

sudo nixos-install --root /mnt --system "$SYSTEM" \
  --no-root-passwd --no-channel-copy
```

`--no-root-passwd` is fine because root is locked declaratively
(`users.users.root.hashedPassword = "!"`); sudo via the wheel group.

## 7. Reboot

```sh
sudo reboot
```

First boot prompts for the install LUKS passphrase, then the regreet
greeter. Log in as your declared user. Open a terminal and continue with
the post-install steps below.

---

# Post-install

In order — later steps depend on earlier ones.

## A. Wi-Fi + the flake on disk

NetworkManager is running but no networks are saved:

```sh
nmtui                                              # or: nmcli device wifi connect SSID password 'PW'
ping -c 2 1.1.1.1
```

The flake needs to live at the path `programs.nh.flake` points to (default
`~/Codez/<repo>`):

```sh
mkdir -p ~/Codez
git clone https://github.com/<you>/<repo>.git ~/Codez/<repo>
```

## B. Real LUKS passphrase

Add your real passphrase, then drop the install one:

```sh
sudo cryptsetup luksAddKey /dev/disk/by-partlabel/disk-main-luks
# Enter the install passphrase to unlock, then your real one twice.

sudo cryptsetup luksRemoveKey /dev/disk/by-partlabel/disk-main-luks
# Enter the install passphrase one more time to remove that slot.
```

## C. Hibernation `resume_offset=`

The BTRFS swapfile's physical offset needs to be on the kernel cmdline so
the kernel can find the swap area at resume time:

```sh
sudo btrfs inspect-internal map-swapfile -r /swap/swapfile
# prints: Resume offset:    <N>
```

Edit `hosts/<host>/default.nix` and set:

```nix
boot.resumeDevice = "/dev/mapper/cryptroot";
boot.kernelParams = [ "resume_offset=<N>" ];
```

Then:

```sh
nh os switch
systemctl hibernate     # smoke test
```

## D. Secure Boot

`secureBoot.enable = false` on first boot — lanzaboote needs keys before it
can sign anything.

```sh
sudo sbctl create-keys
# Reboot into firmware → clear Platform Key → "Setup Mode" enabled.
# Back in NixOS:
sudo sbctl enroll-keys --microsoft     # keep MS keys for Thunderbolt etc.
```

Flip `secureBoot.enable = true` in your host module:

```sh
nh os switch
sudo sbctl verify              # confirm every EFI image is signed
# Reboot, re-enable "Enforce Secure Boot" in BIOS, save & exit.
sudo sbctl status              # expect: Setup Mode disabled, Secure Boot enabled
```

## E. 1Password SSH agent

In the GUI: **Settings → Developer**
- ✓ Use the SSH agent
- ✓ Integrate with 1Password CLI

Decline 1Password's offers to edit `~/.ssh/config` and `~/.gitconfig` —
home-manager owns those.

Verify:

```sh
echo $SSH_AUTH_SOCK             # should be ~/.1password/agent.sock
ssh-add -l                      # lists exposed pubkeys
ssh -T git@github.com           # smoke test (tap to unlock 1P if prompted)
```

## F. Git commit signing via 1Password

Pick (or create) an SSH signing key in 1Password, copy its public key, then:

```sh
cat > ~/.gitconfig_local <<'EOF'
[user]
  signingkey = key::ssh-ed25519 AAAA... your-comment
EOF
```

Also add the same public key string to `home/<user>/git.nix`'s
`allowed_signers` text (so `git log --show-signature` verifies your own
commits) and rebuild.

Test in a throwaway repo:

```sh
cd /tmp && mkdir sign-test && cd sign-test && git init -b main
git commit --allow-empty -m "sign test"     # 1P will prompt — tap YubiKey
git log --show-signature -1                 # expect: Good "git" signature
```

Optional: upload the same public key to GitHub → Settings → SSH and GPG keys
as a **Signing key** for the "Verified" badge.

## G. YubiKey for sudo (`pam_u2f`)

```sh
mkdir -p ~/.config/Yubico
nix-shell -p pam_u2f --run 'pamu2fcfg > ~/.config/Yubico/u2f_keys'
# Tap when it blinks.

# Backup key (recommended):
pamu2fcfg -n >> ~/.config/Yubico/u2f_keys
```

`sudo` now accepts a tap in place of the password (`control = "sufficient"`).

## H. Fingerprint reader

`hardware.sane.enable` + `services.fprintd.enable` are already on. Enroll
a finger:

```sh
fprintd-enroll                  # default right index
fprintd-enroll -f left-index    # add more if you want
```

Hyprlock uses its built-in fingerprint support. Sudo uses fingerprint through PAM.
SDDM/greetd login is password-only by design — physical access boundary.

## I. Tailscale

```sh
sudo tailscale up --operator=$USER
```

To preserve your existing tailnet identity (so SSH known_hosts, ACLs, etc.
keep working), restore `/var/lib/tailscale/` from your backup *before*
running `tailscale up`.

## J. Snapper (optional)

Uncomment the import in `hosts/common.nix`:

```nix
../modules/system/snapshots.nix
```

Then `nh os switch` and verify:

```sh
sudo snapper -c root list
sudo snapper -c home list
```

## K. `/etc/hosts` (hand-managed)

`modules/system/hosts.nix` disables NixOS's generated `/etc/hosts`
(`environment.etc.hosts.enable = false`) so dev/internal host overrides can live
in the file directly — kept out of this public repo and editable without a
rebuild. The trade-off: it's not declarative, so on a fresh install you recreate
it by hand (the boilerplate NixOS used to add is now your responsibility).

After the first `nh os switch`, the managed `/etc/hosts` symlink is gone — seed a
real file (it persists across rebuilds/reboots):

```sh
sudo rm -f /etc/hosts        # drop any leftover managed symlink
sudo tee /etc/hosts >/dev/null <<'EOF'
127.0.0.1   localhost
::1         localhost
127.0.0.2   tehunicorn

# local dev override example
127.0.0.1 app.example.internal auth.example.internal

# internal clusters — uncomment as needed (mutually exclusive with the local
# line above for overlapping names; last match wins)
#192.168.x.x  <internal hostnames>
EOF
```

## L. Chrome certificate authorities and smartcard

Browser trust is intentionally runtime state. Nix installs the tooling and
smartcard services, but it never evaluates or copies private/local PKI files
into the Nix store.

Restore the ignored files into these directories:

```text
assets/pki/
├── certificate-authorities/   # PEM/DER CAs trusted for TLS
└── smartcard/                  # DoD/smartcard PEM, DER, or PKCS#7 bundles
```

Every certificate in `certificate-authorities/` is treated as an explicit TLS
trust anchor. Self-signed certificates in `smartcard/` are trusted as roots;
the remaining certificates are installed as intermediates. Private keys are
rejected.

Close Chrome/Chromium, preview the reconciliation, and apply it:

```sh
sync-browser-pki --dry-run
sync-browser-pki
```

The command synchronizes both `~/.pki/nssdb` and an existing legacy
`~/.local/share/pki/nssdb`. Adding a file installs it; removing a file removes
the corresponding managed NSS entry on the next synchronization. A missing
source directory aborts without cleanup, while an existing empty directory
intentionally removes all entries owned by that source.

To remove every certificate owned by this tool while preserving unrelated NSS
entries:

```sh
sync-browser-pki --dry-run --purge
sync-browser-pki --purge
```

## M. Smoke tests

```sh
systemctl status pipewire wireplumber tailscaled
nmcli device wifi list | head
bluetoothctl show

systemctl --user list-units --type=scope | grep hyprland     # UWSM-scoped session
echo $PATH | tr ':' '\n'                                     # PATH baked in
echo $SSH_AUTH_SOCK $GOPATH $EDITOR
timedatectl | grep zone

sudo systemctl hibernate                                     # resume test
```

---

# Headless server install (tehfox)

`tehfox` is a headless host (`hosts/tehfox/`): the server-safe base
(`hosts/common.nix`) without the desktop profile. It differs from the laptop
flow above in a few deliberate ways:

- **No LUKS** — `modules/disko/btrfs.nix` (plain btrfs), so it boots straight to
  the network with no passphrase prompt. Skip steps 3, B and C entirely.
- **No Secure Boot, no hibernation** — skip D; there's no `resume_offset`.
- **No GUI** — no greeter; access is over the network only.

## Build elsewhere, copy the closure in

The CUDA build (`ollama-cuda`) is not on `cache.nixos.org` (unfree), so it
compiles from source. Build the whole system on a fast machine **once** and copy
the closure to the target instead of rebuilding on the box. Both must be
`x86_64-linux`.

```sh
# On the build machine:
SYS=$(nix build .#nixosConfigurations.tehfox.config.system.build.toplevel \
  --no-link --print-out-paths)

# Partition/mount the target via disko (see step 4; uses the by-id disk in
# hosts/tehfox/default.nix), write the password hash (step 5), then stream the
# closure straight into the mounted target store — exporting/importing as root
# sidesteps signature/trusted-user checks:
nix-store --export $(nix-store -qR "$SYS") \
  | ssh <user>@<installer> 'sudo nix-store --store /mnt --import'

# On the installer — installs the bootloader + profile, no rebuild:
ssh <user>@<installer> \
  "sudo nixos-install --root /mnt --system $SYS --no-root-passwd --no-channel-copy"
```

> Tip: if the build machine and target are on the same LAN behind a slow Wi-Fi
> hop, pin the transfer to the wired NIC with a temporary host route on the
> sender: `sudo ip route add <target-ip>/32 dev <eth> src <eth-ip>` (it's
> non-persistent; `ip route del` to undo).

## Clean up dual-boot EFI entries

A disk that previously held Windows leaves stale `Boot####` entries (and the
new "Linux Boot Manager" lands last in `BootOrder`), so the firmware can boot
the wrong thing — especially headless. Fix before first reboot:

```sh
efibootmgr -v                       # identify entries
efibootmgr -b <windows-num> -B      # delete stale Windows / old-ESP entries
efibootmgr -o <linux-num>,<usb...>  # put Linux Boot Manager first
```

## First boot: remote access bootstrap

The committed config has **OpenSSH disabled** — access is Tailscale SSH only
(`services.tailscale.extraUpFlags = [ "--ssh" ]`), which needs `tailscale up`
to have run. On a fresh install that's a chicken-and-egg, so bootstrap once at a
physical console (or temporarily set `services.openssh.enable = true` for the
first boot):

```sh
sudo tailscale up --ssh --advertise-exit-node    # advertise omitted if not an exit node
```

Then it's reachable as `tailscale ssh eddiezane@tehfox` from any tailnet device.
The password account stays as the console/recovery fallback. If you advertise an
exit node, **approve it** in the admin console (machine `⋯` → Edit route
settings); `useRoutingFeatures = "both"` already enables IP forwarding.

## Wake-on-LAN

`networking.interfaces.<if>.wakeOnLan.enable = true` arms the NIC declaratively
(systemd `.link` → `WakeOnLan=magic`). The rest is firmware + sender:

- **BIOS**: enable "Power On By PCIe / Wake on LAN" and **disable ErP / deep
  S5** (ErP cuts standby power to the NIC — the usual reason WoL fails).
- **Verify**: `sudo ethtool <if> | grep Wake-on` → `g`; and
  `cat /sys/class/net/<if>/device/power/wakeup` → `enabled`.
- **Send** from any device on the same L2 segment (magic packets don't route):
  `wol <mac>`. To wake from off-LAN, broadcast from an always-on box on that
  segment (a Pi, the router) reached over Tailscale.

## Ongoing rebuilds

The flake lives at `~/Codez/dotfiles` (cloned from GitHub). Update with the
normal loop — **run it from a Tailscale SSH session** so disabling/restarting
network services can't cut you off mid-switch:

```sh
cd ~/Codez/dotfiles && git pull
sudo nixos-rebuild switch --flake .#tehfox     # or: nh os switch
```

## Headless Framework server (tehbadger)

`tehbadger` uses the same server base as `tehfox`, plus Docker and libvirt so
small services can run in containers and Home Assistant OS can later run as a
KVM guest. It does not enable Home Assistant or Pi-hole yet. The target is a
Framework 13 12th-gen Intel i7-1260P with 64 GB RAM and a 1 TB Samsung 980 PRO.

### Recommended install: standard NixOS minimal ISO

Use the normal NixOS minimal installer ISO. A custom ISO would still need the
same disk identification, disko formatting, password secret, and bootloader
installation steps; it mainly pays off for repeated offline installs. The
standard ISO is easier to update and recover with.

Install the NVMe internally rather than formatting it while it is in the USB
enclosure. Boot the ISO on the Framework, connect it to the network, and use
the installer console. Confirm the target disk:

```sh
lsblk -o NAME,MODEL,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS
ls -l /dev/disk/by-id
cat /sys/block/nvme0n1/device/model
```

The committed host targets `/dev/nvme0n1`, which is appropriate for this
dedicated machine only if the verification above shows the 1 TB 980 PRO. The
next command erases that disk.

From a checkout of this repository on the installer:

```sh
cd ~/Codez/dotfiles
sudo nix run github:nix-community/disko/latest#disko -- \
  --mode destroy,format,mount --flake .#tehbadger --yes-wipe-all-disks
sudo mkdir -p /mnt/etc/nixos-secrets
mkpasswd -m sha-512 | sudo tee /mnt/etc/nixos-secrets/eddiezane >/dev/null
sudo chmod 600 /mnt/etc/nixos-secrets/eddiezane
sudo nixos-install --flake .#tehbadger --no-root-passwd --no-channel-copy
reboot
```

The layout creates a GPT/EFI + Btrfs disk with separate `/`, `/home`, `/nix`,
`/var/log`, and swapfile subvolumes. The first boot needs a physical-console
bootstrap because SSH is intentionally disabled:

```sh
sudo tailscale up --ssh
```

After that, use `tailscale ssh eddiezane@tehbadger`. Home Assistant OS can be
imported as a VM later; keeping it isolated makes the Raspberry Pi migration
and rollback much easier.

### Optional: build the system before booting the target

The server configuration is light enough to build on another x86_64 NixOS
machine, then transfer the closure to the installer. This is useful when the
installer has slow or unreliable Internet, but it is not a different operating
system image:

```sh
# On the build machine, from a clean checkout containing the host files:
SYS=$(nix build .#nixosConfigurations.tehbadger.config.system.build.toplevel \
  --no-link --print-out-paths)
nix-store --export $(nix-store -qR "$SYS") > /tmp/tehbadger-closure-export
printf '%s\n' "$SYS" > /tmp/tehbadger-system-path
```

On the installer, after disko has mounted `/mnt`, copy the closure into the
target store (using SSH from the installer or a removable drive), then install
with:

```sh
SYS=$(cat /path/to/tehbadger-system-path)
sudo nix-store --store /mnt --import < /path/to/tehbadger-closure-export
sudo nixos-install --root /mnt --system "$SYS" \
  --no-root-passwd --no-channel-copy
```

For a first installation, building directly from the minimal ISO is simpler;
the prebuilt-closure route is an optimization, not a requirement.
