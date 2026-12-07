#!/bin/bash

set -ouex pipefail

# Copy the contents of system_files/ of the git repo to /
cp -avf "/ctx/system_files"/. /

### niri desktop stack — everything from Fedora repos
# base-main ships no desktop environment: niri is the only session, greetd +
# tuigreet is the login path, Ptyxis the terminal. xwayland-satellite is
# auto-spawned by niri for X11 clients. grim/slurp/swappy/zbar back the
# capture keybinds in dotfiles; ddcutil gives DMS external-monitor
# brightness over DDC/CI (i2c-dev loaded via /etc/modules-load.d).
# Nautilus is the one GUI app baked as an RPM: it is not on Flathub and needs
# host gvfs (trash, mounts; gvfs-mtp for phones) rather than a sandbox. The
# other GNOME core apps (Loupe, Papers, Showtime, Decibels) are Flatpaks from
# the dotfiles Brewfile.
# tesseract turns the same grim capture into text (the Mod+Shift+O OCR bind in
# dotfiles, borrowed from zirconium's zocr but without its screenshot-IPC
# polling loop, since grim writes to a pipe synchronously). udiskie automounts
# removable media, which nothing else does here: base-main has no desktop
# environment and udisks2 only mounts when Nautilus asks it to.
# xdg-terminal-exec routes any app's "open a terminal" to Ptyxis via
# /usr/share/xdg-terminal-exec/xdg-terminals.list. gum draws the prompts in
# luks-tpm2-autounlock.
dnf5 install -y \
    niri \
    xwayland-satellite \
    greetd \
    tuigreet \
    ptyxis \
    nautilus \
    gvfs-mtp \
    cliphist \
    wl-clipboard \
    grim \
    slurp \
    swappy \
    zbar \
    ddcutil \
    tesseract \
    udiskie \
    xdg-terminal-exec \
    gum \
    matugen \
    cascadia-code-nf-fonts \
    rsms-inter-fonts \
    zsh \
    mosh

### moshi-hook — Moshi phone-app bridge (agent approvals, SSH/Mosh hosting).
# Single static Go binary, no Fedora package. Fetched from the vendor CDN with
# checksum verification; the daily image rebuild tracks releases, so the
# self-updater (which couldn't write /usr anyway) is not needed. mosh above is
# baked as an RPM rather than left to the dotfiles Brewfile so inbound mosh
# finds /usr/bin/mosh-server on the default PATH of a non-interactive SSH exec.
# Per-user setup (config, pairing, daemon) stays a first-login step — see README.
MOSHI_VERSION="$(curl -fsSL https://cdn.getmoshi.app/hook/latest/version.txt | tr -d '[:space:]')"
MOSHI_BASE="https://cdn.getmoshi.app/hook/${MOSHI_VERSION}"
curl -fsSL "${MOSHI_BASE}/moshi-hook_Linux_x86_64.tar.gz" -o /tmp/moshi-hook.tgz
expected="$(curl -fsSL "${MOSHI_BASE}/checksums.txt" | grep 'moshi-hook_Linux_x86_64.tar.gz$' | awk '{print $1}')"
echo "${expected}  /tmp/moshi-hook.tgz" | sha256sum -c -
tar -xzf /tmp/moshi-hook.tgz -C /tmp moshi-hook
install -m 755 /tmp/moshi-hook /usr/bin/moshi-hook
# the installer normally creates both names; moshi = web client / tmux attach mode
ln -sf moshi-hook /usr/bin/moshi
rm -f /tmp/moshi-hook.tgz /tmp/moshi-hook

### sshd — inbound SSH/Mosh (mosh bootstraps over ssh). Fedora's presets leave
### it disabled, and `moshi-hook host setup` only starts it for the current
### boot, so without this a reboot leaves port 22 closed and Moshi reports
### "connection refused". Reachability stays tailnet-only via the firewalld
### zones and key-only via sshd_config.d (see README).
systemctl enable sshd.service

