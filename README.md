# setup_home

Dotfiles + new-host bootstrap.

    curl -sSL https://l.home.dr0w.net | bash              # internal, full setup
    curl -sSL https://linux.dr0w.net | bash               # public, full setup
    curl -sSL https://linux.dr0w.net | bash -s -- --dotfiles   # dotfiles only

Each user gets a clone at `~/git/setup_home`; dotfiles are symlinks into it
(`lib/dotlink.sh`). Interactive logins `git pull --ff-only` (throttled to 15 min)
and re-source on change. Edit anywhere, `dotpush "msg"`, every host converges.

Host-local stuff: `~/.bash_local`, `~/.ssh/config.d/*.conf`. Never commit secrets: this repo is public.
