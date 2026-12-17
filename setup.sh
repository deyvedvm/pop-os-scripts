#!/usr/bin/env bash
# =============================================================================
# Pop!_OS 24.04 setup script
# =============================================================================
# Installs everything I use on a fresh Pop!_OS 24.04 (COSMIC) install, in one
# run. Replaces pop-os-script.sh and pop-os-downloads.sh.
#
# Usage:
#   bash setup.sh [options]
#
# Options:
#   --list              List the sections and optional extras, then exit
#   --only a,b          Run only these sections (e.g. --only docker,node)
#   --skip a,b          Skip these sections
#   --with a,b          Also install these optional extras (e.g. --with latex,java11);
#                       works together with --only
#   --vm, --headless    Skip GUI apps, games and GPU tools (auto-detected in VMs)
#   --skip-gui          Skip GUI/desktop apps
#   --skip-games        Skip games
#   --all               Ignore VM auto-detection and install everything
#   -h, --help          Show this help
#
# Git identity (optional; left untouched when not given):
#   GIT_NAME="Your Name" GIT_EMAIL="you@example.com" bash setup.sh
#
# Run it as your normal user (not root); it calls sudo when needed. It is safe
# to re-run: installed tools are skipped or updated. A log is saved in ~/.
# =============================================================================

set -uo pipefail

# ── Logging ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
BOLD='\033[1m'; NC='\033[0m'
log()      { echo -e "${GREEN}[+]${NC} $*"; }
log_info() { echo -e "${BLUE}[i]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[!]${NC} $*"; }
log_err()  { echo -e "${RED}[x]${NC} $*" >&2; }
die()      { log_err "$*"; exit 1; }

FAILURES=()
NEEDS_RELOGIN=false
NEEDS_REBOOT=false

# Records a failure and keeps going; the summary lists every failure at the end.
fail() { log_err "$*"; FAILURES+=("$*"); return 1; }

# ── Sections and extras ───────────────────────────────────────────────────────
SECTIONS=(base shell nvidia desktop media cloud java node go rust docker k8s devtools devapps games extras config)
declare -A SECTION_INFO=(
    [base]="System upgrade and core CLI tools"
    [shell]="Zsh + Oh My Zsh, PATH setup, git defaults"
    [nvidia]="NVIDIA driver check, nvtop, Vulkan tools (GUI)"
    [desktop]="Browsers, mail, office, passwords, chat, system utilities (GUI)"
    [media]="Codecs, VLC, OBS, Spotify, GIMP, Audacity, HandBrake and friends (GUI)"
    [cloud]="Dropbox, MEGA, Proton VPN (GUI)"
    [java]="OpenJDK 17/21/25 (default 21) + SDKMAN (Maven, Gradle, Kotlin)"
    [node]="nvm, Node.js LTS + 22, global npm CLIs (Codex, Gemini, Grok, Railway)"
    [go]="Go (latest) + gopls"
    [rust]="rustup + Tauri build dependencies"
    [docker]="Docker CE + Compose (+ NVIDIA Container Toolkit on NVIDIA machines)"
    [k8s]="kubectl, Minikube, kompose"
    [devtools]="Terraform, AWS CLI, flyctl, rclone, yt-dlp + Deno, Claude Code"
    [devapps]="VS Code, Cursor, JetBrains Toolbox, Insomnia, MongoDB Compass (GUI)"
    [games]="Steam, Piper/ratbagd (gaming mouse)"
    [extras]="Optional extras chosen with --with"
    [config]="24-hour clock, SSH key check"
)
GUI_SECTIONS=(nvidia desktop media cloud devapps)

EXTRAS=(java11 latex virt brave elixir resolve)
declare -A EXTRA_INFO=(
    [java11]="OpenJDK 11, for old projects that do not build on JDK 17+"
    [latex]="TeX Live + TeXstudio + Texmaker (~1 GB)"
    [virt]="KVM/QEMU + virt-manager"
    [brave]="Brave browser"
    [elixir]="Elixir (+ Erlang)"
    [resolve]="Libraries DaVinci Resolve needs (Resolve itself is a manual download)"
)

ONLY=(); SKIP=(); WITH=()
SKIP_GUI=false; SKIP_GAMES=false; FORCE_ALL=false
CODENAME=""; OS_VERSION=""; LOG_FILE=""; TMP_DIR=""

# Tools installed under $HOME must be visible to the later sections of this run.
export PATH="$HOME/.local/bin:$HOME/.deno/bin:$HOME/.fly/bin:$HOME/.cargo/bin:/usr/local/go/bin:$HOME/go/bin:$PATH"

# ── Helpers ───────────────────────────────────────────────────────────────────
have() { command -v "$1" &>/dev/null; }

contains() {
    local needle=$1 x; shift
    for x in "$@"; do [[ $x == "$needle" ]] && return 0; done
    return 1
}

apt_get()    { sudo env DEBIAN_FRONTEND=noninteractive apt-get -q "$@"; }
apt_update() { apt_get update || fail "apt-get update"; }

