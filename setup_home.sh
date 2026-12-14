#!/usr/bin/env bash
# setup_home.sh -- new-host bootstrap + dotfiles. https://github.com/dr0w88/setup_home
#
#   curl -sSL https://l.home.dr0w.net | bash                     # full host setup
#   curl -sSL https://linux.dr0w.net  | bash -s -- --dotfiles    # dotfiles only
#
# Flags:
#   --dotfiles     clone/update + link dotfiles for you and root; skip host setup
#   --token        offer to install the Claude OAuth token (internal networks only)
#   --no-token     never ask about the token
#   --branch NAME  track a branch other than main
#
# Public-safe: contains no secrets. It does make the sudo group passwordless and
# add my public keys to authorized_keys on whatever box runs it. Your funeral.

# Everything lives in main(), invoked on the LAST line: a truncated `curl | bash`
# defines a half function and executes nothing.

REPO_URL=https://github.com/dr0w88/setup_home.git
PUSH_URL=git@github-personal:dr0w88/setup_home.git
TOKEN_URL=https://linux.home.dr0w.net/private/oauth_token.gpg
PACKAGES=(
    git curl gnupg vim dnsutils
    fortune figlet toilet toilet-fonts
    aptitude plocate iperf iperf3 rdiff-backup btop apt-file
    unattended-upgrades nala bat source-highlight libsource-highlight-common git-delta
    claude-code
)

say()  { printf '\e[1;36m==>\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33mWARN:\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31mFATAL:\e[0m %s\n' "$*" >&2; exit 1; }
has_tty() { [[ -r /dev/tty && -w /dev/tty ]] && : 2>/dev/null </dev/tty; }

# run as root: via sudo unless we already are root
asroot() { if ((EUID == 0)); then "$@"; else sudo "$@"; fi; }

