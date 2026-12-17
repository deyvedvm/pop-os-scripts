# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Bash script that sets up a fresh Pop!_OS 24.04 (COSMIC) development laptop with everything the owner
uses, in one run. It is maintained as a personal tool and run manually on a new install.

`setup.sh` is the only script that matters. `pop-os-script.sh` and `pop-os-downloads.sh` are the old
Pop!_OS 20.04/22.04 notes it replaced; they are kept for reference only.

## `setup.sh`

Sections run in this order (see `bash setup.sh --list`):

| Section    | What it installs |
|------------|------------------|
| `base`     | System upgrade, core CLI tools, ffmpeg, Python pip/venv/pipx |
| `shell`    | zsh + Oh My Zsh (theme `af-magic`), default shell, managed PATH block, git defaults |
| `nvidia`   | NVIDIA driver check (`system76-driver-nvidia`), nvtop, Vulkan tools — GUI |
| `desktop`  | Firefox, Chrome, Thunderbird, LibreOffice, KeePassXC, Bitwarden, Discord, Telegram/draw.io (Flatpak), utilities — GUI |
| `media`    | Codecs, VLC, OBS (PPA), Spotify (official repo), GIMP, Audacity, HandBrake and others — GUI |
| `cloud`    | Dropbox, MEGA, Proton VPN — GUI |
| `java`     | OpenJDK 17/21/25 (default 21, see below) + SDKMAN (Maven, Gradle, Kotlin) |
| `node`     | nvm, Node.js LTS + 22, global npm CLIs |
| `go`       | Latest Go in `/usr/local/go` + gopls |
| `rust`     | rustup + Tauri build dependencies |
| `docker`   | Docker CE + Compose plugin (+ NVIDIA Container Toolkit when an NVIDIA GPU is present) |
| `k8s`      | kubectl, Minikube, kompose |
| `devtools` | Terraform, AWS CLI v2, flyctl, rclone, yt-dlp + Deno, Claude Code |
| `devapps`  | VS Code, Cursor, JetBrains Toolbox, Insomnia, MongoDB Compass, kvm group — GUI |
| `games`    | Steam, Piper/ratbagd |
| `extras`   | Only what `--with` asks for: `java11`, `latex`, `virt`, `brave`, `elixir`, `resolve` |
| `config`   | 24-hour clock (COSMIC or GNOME), SSH key check |

## Running

```bash
bash setup.sh                       # everything (GUI sections are skipped in a VM)
bash setup.sh --list                # sections and extras
bash setup.sh --only docker,node    # re-run some sections
bash setup.sh --skip games          # everything except games
bash setup.sh --with latex,java11   # also install optional extras
bash setup.sh --vm                  # no GUI apps, games or GPU tools
GIT_NAME="..." GIT_EMAIL="..." bash setup.sh   # also set the git identity
```

Run as the normal user (it refuses root and calls `sudo` itself). Output is also logged to
`~/pop-setup-<timestamp>.log`. The script is safe to re-run.

There is no build step or test suite. Before committing, at least run `bash -n setup.sh` and
`bash setup.sh --list`. The helpers can be tested with `source setup.sh`, because `main` only runs when
the file is executed.

## Conventions

- Code, comments and messages in English.
- Each section is a `section_<name>` function, registered in `SECTIONS` and `SECTION_INFO`. GUI-only
  sections also go in `GUI_SECTIONS`. Optional extras are `extra_<name>` functions registered in
  `EXTRAS` and `EXTRA_INFO`.
- Errors never abort the run: helpers call `fail`, which records the problem for the final summary.
  Use `apt_install` (retries one package at a time when a batch fails), `install_deb_url`,
  `fetch_or_fail`, `add_keyring` and `write_sources` (deb822 `.sources` files).
- Download remote installers to `$TMP_DIR` and run them from there; never `curl | sh`.
- Installers that edit shell rc files are run with that turned off (`PROFILE=/dev/null`,
  `rcupdate=false`, `--no-modify-path`). PATH, nvm and SDKMAN are configured only in the managed
  block that `write_rc_block` writes to `~/.bashrc` and `~/.zshrc`.
- For apps whose package writes its own apt source (VS Code, Cursor), write the same file name and
  keyring the package uses, so apt never sees the same repo twice with different keys.
- The default JDK is 21, not the newest LTS (25): Gradle wrappers older than 9.1 cannot run on JDK 25.
  Revisit when the projects move to Gradle 9.1+.
- Spotify's apt signing key is pinned in `section_media` and rotates about once a year (current one
  expires on 2027-02-14).
- Never hardcode personal data (name, e-mail, tokens): the repository is on GitHub.
- Apps that cannot be automated (DaVinci Resolve, IRPF/Receitanet, yEd, Antigravity CLI) are only
  listed in the final summary.
- Commits are named after what changed (e.g. `Install MongoDB Compass`).