# Installs apt packages (names or .deb paths). If the batch fails, retries one
# by one so a single bad package does not block the rest.
apt_install() {
    apt_get install -y "$@" && return 0
    log_warn "Batch install failed — retrying one package at a time..."
    local p rc=0
    for p in "$@"; do
        apt_get install -y "$p" || { fail "apt install: $p"; rc=1; }
    done
    return "$rc"
}

fetch()         { curl -fsSL --retry 3 --connect-timeout 20 -o "$2" "$1"; }
fetch_or_fail() { fetch "$1" "$2" || fail "Download failed: $3 ($1)"; }

# Downloads a .deb and installs it with apt (which resolves its dependencies).
install_deb_url() {   # name url
    local deb="$TMP_DIR/$1.deb"
    fetch_or_fail "$2" "$deb" "$1" && apt_install "$deb"
}

# Prints the download URL of the newest non-prerelease asset matching a regex.
github_latest_asset() {   # owner/repo regex
    curl -fsSL "https://api.github.com/repos/$1/releases?per_page=15" \
        | jq -r --arg re "$2" \
            '[.[] | select(.prerelease | not) | .assets[] | select(.name | test($re))][0].browser_download_url // empty'
}

# Saves a signing key (ASCII-armored or binary) as a binary keyring file.
add_keyring() {   # url dest
    local tmp="$TMP_DIR/key-$RANDOM"
    fetch_or_fail "$1" "$tmp" "signing key" || return 1
    sudo install -m 0755 -d "$(dirname "$2")"
    if grep -q 'BEGIN PGP' "$tmp"; then
        gpg --dearmor < "$tmp" | sudo tee "$2" >/dev/null
    else
        sudo install -m 0644 "$tmp" "$2"
    fi || fail "Could not write keyring $2"
}

# Writes an apt source in the deb822 format used by Ubuntu 24.04.
write_sources() {   # file uri suite component arch keyring
    sudo tee "/etc/apt/sources.list.d/$1" >/dev/null <<EOF
Types: deb
URIs: $2
Suites: $3
Components: $4
Architectures: $5
Signed-By: $6
EOF
}

flatpak_install() {   # app-id...
    have flatpak || apt_install flatpak
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo \
        && flatpak install --user -y --noninteractive flathub "$@" \
        || fail "Flatpak: $*"
}

has_nvidia() { lspci 2>/dev/null | grep -qi nvidia; }

# Appends one managed block (PATH, nvm, SDKMAN...) to ~/.bashrc and ~/.zshrc.
# Installers run with their own rc editing turned off, so this is the only place.
write_rc_block() {
    local rc
    for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
        [[ -f $rc ]] || continue
        grep -qF '# >>> pop-os-scripts >>>' "$rc" && continue
        cat >> "$rc" <<'EOF'

# >>> pop-os-scripts >>>
# Added by pop-os-scripts/setup.sh. SDKMAN must stay at the end of the file.
export PATH="$HOME/.local/bin:$HOME/.deno/bin:$HOME/.fly/bin:$PATH"
export PATH="$PATH:/usr/local/go/bin:$HOME/go/bin"
export ANDROID_HOME="$HOME/Android/Sdk"
export PATH="$PATH:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin"
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"
export SDKMAN_DIR="$HOME/.sdkman"
[ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ] && . "$SDKMAN_DIR/bin/sdkman-init.sh"
# <<< pop-os-scripts <<<
EOF
        log_info "Added the PATH block to $rc"
    done
}

# ── Sections ──────────────────────────────────────────────────────────────────
section_base() {
    log "Upgrading the system..."
    apt_get full-upgrade -y || fail "apt-get full-upgrade"

    log "Installing core CLI tools..."
    apt_install \
        git curl wget ca-certificates gnupg jq vim tree htop tmux \
        zip unzip unrar p7zip-full p7zip-rar rar \
        build-essential software-properties-common file socat fd-find \
        xclip wl-clipboard ffmpeg \
        python3-pip python3-venv pipx \
        speedtest-cli neofetch screenfetch cmatrix figlet cowsay aview imagemagick \
        img2pdf tesseract-ocr tesseract-ocr-por \
        smartmontools exfatprogs testdisk
}

section_shell() {
    apt_install zsh

    if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
        log "Installing Oh My Zsh..."
        fetch_or_fail https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh \
                "$TMP_DIR/ohmyzsh.sh" "Oh My Zsh" \
            && { RUNZSH=no CHSH=no sh "$TMP_DIR/ohmyzsh.sh" --unattended || fail "Oh My Zsh installer"; }
    fi
    [[ -f "$HOME/.zshrc" ]] && sed -i 's/^ZSH_THEME=.*/ZSH_THEME="af-magic"/' "$HOME/.zshrc"

    local zsh_path; zsh_path=$(command -v zsh)
    if [[ -n $zsh_path && "$(getent passwd "$USER" | cut -d: -f7)" != "$zsh_path" ]]; then
        log "Setting zsh as the default shell..."
        sudo chsh -s "$zsh_path" "$USER" && NEEDS_RELOGIN=true || fail "chsh to zsh"
    fi

    write_rc_block

    git config --global init.defaultBranch master
    git config --global core.autocrlf input
    [[ -n "${GIT_NAME:-}" ]]  && git config --global user.name "$GIT_NAME"
    [[ -n "${GIT_EMAIL:-}" ]] && git config --global user.email "$GIT_EMAIL"
    git config --global user.email &>/dev/null \
        || log_warn "git user.name/user.email not set (pass GIT_NAME and GIT_EMAIL, or restore ~/.gitconfig)."
}

