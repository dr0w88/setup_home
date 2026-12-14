#!/usr/bin/env bash
# dotlink.sh <home_dir> <repo_dir>
# Symlink dotfiles from the repo clone into a home dir. Idempotent.
# Run as the user who owns <home_dir> (root does /root against /root/git/setup_home).
set -euo pipefail

HOME_DIR=${1:?usage: dotlink.sh <home_dir> <repo_dir>}
REPO=${2:?usage: dotlink.sh <home_dir> <repo_dir>}
F=$REPO/files

# target (relative to home)      source (relative to files/)
LINKS=(
    .bash_profile                 bash_profile
    .bashrc                       bashrc
    .bash_aliases                 bash_aliases
    .bash_functions               bash_functions
    .bash_colors                  bash_colors
    .complete_alias               complete_alias
    .vimrc                        vimrc
    .screenrc                     screenrc
    .ssh/config                   ssh_config
    .config/procps/toprc          toprc
    .preempt_bin/apt              preempt_apt
)

install -d -m 700 "$HOME_DIR/.ssh" "$HOME_DIR/.ssh/config.d"
install -d "$HOME_DIR/bin" "$HOME_DIR/.preempt_bin" "$HOME_DIR/.config/procps"

link() {
    local dst=$HOME_DIR/$1 src=$F/$2
    [[ -e $src ]] || { echo "skip: missing $src" >&2; return; }
    if [[ -L $dst && $(readlink "$dst") == "$src" ]]; then
        return                                           # already correct
    fi
    if [[ -e $dst && ! -L $dst ]] && ! cmp -s "$dst" "$src"; then
        local bak=$dst.pre-dotlink
        [[ -e $bak ]] && bak=$dst.pre-dotlink.$(date +%Y%m%d%H%M%S)
        mv "$dst" "$bak"
        echo "backed up $dst -> $bak"
    fi
    ln -sfn "$src" "$dst"
    echo "linked $dst -> $src"
}

for ((i = 0; i < ${#LINKS[@]}; i += 2)); do
    link "${LINKS[i]}" "${LINKS[i+1]}"
done

# authorized_keys: MERGE, never symlink. Host-specific keys survive; sshd StrictModes stays happy.
keys=$F/authorized_keys
[[ $HOME_DIR == /root ]] && keys=$F/authorized_keys.root
ak=$HOME_DIR/.ssh/authorized_keys
touch "$ak"; chmod 600 "$ak"
added=0
while IFS= read -r line; do
    [[ -z $line || $line == \#* ]] && continue
    blob=$(grep -oE 'AAAA[A-Za-z0-9+/=]+' <<<"$line" | head -1) || continue   # base64 key body; survives option prefixes
    grep -qF -- "$blob" "$ak" || { echo "$line" >> "$ak"; added=$((added + 1)); }
done < "$keys"
(( added )) && echo "authorized_keys: added $added key(s)"
exit 0