### Tailscale — RPM from the vendor repo (disabled after the build like the
### others: updates ride image rebuilds). tailscaled is enabled system-wide;
### node state lives in /var/lib/tailscale and survives image updates, so a
### machine only ever logs in once. That login is automated too:
### tailscale-autoconnect (system_files/usr/bin) runs from a user timer, and
### when tailscaled reports NeedsLogin it reads an auth key from 1Password
### and does `tailscale up` via a sudoers rule limited to that one command.
### Everything a phone reaches (Moshi/mosh) rides Tailscale — see README.
rpm --import https://pkgs.tailscale.com/stable/fedora/repo.gpg
curl -fsSL https://pkgs.tailscale.com/stable/fedora/tailscale.repo -o /etc/yum.repos.d/tailscale.repo
dnf5 install -y tailscale
dnf5 config-manager setopt tailscale-stable.enabled=0
systemctl enable tailscaled.service
chmod 0755 /usr/bin/tailscale-autoconnect
chmod 0440 /etc/sudoers.d/tailscale-autoconnect
visudo -cf /etc/sudoers.d/tailscale-autoconnect
systemctl --global enable tailscale-autoconnect.timer

### Bootstrap tools — the dotfiles flow is `git clone` + `make stow` before
### brew exists, so make and stow must come from the image.
dnf5 install -y make stow

### Homebrew prerequisites — Homebrew on Linux needs a system C toolchain
### (docs.brew.sh/Homebrew-on-Linux#requirements) even when everything is
### bottled: the gcc formula's post-install shells out to /usr/bin/cc to find
### glibc's crt*.o, and tap formulae without bottles (hashicorp/tap terraform,
### siderolabs/tap talosctl — plain binary downloads) refuse to install
### without one ("No developer tools installed").
dnf5 install -y gcc gcc-c++ glibc-devel

### Disaster-recovery tooling — homelab's scripts/op-vault-export.sh (and the
### restore path in its docs/1password-recovery.md) must work on a fresh
### machine BEFORE brew/dotfiles exist — that is exactly the scenario the
### export exists for — so its dependencies are baked rather than left to the
### Brewfile. age + jq come from Fedora; 1Password below. kubectl stays in
### the Brewfile: the script's cluster-marker refresh degrades to a warning
### without it.
dnf5 install -y age jq

### 1Password desktop + op CLI — RPMs from 1Password's repo, disabled after
### the build like the vscode repo below (updates ride image rebuilds). The
### desktop RPM needs the known ostree dance (recipe: rsturla/eternal-images,
### briorg/bluefin lineage):
###  - it installs into /opt/1Password, but /opt is a symlink to machine-local
###    /var/opt which is not shipped — relocate to /usr/lib/1Password and
###    recreate /opt/1Password as a boot-time tmpfiles.d symlink;
###  - its %post creates groups, but /etc/group is 3-way merged on deploy and
###    any real system has local edits, so image-built entries never land —
###    fixed-GID sysusers.d entries own the groups instead (created before the
###    install so the %post groupadds are no-ops at the same GIDs).
rpm --import https://downloads.1password.com/linux/keys/1password.asc
cat >/etc/yum.repos.d/1password.repo <<'REPO'
[1password]
name=1Password Stable Channel
baseurl=https://downloads.1password.com/linux/rpm/stable/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://downloads.1password.com/linux/keys/1password.asc
REPO

# Fixed GIDs: must be >1000 and never collide with real groups; normal user
# group GIDs are sequential from 1000, so park these well above.
GID_ONEPASSWORD=1790
GID_ONEPASSWORDCLI=1791
GID_ONEPASSWORDMCP=1792
cat >/usr/lib/sysusers.d/onepassword.conf <<EOF
g onepassword ${GID_ONEPASSWORD}
g onepassword-cli ${GID_ONEPASSWORDCLI}
g onepassword-mcp ${GID_ONEPASSWORDMCP}
EOF
systemd-sysusers /usr/lib/sysusers.d/onepassword.conf

# The %post also runs `mkdir -p /usr/local/bin` for its 1password-mcp symlink;
# during the build /usr/local dangles into /var, which makes mkdir -p (and so
# the whole dnf transaction) fail. Pre-create the target; the symlink it drops
# there is machine-local /var content that is not shipped either way.
mkdir -p "$(readlink -f /usr/local)/bin"
mkdir -p /var/opt
dnf5 install -y 1password 1password-cli
dnf5 config-manager setopt 1password.enabled=0