section_nvidia() {
    if ! has_nvidia; then
        log_info "No NVIDIA GPU found — skipping."
        return
    fi
    if ! have nvidia-smi; then
        log "Installing the NVIDIA driver (system76-driver-nvidia)..."
        apt_install system76-driver-nvidia && NEEDS_REBOOT=true
    else
        log_info "NVIDIA driver: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null)"
    fi
    apt_install nvtop vulkan-tools
    if have system76-power; then
        log_info "Graphics mode: $(system76-power graphics 2>/dev/null)" \
            "(switch with: system76-power graphics hybrid|nvidia|integrated)"
    fi
}

section_desktop() {
    log "Installing desktop apps..."
    apt_install \
        firefox thunderbird libreoffice libreoffice-l10n-pt-br keepassxc \
        transmission-gtk discord calibre rpi-imager \
        terminator tilix pavucontrol timeshift deja-dup stacer wireguard-tools

    if ! have google-chrome-stable; then
        log "Installing Google Chrome..."   # the package adds its own apt repo for updates
        install_deb_url google-chrome https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
    fi

    # Bitwarden: official .deb (keeps the SSH agent integration). There is no apt
    # repo, so updates are manual.
    if ! dpkg -s bitwarden &>/dev/null; then
        log "Installing Bitwarden..."
        install_deb_url bitwarden "https://vault.bitwarden.com/download/?app=desktop&platform=linux&variant=deb"
    fi

    log "Installing Flatpak apps (Telegram, draw.io)..."
    flatpak_install org.telegram.desktop com.jgraph.drawio.desktop
}

section_media() {
    # Accept the Microsoft core fonts EULA up front (pulled in by ubuntu-restricted-extras)
    echo "ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true" \
        | sudo debconf-set-selections
    log "Installing codecs and media apps..."
    apt_install ubuntu-restricted-extras ffmpegthumbnailer
    apt_install vlc audacity handbrake gimp shotwell rawtherapee guvcview cheese simplescreenrecorder

    log "Installing OBS Studio (official PPA)..."
    sudo add-apt-repository -y ppa:obsproject/obs-studio && apt_update
    apt_install obs-studio

    # Spotify's own apt repo is newer than the Flatpak. Setup follows Spotify's
    # instructions (key in trusted.gpg.d, plain spotify.list). Spotify rotates the
    # key about once a year (this one expires on 2027-02-14): when 'apt update'
    # complains, take the new key id from https://www.spotify.com/download/linux/
    log "Installing Spotify (official apt repo)..."
    local spotify_key=5384CE82BA52C83A
    add_keyring "https://download.spotify.com/debian/pubkey_${spotify_key}.asc" /etc/apt/trusted.gpg.d/spotify.gpg \
        && echo "deb https://repository.spotify.com stable non-free" \
            | sudo tee /etc/apt/sources.list.d/spotify.list >/dev/null \
        && apt_update && apt_install spotify-client
}

section_cloud() {
    if ! dpkg -s dropbox &>/dev/null; then
        log "Installing Dropbox..."   # the .deb adds Dropbox's apt repo
        local dbx_base=https://linux.dropbox.com/packages/ubuntu dbx_deb
        dbx_deb=$(curl -fsSL "$dbx_base/" | grep -oE 'dropbox_[0-9.]+_amd64\.deb' | sort -uV | tail -1)
        if [[ -n $dbx_deb ]]; then
            install_deb_url dropbox "$dbx_base/$dbx_deb"
        else
            fail "Dropbox: latest .deb not found at $dbx_base"
        fi
    fi

    if ! dpkg -s megasync &>/dev/null; then
        log "Installing MEGA (MEGAsync)..."   # the .deb adds MEGA's apt repo
        install_deb_url megasync \
            "https://mega.nz/linux/repo/xUbuntu_${OS_VERSION}/amd64/megasync-xUbuntu_${OS_VERSION}_amd64.deb"
    fi

    if ! dpkg -s proton-vpn-gnome-desktop &>/dev/null; then
        log "Installing Proton VPN..."
        local pv_repo=https://repo.protonvpn.com/debian/dists/stable/main/binary-all pv_deb
        pv_deb=$(curl -fsSL "$pv_repo/" | grep -oE 'protonvpn-stable-release_[0-9.]+_all\.deb' | sort -uV | tail -1)
        if [[ -n $pv_deb ]]; then
            install_deb_url protonvpn-release "$pv_repo/$pv_deb" \
                && apt_update && apt_install proton-vpn-gnome-desktop proton-vpn-cli
        else
            fail "Proton VPN: release package not found at $pv_repo"
        fi
    fi
}

