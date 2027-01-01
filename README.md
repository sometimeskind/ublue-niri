# ublue-niri

Custom [bootc](https://bootc-dev.github.io/bootc/) image for my laptop:
[Universal Blue base-main](https://github.com/orgs/ublue-os/packages) (DE-less
Fedora Atomic) + [niri](https://github.com/niri-wm/niri) +
[Dux Shell](https://duxlabs.dev/docs/dms/overview) (formerly DankMaterialShell, still
`dms` on the command line).

Built from [ublue-os/image-template](https://github.com/ublue-os/image-template).
GitHub Actions builds daily and on push to `main`, publishing to
`ghcr.io/sometimeskind/ublue-niri:latest` (cosign-signed, key in
`cosign.pub`).

## What's in the image

- **niri** (Fedora repos) with **xwayland-satellite** for X11 clients
- **Dux Shell** (`dms`) + **quickshell** (COPRs `duxlabs/dms`,
  `duxlabs/dux-repo`, `errornointernet/quickshell` — enabled at build time
  only) and **matugen**
- **greetd + dux-greeter** (binary `dms-greeter`) login on vt1
  (`system_files/etc/greetd/config.toml`), auto-logging `tom` into niri on
  boot (DMS locks the session at startup) — base-main has no display manager
  or fallback session. dms-greeter renders the DMS lock-screen UI as the
  login screen and generates its own niri config; `tuigreet` stays installed
  so swapping `default_session.command` back is the entire rollback
- **Ptyxis** terminal, **cliphist**/**wl-clipboard**, **zsh**
- **Nautilus** file manager (+ **gvfs-mtp**) — the one GUI app baked as an
  RPM: not on Flathub, and it needs host gvfs for trash/mounts/phones. The
  other GNOME core apps (Loupe, Papers, Showtime, Decibels) are Flatpaks from
  the dotfiles Brewfile
- Capture: **grim**/**slurp**/**swappy** (region → annotate), **zbar**
  (on-screen QR decode) and **tesseract** (region → OCR → clipboard);
  **ddcutil** for external-monitor brightness via DMS. DMS's own screenshot
  action hands off to swappy via `DMS_SCREENSHOT_EDITOR` in
  `system_files/usr/lib/systemd/user/dms.service.d/override.conf`
- **dux-search** (was danksearch) — the filesystem index behind file search
  in the DMS launcher (`dsearch.service`, enabled per-user)
- **udiskie** — removable-media automount as a user service; base-main has no
  desktop environment, so nothing else mounts a USB stick unless Nautilus is
  open
- **xdg-terminal-exec** — routes any app's "open a terminal" to Ptyxis
  (`/usr/share/xdg-terminal-exec/xdg-terminals.list`)
- `luks-tpm2-autounlock` — gum-driven toggle for TPM2 auto-unlock of the LUKS
  root, bound to PCR 7+14 so image rebuilds don't invalidate it (see below)
- `system-update` — bootc + Flatpak + brew updates in one command, plus a
  `brew bundle install --no-upgrade` pass so a package newly added to the
  dotfiles Brewfile is installed rather than waiting for the next manual
  `brew bundle`. It also warns when a firewalld zone or sshd drop-in in `/etc`
  differs from the image's copy in `/usr/etc` (missing or locally edited), since
  bootc then keeps the local file and the image's change never applies. And it
  warns when an update is staged but the running image is over a week old:
  staged updates apply only on a clean shutdown
- **UPower** powers off at 2% battery (`/etc/UPower/UPower.conf.d/`) instead of
  the stock `Auto`, which suspended until the battery died and so discarded the
  staged update
- **make**/**stow** so the dotfiles bootstrap works before brew is installed
- **gcc**/**gcc-c++**/**glibc-devel** — Homebrew on Linux needs a system C
  toolchain even for bottled formulae (its gcc post-install shells out to
  `/usr/bin/cc`; tap formulae without bottles refuse to install without one)
- NVIDIA's **GeForce NOW** Flatpak remote, preconfigured via
  `/etc/flatpak/remotes.d/GeForceNOW.flatpakrepo` — the dotfiles Brewfile
  installs `com.nvidia.geforcenow` from it
- **VS Code** (Microsoft repo RPM, repo disabled after install — updates come
  with image rebuilds; extensions via the dotfiles Brewfile)
- **Antigravity CLI** (`agy`) — Google ships only a curl|bash installer, so
  the build fetches the latest binary from its release manifest,
  sha512-verified. Self-update is disabled (read-only `/usr`): updates come
  with image rebuilds. Don't run the upstream installer on top; a
  `~/.local/bin/agy` would shadow the image's copy
- A DMS CLI policy (`/usr/share/dms/cli-policy.json`) re-enabling `dms setup`
  on this ostree image — upstream blocks it wholesale on immutable systems;
  only the greeter's `install`/`enable`/`uninstall` stay blocked (greetd is
  baked in). The standalone `dms-greeter` reads the same file
- Fonts: CaskaydiaCove Nerd Font (`cascadia-code-nf-fonts`), Inter
  (`rsms-inter-fonts`)

User-level config (niri config.kdl, DMS setup, shell) comes from
[sometimeskind/dotfiles](https://github.com/sometimeskind/dotfiles) (Stow);
GUI apps (Zen browser etc.) via Flatpak per its Brewfile.

## Consuming the image

From any Fedora Atomic/bootc install:

```bash
sudo bootc switch ghcr.io/sometimeskind/ublue-niri:latest
# or on rpm-ostree systems:
sudo rpm-ostree rebase ostree-unverified-registry:ghcr.io/sometimeskind/ublue-niri:latest
```

Then follow the dotfiles README ("Fedora Atomic laptop" section) for the home
directory: flathub remote + Zen flatpak, brew, stow, `dms setup`.

### Login screen

The greeter reads a synced copy of the DMS theme, not the live config, so run
this once as your user and again after theme or wallpaper changes:

```bash
dms-greeter sync
```

Greeter options live in DMS under Settings → Greeter. The greeter user and
`/var/cache/dms-greeter` come from the package's own `sysusers.d`/`tmpfiles.d`,
so they are recreated at boot and need nothing from this repo.

### Disk unlock

The root volume is LUKS. To stop typing the passphrase at every boot:

```bash
luks-tpm2-autounlock
```

It enrolls a TPM2 keyslot bound to PCR 7+14 (Secure Boot policy and shim/MOK
state) rather than 4+11, which change on every kernel update and would break
the unlock after each image rebuild. Say yes to the PIN prompt: PCR 7+14
alone unlock the disk for anyone who powers the laptop on, which is a
downgrade on a machine holding a 1Password session and a tailnet identity.
The passphrase keyslot is never touched and stays as recovery; re-running the
command and choosing Disable wipes the TPM2 slot again.

### Moshi (phone) access

`mosh` (client + server) and `moshi-hook`/`moshi` are baked into the image —
mosh as an RPM so inbound sessions find `/usr/bin/mosh-server` on the default
SSH-exec PATH, moshi-hook fetched checksum-verified from the vendor CDN at
image build (the daily rebuild tracks releases; `moshi-hook update` doesn't
apply on immutable `/usr`). The hardened `~/.config/moshi/config.toml`
(discovery/telemetry off) is pre-seeded via `/etc/skel` for users created on
this image; a pre-existing user (rebase case) must copy it from
`/etc/skel/.config/moshi/config.toml` **before** first running the daemon.
sshd and mosh-server are reachable **over the tailnet only** (homelab#2194):
the `tailnet` firewalld zone (`system_files/etc/firewalld/zones/tailnet.xml`,
bound to `tailscale0` and to the tailnet ranges `100.64.0.0/10` and
`fd7a:115c:a1e0::/48`) allows `ssh` and `mosh` (UDP 60000-61000), and the
`public` zone, which holds the wifi, allows neither. sshd is key-only
(`/etc/ssh/sshd_config.d/10-key-only.conf`). Both zone files ship in `/etc`,
so a machine that has edited a zone with `firewall-cmd --permanent` keeps its
own copy (`system-update` warns about it): check with the commands below
after an update.

```bash
firewall-cmd --get-active-zones           # tailnet: tailscale0 + the two sources
firewall-cmd --zone=public --list-services # no ssh, no mosh
sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication) '
```

Take a firewall change like this one only while sitting at the machine, and
check from the phone (Moshi over Tailscale) before walking away. If remote
access broke, either reopen the wifi side until the next reboot
(`sudo firewall-cmd --zone=public --add-service=ssh --add-service=mosh`, a
runtime-only change) or go back to the previous image
(`sudo bootc rollback && systemctl reboot`).
Then, per user:

```bash
moshi-hook pair --token <token from Moshi app: Settings -> Hooks>
moshi-hook service install  # user systemd unit for the daemon
moshi-hook host setup       # Easy Pair SSH/Mosh access (sshd is enabled by the image;
                            # reachability from the phone is via Tailscale)
```

Do **not** run `moshi-hook install`: the Claude Code hooks it would write already
ship in the stowed dotfiles settings (portable `command -v` form, dotfiles#60),
and it replaces the `~/.claude/settings.json` stow symlink with a plain file and
drops foreign hooks. `moshi-hook doctor` and the Moshi app will still report
"claude: hooks out of date" and suggest it; that is cosmetic (it compares
command strings, not events). `system-update` warns when a release wants a hook
the settings really lack (homelab#2094).

### Tailscale

`tailscale` is baked in and `tailscaled` enabled. The node login is
automated: the user timer `tailscale-autoconnect.timer` (globally enabled,
fires 2 min after login and every 15 min) runs `/usr/bin/tailscale-autoconnect`,
which does nothing while tailscaled is `Running` or was stopped on purpose with
`tailscale down`. When tailscaled reports `NeedsLogin` (fresh machine, expired
node key) it reads the auth key from 1Password (`op://Personal/Tailscale/auth key`,
so the 1Password CLI must already work for the user: `~/.config/op/config`
exists) and re-executes itself through `sudo -n` — allowed without a password
for `wheel` by `/etc/sudoers.d/tailscale-autoconnect`, for that one command
with no arguments — to run `tailscale up --auth-key=file:<root-only tmpfs
file> --operator=<user>`. The operator flag makes later plain `tailscale`
commands work without sudo. Node state persists in `/var/lib/tailscale`
across image updates, so in practice the key is used once per machine.

One-time tailnet-side setup: create a **reusable, pre-approved** auth key in
the Tailscale admin console (Settings -> Keys; the max 90-day key expiry only
limits how long the key can enrol new machines, joined nodes are unaffected)
and store it as the `auth key` field of the `Tailscale` login item in the
1Password `Personal` vault. Consider disabling key expiry for the node in the
admin console so the timer never has to re-enrol it. Right after a rebase you
can trigger it by hand instead of waiting:

```bash
systemctl --user start tailscale-autoconnect.service
tailscale status
```

## Working on this repo

- `just build ublue-niri latest` — local container build (needs podman)
- `just build-qcow2` / `just run-vm-qcow2` — build and boot a test VM
- Base image digest and Actions pins are Renovate-managed
  (`.github/renovate.json5`)
- `build_files/build.sh` is the package/service layer;
  `system_files/` is copied verbatim onto `/`

Branch + PR for every change; PR builds validate the image without
publishing. Pushes to `main` publish and sign — `SIGNING_SECRET` (cosign
private key) must exist as an Actions secret or the publish job fails.