apt_install() {
    asroot env DEBIAN_FRONTEND=noninteractive apt-get -y -q install "$@" >/dev/null && return 0
    warn "bulk install failed; retrying one at a time to find the culprit"
    local p failed=()
    for p in "$@"; do
        asroot env DEBIAN_FRONTEND=noninteractive apt-get -y -q install "$p" >/dev/null 2>&1 || failed+=("$p")
    done
    ((${#failed[@]})) && warn "could not install: ${failed[*]}"
    return 0
}

# clone_or_update <dir> <run-prefix...>   e.g. clone_or_update /root/git/setup_home asroot
clone_or_update() {
    local dir=$1; shift
    local run=("$@")
    if "${run[@]}" test -d "$dir/.git"; then
        say "updating $dir"
        "${run[@]}" git -C "$dir" pull --ff-only -q || warn "$dir: pull failed (local changes? run dotstatus)"
    else
        say "cloning into $dir"
        "${run[@]}" install -d "$(dirname "$dir")"
        "${run[@]}" git clone -q -b "$BRANCH" "$REPO_URL" "$dir"
    fi
    # Boxes holding the personal GitHub key may push; everyone else is read-only over HTTPS.
    local home; home=$(dirname "$(dirname "$dir")")
    if "${run[@]}" test -f "$home/.ssh/id_ed25519_github_personal"; then
        "${run[@]}" git -C "$dir" remote set-url --push origin "$PUSH_URL"
        "${run[@]}" git -C "$dir" config user.name dr0w88
        "${run[@]}" git -C "$dir" config user.email github@dr0w.net
    fi
}

setup_dotfiles() {
    if ((EUID != 0)); then
        clone_or_update "$HOME/git/setup_home"
        "$HOME/git/setup_home/lib/dotlink.sh" "$HOME" "$HOME/git/setup_home"
    fi
    clone_or_update /root/git/setup_home asroot
    asroot /root/git/setup_home/lib/dotlink.sh /root /root/git/setup_home
}

setup_host() {
    say "sudoers: passwordless sudo group (drop-in, visudo-validated)"
    local tmp; tmp=$(mktemp)
    printf '%%sudo\tALL=(ALL:ALL) NOPASSWD: ALL\n' > "$tmp"
    if asroot visudo -cqf "$tmp"; then
        asroot install -m 440 -o root -g root "$tmp" /etc/sudoers.d/90-sudo-nopasswd
    else
        warn "sudoers drop-in failed validation; left alone"
    fi
    rm -f "$tmp"

    say "timezone: America/Chicago"
    asroot timedatectl set-timezone America/Chicago || warn "timedatectl failed (container?)"

    say "apt: Claude Code repo"
    asroot install -d -m 755 /etc/apt/keyrings
    curl -fsSL https://downloads.claude.ai/keys/claude-code.asc | asroot tee /etc/apt/keyrings/claude-code.asc >/dev/null
    echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" \
        | asroot tee /etc/apt/sources.list.d/claude-code.list >/dev/null

    # Answer BEFORE installing, or the prompt/daemon default wins.
    echo 'iperf3 iperf3/start_daemon boolean false' | asroot debconf-set-selections

    say "apt: update + install ${#PACKAGES[@]} packages"
    asroot apt-get -q update >/dev/null || warn "apt-get update had errors"
    apt_install "${PACKAGES[@]}"

    say "unattended-upgrades: -updates + backports PPA origins (drop-in)"
    asroot tee /etc/apt/apt.conf.d/52local-unattended >/dev/null <<'EOF'
// Managed by setup_home.sh -- appended to the stock 50unattended-upgrades lists.
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-updates";
    "LP-PPA-canonical-server-server-backports:${distro_codename}";
};
// Auto-reboot was never actually enabled by the old script. Flip these deliberately if you want it.
// Unattended-Upgrade::Automatic-Reboot "true";
// Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
// Unattended-Upgrade::Automatic-Reboot-Time "05:00";
EOF
    asroot systemctl restart unattended-upgrades.service 2>/dev/null || true

    say "inxi (latest from codeberg)"
    local inxi; inxi=$(mktemp)
    if curl -fsSL https://codeberg.org/smxi/inxi/raw/master/inxi -o "$inxi"; then
        asroot install -m 755 "$inxi" /usr/local/bin/inxi
    else
        warn "inxi download failed"
    fi
    rm -f "$inxi"

    [[ -x /usr/bin/vim.basic ]] && asroot update-alternatives --set editor /usr/bin/vim.basic >/dev/null

    say "disabling lvm2-monitor, multipathd, ModemManager (if present)"
    local u
    for u in lvm2-monitor.service multipathd.service multipathd.socket ModemManager.service; do
        systemctl cat "$u" >/dev/null 2>&1 && asroot systemctl disable --now "$u" >/dev/null 2>&1
    done

    say "updatedb"
    asroot updatedb 2>/dev/null || true
}

install_token() {
    has_tty || { warn "no TTY; skipping token"; return 0; }
    local ans
    read -r -p "Install Claude OAuth token? [y/N] " ans </dev/tty
    [[ $ans == [yY]* ]] || return 0

    local work; work=$(mktemp -d); chmod 700 "$work"
    if ! curl -fsS --max-time 5 "$TOKEN_URL" -o "$work/token.gpg"; then
        warn "token not reachable (only served to internal networks)"; rm -rf "$work"; return 0
    fi
    command -v gpg >/dev/null || apt_install gnupg

    local pass
    for _ in 1 2 3; do
        read -r -s -p "Token passphrase: " pass </dev/tty; echo >/dev/tty
        if GNUPGHOME=$work gpg --batch --quiet --pinentry-mode loopback --passphrase-fd 3 \
                --decrypt -o "$work/token" "$work/token.gpg" 3<<<"$pass" 2>/dev/null; then
            break
        fi
        warn "wrong passphrase"; rm -f "$work/token"
    done
    unset pass
    [[ -s $work/token ]] || { rm -rf "$work"; warn "token not installed"; return 0; }

    local line='[ -r ~/.config/claude/oauth_token ] && export CLAUDE_CODE_OAUTH_TOKEN="$(< ~/.config/claude/oauth_token)"'
    if ((EUID != 0)); then
        install -d -m 700 ~/.config/claude
        install -m 600 "$work/token" ~/.config/claude/oauth_token
        grep -qF CLAUDE_CODE_OAUTH_TOKEN ~/.bash_local 2>/dev/null || echo "$line" >> ~/.bash_local
    fi
    asroot install -d -m 700 /root/.config/claude
    asroot install -m 600 "$work/token" /root/.config/claude/oauth_token
    asroot grep -qF CLAUDE_CODE_OAUTH_TOKEN /root/.bash_local 2>/dev/null \
        || echo "$line" | asroot tee -a /root/.bash_local >/dev/null
    rm -rf "$work"
    say "token installed (~/.config/claude/oauth_token, export in ~/.bash_local)"
}

main() {
    set -Eeuo pipefail
    local mode=full token=ask
    BRANCH=main
    while (($#)); do
        case $1 in
            --dotfiles) mode=dotfiles ;;
            --token)    token=yes ;;
            --no-token) token=no ;;
            --branch)   BRANCH=${2:?--branch needs a name}; shift ;;
            -h|--help)  sed -n '2,15p' "${BASH_SOURCE[0]}" 2>/dev/null || echo "see header of setup_home.sh"; exit 0 ;;
            *) die "unknown flag: $1" ;;
        esac
        shift
    done

    if ((EUID != 0)); then
        command -v sudo >/dev/null || die "need root or sudo"
        sudo -v || die "sudo failed"
    fi

    command -v git >/dev/null || { say "installing git"; asroot apt-get -q update >/dev/null; apt_install git; }

    setup_dotfiles
    [[ $mode == full ]] && setup_host
    # Token: asked for explicitly, or offered during a full setup.
    if [[ $token == yes || ( $token == ask && $mode == full ) ]]; then
        install_token
    fi

    say "done. Run: exec bash -l"
}

main "$@"