section_java() {
    log "Installing OpenJDK 17, 21 and 25..."
    apt_install openjdk-17-jdk openjdk-21-jdk openjdk-25-jdk

    # Default stays on 21: Gradle wrappers older than 9.1 cannot run on JDK 25,
    # and JDK 21 still builds code targeting Java 8/11 (--release).
    local jdk21
    jdk21=$(update-java-alternatives --list 2>/dev/null | awk '$1 ~ /java-1\.21/ {print $1; exit}')
    if [[ -n $jdk21 ]]; then
        # It may complain about optional entries even when java/javac were switched
        sudo update-java-alternatives --set "$jdk21" 2>/dev/null || true
        log_info "Default Java: 21 (list: update-java-alternatives --list; change: sudo update-java-alternatives --set <name>)"
    fi

    if [[ ! -s "$HOME/.sdkman/bin/sdkman-init.sh" ]]; then
        log "Installing SDKMAN!..."
        fetch_or_fail "https://get.sdkman.io?rcupdate=false" "$TMP_DIR/sdkman.sh" SDKMAN \
            && { bash "$TMP_DIR/sdkman.sh" || fail "SDKMAN installer"; }
    fi
    [[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ]] || return

    set +u   # SDKMAN's scripts are not 'set -u' safe
    # shellcheck source=/dev/null
    source "$HOME/.sdkman/bin/sdkman-init.sh"
    sdkman_auto_answer=true
    local c
    for c in maven gradle kotlin; do
        if [[ -d "$SDKMAN_DIR/candidates/$c/current" ]]; then
            log_info "$c already installed (SDKMAN)."
        else
            log "sdk install $c"
            sdk install "$c" </dev/null || fail "sdk install $c"
        fi
    done
    set -u
}

section_node() {
    export NVM_DIR="$HOME/.nvm"
    if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
        log "Installing nvm..."
        local nvm_tag
        nvm_tag=$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest | jq -r '.tag_name // empty')
        fetch_or_fail "https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_tag:-master}/install.sh" "$TMP_DIR/nvm.sh" nvm \
            && { PROFILE=/dev/null bash "$TMP_DIR/nvm.sh" || fail "nvm installer"; }
    fi
    [[ -s "$NVM_DIR/nvm.sh" ]] || return

    set +u   # nvm is not 'set -u' safe
    # shellcheck source=/dev/null
    source "$NVM_DIR/nvm.sh"
    log "Installing Node.js LTS and 22..."
    nvm install --lts || fail "nvm install --lts"
    nvm install 22    || fail "nvm install 22"
    nvm alias default 'lts/*' >/dev/null
    nvm use default >/dev/null

    log "Installing global npm packages..."
    npm install -g @openai/codex @google/gemini-cli @xai-official/grok @railway/cli corepack \
        || fail "npm global packages"
    corepack enable pnpm 2>/dev/null || log_warn "corepack enable pnpm failed (pnpm not enabled)."
    set -u
}

section_go() {
    local latest current
    latest=$(curl -fsSL "https://go.dev/VERSION?m=text" | head -1)
    [[ $latest == go* ]] || { fail "Go: could not read the latest version"; return; }
    current=$(/usr/local/go/bin/go version 2>/dev/null | awk '{print $3}')

    if [[ $current == "$latest" ]]; then
        log_info "Go $latest already installed."
    else
        log "Installing $latest..."
        if fetch_or_fail "https://go.dev/dl/$latest.linux-amd64.tar.gz" "$TMP_DIR/go.tar.gz" Go; then
            # Official method: replace /usr/local/go entirely (mixing versions breaks the toolchain)
            { sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf "$TMP_DIR/go.tar.gz"; } || fail "Go: extract"
        fi
    fi
    if have go; then
        go install golang.org/x/tools/gopls@latest || fail "gopls"
    fi
}

section_rust() {
    if ! have rustup; then
        log "Installing Rust (rustup)..."
        fetch_or_fail https://sh.rustup.rs "$TMP_DIR/rustup.sh" rustup \
            && { sh "$TMP_DIR/rustup.sh" -y --no-modify-path || fail "rustup installer"; }
    else
        rustup update stable || fail "rustup update"
    fi
    log "Installing Tauri build dependencies..."
    apt_install libwebkit2gtk-4.1-dev libxdo-dev libssl-dev libayatana-appindicator3-dev librsvg2-dev
}