# Relocate out of unshipped /var/opt; /opt/1Password reappears at boot.
mv /var/opt/1Password /usr/lib/1Password
rm -f /usr/bin/1password
ln -s /opt/1Password/1password /usr/bin/1password
cat >/usr/lib/tmpfiles.d/onepassword.conf <<'EOF'
L  /opt/1Password  -  -  -  -  /usr/lib/1Password
EOF

# after-install.sh equivalent: setgid hardening on the helper binaries (no
# extra privileges — protects them from environmental tampering).
chgrp "${GID_ONEPASSWORD}" /usr/lib/1Password/1Password-BrowserSupport
chmod g+s /usr/lib/1Password/1Password-BrowserSupport
chgrp "${GID_ONEPASSWORDCLI}" /usr/bin/op
chmod g+s /usr/bin/op

### YubiKey support for the vault-export DR chain (homelab#1549): ykman for
### key management, age-plugin-yubikey so either YubiKey can decrypt the
### export on a fresh machine. Both talk CCID via PC/SC — pcsc-lite ships in
### the base but the socket is not enabled, so enable it here. There is no
### Fedora package for age-plugin-yubikey: hash-pinned upstream release
### binary (moshi-hook pattern). v0.5.1 published no Linux asset — bump past
### v0.5.0 when upstream ships one again.
dnf5 install -y yubikey-manager pcsc-lite pcsc-lite-ccid
APY_VERSION=v0.5.0
APY_SHA256=019b35a13fc81be56d73d0723db0a2082fbd04c936c2c6836381111f7f51b2c3
curl -fsSL "https://github.com/str4d/age-plugin-yubikey/releases/download/${APY_VERSION}/age-plugin-yubikey-${APY_VERSION}-x86_64-linux.tar.gz" -o /tmp/apy.tgz
echo "${APY_SHA256}  /tmp/apy.tgz" | sha256sum -c -
tar -xzf /tmp/apy.tgz -C /tmp age-plugin-yubikey/age-plugin-yubikey
install -m 755 /tmp/age-plugin-yubikey/age-plugin-yubikey /usr/bin/age-plugin-yubikey
rm -rf /tmp/apy.tgz /tmp/age-plugin-yubikey
systemctl enable pcscd.socket

### DMS first-run system check extras: tuned-ppd provides the
### power-profiles D-Bus API (battery/performance switching in the shell),
### cups-pk-helper lets the GUI manage printers (cups is already in the
### base), kf6-kimageformats gives Qt/quickshell extra wallpaper formats.
dnf5 install -y tuned-ppd cups-pk-helper kf6-kimageformats
systemctl enable tuned.service tuned-ppd.service

### Dux Shell (formerly DankMaterialShell): quickshell-based desktop shell
### (bar, launcher, lock, notifications). COPRs enabled for the build only,
### disabled in the image so machines don't track them outside image rebuilds.
#
# Dux Labs took over DMS at 2.0 and moved packaging to the duxlabs/* COPRs at
# 2.1. The avengemedia/* ones ship the same builds under the old names only
# until they are retired. The shell package is still called `dms` (binary
# `dms`, user unit dms.service), and duxlabs/dux-repo carries its deps.
# Enabling it explicitly makes dux-greeter and dux-search resolvable without
# relying on dms declaring it as a dependency repo.
#
# dux-greeter (was dms-greeter; still installs the `dms-greeter` binary)
# replaces tuigreet as the greetd session (see
# system_files/etc/greetd/config.toml). It ships its own sysusers.d and
# tmpfiles.d, so the greeter user and /var/cache/dms-greeter are created at
# boot rather than needing the fixed-GID dance 1Password needed below.
#
# dux-search (was danksearch; binary `dsearch`) is the filesystem index behind
# the launcher's file search, and ships /usr/lib/systemd/user/dsearch.service.
# Fedora's own danksearch is 0.1.2 with no unit; dux-search obsoletes it.
dnf5 -y copr enable duxlabs/dms
dnf5 -y copr enable duxlabs/dux-repo
dnf5 -y copr enable errornointernet/quickshell
dnf5 -y install dms quickshell dux-greeter dux-search
dnf5 -y copr disable duxlabs/dms
dnf5 -y copr disable duxlabs/dux-repo
dnf5 -y copr disable errornointernet/quickshell