section_docker() {
    local p
    for p in docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc; do
        if dpkg -s "$p" &>/dev/null; then
            log_warn "Removing $p (conflicts with Docker CE)..."
            apt_get remove -y "$p" || fail "remove $p"
        fi
    done

    log "Adding the Docker CE repo..."
    sudo install -m 0755 -d /etc/apt/keyrings
    { sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
        && sudo chmod a+r /etc/apt/keyrings/docker.asc; } || fail "Docker signing key"
    write_sources docker.sources https://download.docker.com/linux/ubuntu "$CODENAME" stable \
        "$(dpkg --print-architecture)" /etc/apt/keyrings/docker.asc
    apt_update
    apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    sudo usermod -aG docker "$USER" && NEEDS_RELOGIN=true

    if has_nvidia; then
        log "Installing the NVIDIA Container Toolkit (GPU inside containers)..."
        local key=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
        add_keyring https://nvidia.github.io/libnvidia-container/gpgkey "$key" \
            && curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
                | sed "s#deb https://#deb [signed-by=$key] https://#g" \
                | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null \
            && apt_update \
            && apt_install nvidia-container-toolkit \
            && { sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker; } \
            || fail "NVIDIA Container Toolkit"
    fi
}

section_devtools() {
    log "Installing Terraform (HashiCorp repo)..."
    local hc_key=/usr/share/keyrings/hashicorp-archive-keyring.gpg
    add_keyring https://apt.releases.hashicorp.com/gpg "$hc_key" \
        && write_sources hashicorp.sources https://apt.releases.hashicorp.com "$CODENAME" main \
            "$(dpkg --print-architecture)" "$hc_key" \
        && apt_update && apt_install terraform

    log "Installing/updating AWS CLI v2..."
    if fetch_or_fail https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip "$TMP_DIR/awscli.zip" "AWS CLI"; then
        { unzip -qo "$TMP_DIR/awscli.zip" -d "$TMP_DIR" && sudo "$TMP_DIR/aws/install" --update; } \
            || fail "AWS CLI install"
    fi

    if ! have flyctl; then
        log "Installing flyctl (Fly.io)..."
        fetch_or_fail https://fly.io/install.sh "$TMP_DIR/fly.sh" flyctl \
            && { sh "$TMP_DIR/fly.sh" || fail "flyctl installer"; }
    fi

    mkdir -p "$HOME/.local/bin"
    log "Installing/updating rclone (~/.local/bin)..."
    if fetch_or_fail https://downloads.rclone.org/rclone-current-linux-amd64.zip "$TMP_DIR/rclone.zip" rclone; then
        { unzip -qjo "$TMP_DIR/rclone.zip" '*/rclone' -d "$TMP_DIR/rclone" \
            && install -m 0755 "$TMP_DIR/rclone/rclone" "$HOME/.local/bin/rclone"; } || fail "rclone install"
    fi

    # yt-dlp needs a JavaScript runtime (Deno) for YouTube downloads
    log "Installing/updating yt-dlp (~/.local/bin) and Deno..."
    fetch_or_fail https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp "$TMP_DIR/yt-dlp" yt-dlp \
        && install -m 0755 "$TMP_DIR/yt-dlp" "$HOME/.local/bin/yt-dlp"
    if ! have deno; then
        fetch_or_fail https://deno.land/install.sh "$TMP_DIR/deno.sh" Deno \
            && { sh "$TMP_DIR/deno.sh" -y --no-modify-path || fail "Deno installer"; }
    fi

    if ! have claude; then
        log "Installing Claude Code..."
        fetch_or_fail https://claude.ai/install.sh "$TMP_DIR/claude.sh" "Claude Code" \
            && { bash "$TMP_DIR/claude.sh" || fail "Claude Code installer"; }
    fi
}

section_devapps() {
    log "Installing VS Code and Cursor..."
    # Same file names and keyrings the packages write themselves, so apt never
    # sees the same repo twice with different keys.
    add_keyring https://packages.microsoft.com/keys/microsoft.asc /usr/share/keyrings/microsoft.gpg \
        && write_sources vscode.sources https://packages.microsoft.com/repos/code stable main amd64 \
            /usr/share/keyrings/microsoft.gpg
    echo "code code/add-microsoft-repo boolean true" | sudo debconf-set-selections
    add_keyring https://downloads.cursor.com/keys/anysphere.asc /usr/share/keyrings/anysphere.gpg \
        && write_sources cursor.sources https://downloads.cursor.com/aptrepo stable main amd64 \
            /usr/share/keyrings/anysphere.gpg
    apt_update
    apt_install code cursor

    log "Installing JetBrains Toolbox..."
    if have jetbrains-toolbox || [[ -x "$HOME/.local/share/JetBrains/Toolbox/bin/jetbrains-toolbox" ]]; then
        log_info "JetBrains Toolbox already installed."
    else
        local tb_url tb_setup="$HOME/.local/share/JetBrains/toolbox-setup"
        tb_url=$(curl -fsSL 'https://data.services.jetbrains.com/products/releases?code=TBA&latest=true&type=release' \
            | jq -r '.TBA[0].downloads.linux.link // empty')
        if [[ -z $tb_url ]]; then
            fail "JetBrains Toolbox: could not get the download link"
        elif fetch_or_fail "$tb_url" "$TMP_DIR/toolbox.tar.gz" "JetBrains Toolbox"; then
            # The tarball holds a folder with bin/jetbrains-toolbox and its libraries
            mkdir -p "$tb_setup" && tar -xzf "$TMP_DIR/toolbox.tar.gz" -C "$tb_setup" --strip-components=1 \
                || fail "JetBrains Toolbox: extract"
            if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
                # The first launch installs Toolbox into ~/.local/share/JetBrains/Toolbox
                nohup "$tb_setup/bin/jetbrains-toolbox" >/dev/null 2>&1 &
                log_info "JetBrains Toolbox opened: sign in and install the IDEs."
            else
                log_info "Run $tb_setup/bin/jetbrains-toolbox once to finish installing Toolbox."
            fi
        fi
    fi

    if ! dpkg -s insomnia &>/dev/null; then
        log "Installing Insomnia..."
        local ins_url; ins_url=$(github_latest_asset Kong/insomnia '^Insomnia\.Core-.*\.deb$')
        if [[ -n $ins_url ]]; then install_deb_url insomnia "$ins_url"
        else fail "Insomnia: .deb not found in the latest releases"; fi
    fi

    if ! dpkg -s mongodb-compass &>/dev/null; then
        log "Installing MongoDB Compass..."
        local cmp_url; cmp_url=$(github_latest_asset mongodb-js/compass '^mongodb-compass_[0-9.]+_amd64\.deb$')
        if [[ -n $cmp_url ]]; then install_deb_url mongodb-compass "$cmp_url"
        else fail "MongoDB Compass: .deb not found in the latest releases"; fi
    fi

    # The Android emulator needs /dev/kvm (Android Studio itself comes from Toolbox)
    apt_install cpu-checker
    if [[ -e /dev/kvm ]]; then
        sudo usermod -aG kvm "$USER" && NEEDS_RELOGIN=true
    fi
}

section_games() {
    log "Installing Steam and Piper (gaming mouse setup)..."
    sudo dpkg --add-architecture i386 && apt_update
    echo "steam steam/question select I AGREE" | sudo debconf-set-selections
    echo "steam steam/license note ''" | sudo debconf-set-selections
    apt_install steam-installer piper ratbagd
}

section_extras() {
    local e
    for e in "${WITH[@]}"; do
        log "Extra: $e — ${EXTRA_INFO[$e]}"
        "extra_$e"
    done
}