### VS Code — Microsoft repo RPM, baked in so devcontainers (podman) and
### terminal tooling run unsandboxed; extensions come from the dotfiles
### Brewfile. Repo disabled in the image: updates ride image rebuilds.
rpm --import https://packages.microsoft.com/keys/microsoft.asc
cat >/etc/yum.repos.d/vscode.repo <<'REPO'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
REPO
dnf5 install -y code
dnf5 config-manager setopt code.enabled=0

### Antigravity CLI (agy) — Google ships no RPM, only a curl|bash installer
### (antigravity.google/cli/install.sh) that drops a self-updating binary in
### ~/.local/bin. Bake it instead, mirroring that installer: read the latest
### linux_amd64 manifest from its release server, verify the payload against
### the manifest's sha512, extract the `antigravity` binary. Self-update
### can't write to read-only /usr, so the wrapper turns it off (documented
### value `true`, antigravity.google/docs/cli/troubleshooting) and updates
### ride image rebuilds (moshi-hook pattern). Skips the installer's
### `agy install` step, which edits shell aliases/PATH per user.
AGY_MANIFEST="$(curl -fsSL https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json)"
AGY_URL="$(jq -er .url <<<"${AGY_MANIFEST}")"
AGY_SHA512="$(jq -er .sha512 <<<"${AGY_MANIFEST}")"
echo "Antigravity CLI $(jq -er .version <<<"${AGY_MANIFEST}")"
curl -fsSL "${AGY_URL}" -o /tmp/agy.tgz
echo "${AGY_SHA512}  /tmp/agy.tgz" | sha512sum -c -
tar -xzf /tmp/agy.tgz -C /tmp antigravity
install -Dm 755 /tmp/antigravity /usr/libexec/antigravity-cli/agy
rm -f /tmp/agy.tgz /tmp/antigravity
cat >/usr/bin/agy <<'EOF'
#!/bin/sh
export AGY_CLI_DISABLE_AUTO_UPDATE="${AGY_CLI_DISABLE_AUTO_UPDATE:-true}"
exec /usr/libexec/antigravity-cli/agy "$@"
EOF
chmod 0755 /usr/bin/agy

### Services
# greetd config in system_files/etc/greetd/config.toml starts dms-greeter on
# vt1 (tuigreet stays installed as the one-line rollback).
chmod 0755 /usr/bin/luks-tpm2-autounlock
systemctl enable greetd.service
systemctl enable podman.socket
# DMS runs as a systemd user service (unit shipped by the dms rpm):
# restart-on-crash + journal logs. niri-session activates
# graphical-session.target, which pulls it in.
systemctl --global enable dms.service
# dsearch indexes for the launcher's file search; udiskie automounts removable
# media. Both are PartOf graphical-session.target, so niri-session pulls them
# in and logout tears them down.
systemctl --global enable dsearch.service
systemctl --global enable udiskie.service
# oo7-daemon is the Secret Service (org.freedesktop.secrets) that 1Password
# keeps its remembered 2FA token in. It used to arrive only as niri's weak dep
# "(oo7-portal or gnome-keyring)", so it is named here explicitly. It ships
# disabled and with no D-Bus activation file, so nothing starts it on demand:
# without the enable, 1Password asks for the YubiKey on every unlock ("unable
# to save your two-factor token").
# pam_oo7 unlocks the login keyring when you log in through the greeter:
# /usr/lib/pam.d/greetd already carries the optional auth and session lines for
# it. The boot-time auto-login enters no password, so it can't help there, and
# neither can the DMS lock screen (PAM auth only, never a session).
dnf5 install -y oo7-daemon pam_oo7
systemctl --global enable oo7-daemon.service