section_k8s() {
    log "Installing/updating kubectl, Minikube and kompose..."
    local v; v=$(curl -fsSL https://dl.k8s.io/release/stable.txt)
    if [[ -n $v ]] && fetch_or_fail "https://dl.k8s.io/release/$v/bin/linux/amd64/kubectl" "$TMP_DIR/kubectl" kubectl; then
        sudo install -m 0755 "$TMP_DIR/kubectl" /usr/local/bin/kubectl
    fi
    install_deb_url minikube https://storage.googleapis.com/minikube/releases/latest/minikube_latest_amd64.deb
    local k; k=$(github_latest_asset kubernetes/kompose '^kompose-linux-amd64$')
    if [[ -n $k ]] && fetch_or_fail "$k" "$TMP_DIR/kompose" kompose; then
        sudo install -m 0755 "$TMP_DIR/kompose" /usr/local/bin/kompose
    fi
    log_info "Start a cluster with: minikube start --driver=docker"
}

extra_latex() {
    apt_install texlive-base texlive-latex-extra texlive-lang-portuguese texstudio texmaker
}

extra_virt() {
    apt_install qemu-system-x86 libvirt-daemon-system libvirt-clients bridge-utils virt-manager \
        && sudo usermod -aG libvirt,kvm "$USER" && NEEDS_RELOGIN=true
}

extra_brave() {
    local base=https://brave-browser-apt-release.s3.brave.com
    add_keyring "$base/brave-browser-archive-keyring.gpg" /usr/share/keyrings/brave-browser-archive-keyring.gpg \
        && fetch_or_fail "$base/brave-browser.sources" "$TMP_DIR/brave.sources" "Brave sources" \
        && sudo install -m 0644 "$TMP_DIR/brave.sources" /etc/apt/sources.list.d/brave-browser-release.sources \
        && apt_update && apt_install brave-browser
}

extra_java11() { apt_install openjdk-11-jdk; }

extra_elixir() { apt_install elixir; }

extra_resolve() {
    apt_install libapr1t64 libaprutil1t64 libasound2t64 libglib2.0-0t64 libfuse2t64 ocl-icd-libopencl1 \
        libxcb-composite0 libxcb-cursor0 libxcb-damage0 libxcb-xfixes0 libxcb-xinerama0 libxcb-xinput0
    log_info "Download DaVinci Resolve from https://www.blackmagicdesign.com/products/davinciresolve and run its .run installer."
}

section_config() {
    log "Setting the 24-hour clock..."
    if [[ "${XDG_CURRENT_DESKTOP:-}" == *COSMIC* || -d "$HOME/.config/cosmic" ]]; then
        local d="$HOME/.config/cosmic/com.system76.CosmicAppletTime/v1"
        mkdir -p "$d" && echo true > "$d/military_time"
    elif have gsettings; then
        gsettings set org.gnome.desktop.interface clock-format 24h 2>/dev/null || true
    fi

    if [[ ! -f "$HOME/.ssh/id_ed25519" ]]; then
        log_warn "No SSH key at ~/.ssh/id_ed25519. Restore ~/.ssh from the backup, or create new keys:"
        echo '    ssh-keygen -t ed25519 -C "you@example.com"                      # GitHub'
        echo '    ssh-keygen -t ed25519 -f ~/.ssh/bitbucket -C "you@example.com"  # Bitbucket'
        echo '    wl-copy < ~/.ssh/id_ed25519.pub   # copy the public key, then add it on:'
        echo '      GitHub:    https://github.com/settings/keys'
        echo '      Bitbucket: Personal settings > SSH keys'
    fi
}

# ── Verification and summary ──────────────────────────────────────────────────
check_tool() {   # section label command...
    local section=$1 label=$2; shift 2
    should_run "$section" || return 0
    if "$@" &>/dev/null; then
        echo -e "  ${GREEN}✓${NC} $label"
    else
        echo -e "  ${RED}✗${NC} $label"
    fi
}

verify() {
    echo
    log "Checking installed tools..."
    set +u   # load nvm and SDKMAN so their tools are on PATH here
    # shellcheck source=/dev/null
    [[ -s "$HOME/.nvm/nvm.sh" ]] && source "$HOME/.nvm/nvm.sh"
    # shellcheck source=/dev/null
    [[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ]] && source "$HOME/.sdkman/bin/sdkman-init.sh"
    set -u

    check_tool base     "git"                 git --version
    check_tool shell    "zsh + Oh My Zsh"     test -d "$HOME/.oh-my-zsh"
    has_nvidia && check_tool nvidia "NVIDIA driver" nvidia-smi
    check_tool desktop  "Google Chrome"       google-chrome-stable --version
    check_tool desktop  "Bitwarden"           dpkg -s bitwarden
    check_tool desktop  "Telegram (Flatpak)"  flatpak info --user org.telegram.desktop
    check_tool media    "OBS Studio"          dpkg -s obs-studio
    check_tool media    "Spotify"             dpkg -s spotify-client
    check_tool cloud    "Dropbox"             dpkg -s dropbox
    check_tool cloud    "MEGA"                dpkg -s megasync
    check_tool cloud    "Proton VPN"          dpkg -s proton-vpn-gnome-desktop
    check_tool java     "Java"                java -version
    check_tool java     "Maven"               mvn -v
    check_tool java     "Gradle"              gradle -v
    check_tool java     "Kotlin"              kotlinc -version
    check_tool node     "Node.js"             node --version
    check_tool node     "Codex CLI"           codex --version
    check_tool node     "Gemini CLI"          gemini --version
    check_tool go       "Go"                  go version
    check_tool rust     "Rust"                cargo --version
    check_tool docker   "Docker"              docker --version
    check_tool docker   "Docker Compose"      docker compose version
    check_tool k8s      "kubectl"             kubectl version --client
    check_tool k8s      "Minikube"            minikube version
    check_tool k8s      "kompose"             kompose version
    check_tool devtools "Terraform"           terraform version
    check_tool devtools "AWS CLI"             aws --version
    check_tool devtools "flyctl"              flyctl version
    check_tool devtools "rclone"              rclone version
    check_tool devtools "yt-dlp"              yt-dlp --version
    check_tool devtools "Deno"                deno --version
    check_tool devtools "Claude Code"         claude --version
    check_tool devapps  "VS Code"             code --version
    check_tool devapps  "Cursor"              dpkg -s cursor
    check_tool devapps  "Insomnia"            dpkg -s insomnia
    check_tool devapps  "MongoDB Compass"     dpkg -s mongodb-compass
    check_tool games    "Steam"               dpkg -s steam-installer
}

summary() {
    echo
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    if ((${#FAILURES[@]})); then
        log_warn "Finished with ${#FAILURES[@]} problem(s):"
        printf '    - %s\n' "${FAILURES[@]}"
        echo "    Fix them and re-run only the affected sections with --only <section>."
    else
        log "Setup finished without errors."
    fi
    echo
    log_info "Next steps:"
    [[ $NEEDS_REBOOT == true ]]  && echo "  - Reboot (the NVIDIA driver was installed)."
    [[ $NEEDS_RELOGIN == true ]] && echo "  - Log out and back in (docker/kvm groups and zsh as the default shell)."
    echo "  - JetBrains Toolbox: install IntelliJ IDEA, WebStorm, PyCharm, GoLand, DataGrip and Android Studio."
    echo "  - Sign in: Dropbox, MEGA, Proton VPN, Bitwarden, Telegram, Discord, Thunderbird, Chrome."
    echo "  - Restore from the old machine: ~/.ssh, ~/.gitconfig, ~/.aws, ~/.config/rclone, shell customizations."
    echo "  - Local databases: clone the 'docker' repo and run 'docker compose up -d' in each folder."
    echo "  - Timeshift: open it once and choose the snapshot location."
    echo
    log_info "Manual downloads (no automated install):"
    echo "  - DaVinci Resolve      https://www.blackmagicdesign.com/products/davinciresolve  (libraries: --with resolve)"
    echo "  - IRPF and Receitanet  https://www.gov.br/receitafederal  (new version every year)"
    echo "  - yEd                  https://www.yworks.com/products/yed/download"
    echo "  - Antigravity CLI      https://antigravity.google"
    echo
    log_info "Log saved to $LOG_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# ── Main ──────────────────────────────────────────────────────────────────────
usage() { sed -n '/^# Usage/,/^# ===/p' "$0" | grep -v '^# ===' | sed 's/^# \{0,1\}//'; }

list_sections() {
    local s
    echo "Sections (in run order):"
    for s in "${SECTIONS[@]}"; do printf "  %-9s %s\n" "$s" "${SECTION_INFO[$s]}"; done
    echo
    echo "Optional extras (--with):"
    for s in "${EXTRAS[@]}"; do printf "  %-9s %s\n" "$s" "${EXTRA_INFO[$s]}"; done
}

parse_args() {
    while (($#)); do
        case "$1" in
            --only|--skip|--with)
                [[ -n "${2:-}" ]] || die "$1 needs a comma-separated list (see --list)"
                local -a items
                IFS=',' read -ra items <<< "$2"
                case "$1" in
                    --only) ONLY+=("${items[@]}") ;;
                    --skip) SKIP+=("${items[@]}") ;;
                    --with) WITH+=("${items[@]}") ;;
                esac
                shift ;;
            --vm|--headless) SKIP_GUI=true; SKIP_GAMES=true ;;
            --skip-gui)      SKIP_GUI=true ;;
            --skip-games)    SKIP_GAMES=true ;;
            --all)           FORCE_ALL=true ;;
            --list)          list_sections; exit 0 ;;
            -h|--help)       usage; exit 0 ;;
            *)               die "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done

    local x
    for x in "${ONLY[@]}" "${SKIP[@]}"; do
        contains "$x" "${SECTIONS[@]}" || die "Unknown section: $x (see --list)"
    done
    for x in "${WITH[@]}"; do
        contains "$x" "${EXTRAS[@]}" || die "Unknown extra: $x (see --list)"
    done
}

should_run() {
    local s=$1
    if [[ $s == extras ]]; then
        ((${#WITH[@]})) && ! contains extras "${SKIP[@]}"
        return
    fi
    if ((${#ONLY[@]})) && ! contains "$s" "${ONLY[@]}"; then return 1; fi
    contains "$s" "${SKIP[@]}" && return 1
    [[ $SKIP_GUI == true ]] && contains "$s" "${GUI_SECTIONS[@]}" && return 1
    [[ $SKIP_GAMES == true && $s == games ]] && return 1
    return 0
}

main() {
    parse_args "$@"
    [[ $EUID -eq 0 ]] && die "Run as your normal user, not root — the script calls sudo itself."
    have apt-get || die "This script is for Pop!_OS/Ubuntu (apt-get not found)."

    local os_name
    os_name=$(. /etc/os-release && echo "$NAME")
    OS_VERSION=$(. /etc/os-release && echo "$VERSION_ID")
    CODENAME=$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
    [[ $OS_VERSION == 24.04 ]] || log_warn "Written for Pop!_OS 24.04; this system is $os_name $OS_VERSION."

    if [[ $FORCE_ALL == false && $SKIP_GUI == false ]] && systemd-detect-virt --quiet 2>/dev/null; then
        SKIP_GUI=true; SKIP_GAMES=true
        log_warn "Virtual machine detected — skipping GUI apps and games (use --all to override)."
    fi

    LOG_FILE="$HOME/pop-setup-$(date +%Y%m%d-%H%M%S).log"
    exec > >(tee -a "$LOG_FILE") 2>&1
    log_info "System: $os_name $OS_VERSION ($CODENAME) | SKIP_GUI=$SKIP_GUI SKIP_GAMES=$SKIP_GAMES"

    sudo -v || die "sudo is required."
    # Keep the sudo timestamp fresh until this script exits
    ( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) 2>/dev/null &

    TMP_DIR=$(mktemp -d)
    chmod 755 "$TMP_DIR"   # lets apt's sandbox user read the downloaded .deb files
    trap 'rm -rf "$TMP_DIR"' EXIT

    apt_update
    apt_install curl wget jq gnupg ca-certificates unzip

    local s
    for s in "${SECTIONS[@]}"; do
        should_run "$s" || continue
        echo
        log "${BOLD}━━ $s — ${SECTION_INFO[$s]}${NC}"
        "section_$s"
    done

    log "Cleaning up..."
    apt_get autoremove -y || true

    verify
    summary
    ((${#FAILURES[@]} == 0))
}

# Allow 'source setup.sh' (for testing helpers) without running anything
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
