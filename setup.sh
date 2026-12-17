#!/bin/bash
# =============================================================================
# Pop!_OS / Ubuntu Setup Script
# =============================================================================
# Combines and replaces pop-os-script.sh + pop-os-downloads.sh
#
# Usage:
#   bash setup.sh [options]
#
# Options:
#   --vm, --headless   Force VM mode: skips GUI apps, games, GPU tools
#   --skip-gui         Skip desktop/GUI-only applications
#   --skip-games       Skip gaming applications
#   --all              Install everything, overriding VM auto-detection
#
# VM mode is auto-detected. In a virtual machine:
#   - Skips: GUI apps, OBS, Steam, Lutris, Vulkan, KVM, JetBrains Toolbox
#   - Keeps: all development tools, Docker, Kubernetes, CLI utilities
# =============================================================================

set -uo pipefail

# ── Colours & Logging ─────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()      { echo -e "${GREEN}[+]${NC} $*"; }
log_info() { echo -e "${BLUE}[i]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[!]${NC} $*"; }
log_err()  { echo -e "${RED}[x]${NC} $*" >&2; }

# ── Argument Parsing ──────────────────────────────────────────────────────────
SKIP_GUI=false
SKIP_GAMES=false
FORCE_ALL=false

for arg in "$@"; do
    case "$arg" in
        --vm|--headless) SKIP_GUI=true;  SKIP_GAMES=true  ;;
        --skip-gui)      SKIP_GUI=true                    ;;
        --skip-games)    SKIP_GAMES=true                  ;;
        --all)           FORCE_ALL=true                   ;;
        --help|-h)
            sed -n '/^# Usage/,/^# ===/p' "$0" | grep -v '^# ===' | sed 's/^# \?//'
            exit 0 ;;
        *) log_err "Unknown option: $arg  (use --help for usage)"; exit 1 ;;
    esac
done

# ── VM Auto-detection ─────────────────────────────────────────────────────────
IS_VM=false
if [[ "$FORCE_ALL" == "false" && "$SKIP_GUI" == "false" ]]; then
    if command -v systemd-detect-virt &>/dev/null && systemd-detect-virt --quiet 2>/dev/null; then
        IS_VM=true; SKIP_GUI=true; SKIP_GAMES=true
        log_warn "Virtual machine detected — skipping GUI-only and gaming packages."
        log_info "Run with --all to override and install everything."
    fi
fi

log_info "Mode: VM=${IS_VM}  SKIP_GUI=${SKIP_GUI}  SKIP_GAMES=${SKIP_GAMES}"
echo ""

# ── Helpers ───────────────────────────────────────────────────────────────────
apt_install() { sudo apt-get install -y "$@" || log_warn "Some packages failed to install: $*"; }

require_root_or_sudo() {
    if ! sudo -n true 2>/dev/null; then
        log_err "This script requires sudo privileges."; exit 1
    fi
}

require_root_or_sudo

# =============================================================================
# 1. SYSTEM UPDATE
# =============================================================================
log "Updating system packages..."
sudo apt-get update && sudo apt-get upgrade -y

# =============================================================================
# 2. CORE CLI UTILITIES  (always installed)
# =============================================================================
log "Installing core CLI utilities..."
apt_install \
    unrar zip unzip p7zip-full p7zip-rar rar \
    jq vim tree curl wget \
    apt-transport-https ca-certificates gnupg lsb-release \
    htop neofetch \
    xclip \
    speedtest-cli \
    cmatrix figlet aview imagemagick

# =============================================================================
# 3. MEDIA & CODECS  (skipped in VM)
# =============================================================================
if [[ "$SKIP_GUI" == "false" ]]; then
    log "Installing media codecs..."
    apt_install ubuntu-restricted-extras ffmpeg

    log "Installing media applications..."
    apt_install vlc audacity handbrake shotwell gimp cheese winff

    # Simple Screen Recorder
    apt_install simplescreenrecorder

    # OBS Studio (official PPA for latest version)
    log "Installing OBS Studio..."
    sudo add-apt-repository -y ppa:obsproject/obs-studio
    sudo apt-get update
    apt_install obs-studio

    # Spotify (updated GPG method — apt-key is deprecated)
    log "Installing Spotify..."
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -sS https://download.spotify.com/debian/pubkey_5384CE82BA52C83A.asc \
        | sudo gpg --dearmor --yes -o /etc/apt/keyrings/spotify.gpg
    echo "deb [signed-by=/etc/apt/keyrings/spotify.gpg] http://repository.spotify.com stable non-free" \
        | sudo tee /etc/apt/sources.list.d/spotify.list
    sudo apt-get update
    apt_install spotify-client
else
    log_info "Skipping media/GUI apps (VM mode) — installing FFmpeg only."
    apt_install ffmpeg
fi

# =============================================================================
# 4. DESKTOP APPLICATIONS  (skipped in VM)
# =============================================================================
if [[ "$SKIP_GUI" == "false" ]]; then
    log "Installing desktop applications..."
    apt_install tilix thunderbird telegram-desktop libreoffice
    apt_install transmission keepassxc stacer laptop-mode-tools

    # Google Chrome (official repo — not in apt by default)
    log "Installing Google Chrome..."
    sudo install -m 0755 -d /etc/apt/keyrings
    wget -qO- https://dl.google.com/linux/linux_signing_key.pub \
        | sudo gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] \
http://dl.google.com/linux/chrome/deb/ stable main" \
        | sudo tee /etc/apt/sources.list.d/google-chrome.list
    sudo apt-get update
    apt_install google-chrome-stable

    # Discord (no official apt repo — download .deb directly)
    log "Installing Discord..."
    wget -qO /tmp/discord.deb "https://discord.com/api/download?platform=linux&format=deb"
    sudo dpkg -i /tmp/discord.deb || sudo apt-get install -f -y
    rm -f /tmp/discord.deb

    # Vulkan tools (GPU-dependent; skip gracefully on unsupported hardware)
    log "Installing Vulkan tools..."
    apt_install vulkan-tools
    vulkaninfo &>/dev/null 2>&1 \
        && log_info "Vulkan: OK" \
        || log_warn "vulkaninfo failed — GPU may not support Vulkan (normal on some setups)."
else
    log_info "Skipping desktop applications (VM mode)."
fi

# =============================================================================
# 5. JAVA  (LTS versions — always installed)
# =============================================================================
log "Installing Java LTS (11, 17, 21)..."
# openjdk-14 is EOL; replaced by 17 and 21
apt_install openjdk-11-jdk openjdk-17-jdk openjdk-21-jdk

# Set Java 21 as default non-interactively
JAVA_21_BIN=$(update-alternatives --list java 2>/dev/null | grep java-21 | head -1)
if [[ -n "$JAVA_21_BIN" ]]; then
    sudo update-alternatives --set java "$JAVA_21_BIN"
    log_info "Default Java set to 21. Run 'sudo update-alternatives --config java' to change."
else
    log_warn "Java 21 binary not found — run 'sudo update-alternatives --config java' manually."
fi

# =============================================================================
# 6. SDKMAN + JVM BUILD TOOLS  (always installed)
# =============================================================================
log "Installing SDKMAN!..."
if [[ ! -d "$HOME/.sdkman" ]]; then
    curl -s "https://get.sdkman.io" | bash
fi

# Source SDKMAN in current shell session
# shellcheck source=/dev/null
source "$HOME/.sdkman/bin/sdkman-init.sh"
sdk version

log "Installing Maven, Gradle, Kotlin via SDKMAN!..."
# </dev/null prevents interactive prompts (accepts defaults)
sdk install maven  </dev/null || true
sdk install gradle </dev/null || true
sdk install kotlin </dev/null || true

# Elixir (via apt — pulls in Erlang as a dependency)
log "Installing Elixir..."
apt_install elixir

# =============================================================================
# 7. DOCKER CE  (official repo — replaces deprecated docker.io package)
# =============================================================================
log "Installing Docker CE..."

# Remove conflicting legacy packages if present
for pkg in docker.io docker-doc docker-compose podman-docker containerd runc; do
    sudo apt-get remove -y "$pkg" 2>/dev/null || true
done

sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# UBUNTU_CODENAME is set in Pop!_OS to the upstream Ubuntu codename (e.g. jammy, noble)
DOCKER_CODENAME=$(grep UBUNTU_CODENAME /etc/os-release | cut -d= -f2)
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu ${DOCKER_CODENAME} stable" \
    | sudo tee /etc/apt/sources.list.d/docker.list

sudo apt-get update
apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Add user to docker group (effective after logout/login — do NOT use newgrp here as it forks a shell)
sudo groupadd docker 2>/dev/null || true
sudo usermod -aG docker "$USER"
log_warn "Docker group change requires logout/login to take effect."

# Portainer CE (updated from deprecated portainer/portainer image; port 9443 for HTTPS)
log "Installing Portainer CE..."
if sudo docker info &>/dev/null 2>&1; then
    docker volume create portainer_data 2>/dev/null || true
    docker run -d \
        -p 8000:8000 -p 9443:9443 \
        --name portainer \
        --restart=always \
        -v /var/run/docker.sock:/var/run/docker.sock \
        -v portainer_data:/data \
        portainer/portainer-ce:latest 2>/dev/null \
        || log_warn "Portainer already running or Docker socket unavailable."
    log_info "Portainer CE available at https://localhost:9443"
else
    log_warn "Docker daemon not running — skipping Portainer. Start Docker and run manually."
fi

# =============================================================================
# 8. KUBERNETES TOOLS  (always installed)
# =============================================================================

# kubectl (always fetches latest stable release)
log "Installing kubectl..."
KUBECTL_VERSION=$(curl -Ls https://dl.k8s.io/release/stable.txt)
curl -LO "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
rm kubectl
kubectl version --client

# kompose (dynamic latest version — was hardcoded at v1.22.0, now v1.38.0+)
log "Installing kompose..."
KOMPOSE_VERSION=$(curl -s https://api.github.com/repos/kubernetes/kompose/releases/latest \
    | grep '"tag_name"' | cut -d'"' -f4)
curl -L "https://github.com/kubernetes/kompose/releases/download/${KOMPOSE_VERSION}/kompose-linux-amd64" \
    -o /tmp/kompose
sudo install -o root -g root -m 0755 /tmp/kompose /usr/local/bin/kompose
rm /tmp/kompose
kompose version

# Minikube
log "Installing Minikube..."
curl -LO https://storage.googleapis.com/minikube/releases/latest/minikube_latest_amd64.deb
sudo dpkg -i minikube_latest_amd64.deb
rm minikube_latest_amd64.deb

# In a VM, use the docker driver (virtualbox driver requires nested virt or bare-metal)
MINIKUBE_DRIVER="docker"
if [[ "$IS_VM" == "true" ]]; then
    log_info "VM detected — Minikube will use driver: docker"
fi
log_info "Run 'minikube start --driver=${MINIKUBE_DRIVER}' to start the cluster."

# =============================================================================
# 9. VISUAL STUDIO CODE  (always installed)
# =============================================================================
log "Installing Visual Studio Code..."
sudo install -m 0755 -d /etc/apt/keyrings
wget -qO /tmp/microsoft.asc https://packages.microsoft.com/keys/microsoft.asc
sudo gpg --dearmor --yes -o /etc/apt/keyrings/packages.microsoft.gpg < /tmp/microsoft.asc
rm /tmp/microsoft.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/packages.microsoft.gpg] \
https://packages.microsoft.com/repos/code stable main" \
    | sudo tee /etc/apt/sources.list.d/vscode.list
sudo apt-get update
apt_install code

# =============================================================================
# 10. NVM — Node Version Manager  (always installed)
# =============================================================================
log "Installing NVM..."
# Fetch latest version dynamically (was hardcoded at v0.37.2, now v0.40.4+)
NVM_VERSION=$(curl -s https://api.github.com/repos/nvm-sh/nvm/releases/latest \
    | grep '"tag_name"' | cut -d'"' -f4)
curl -o- "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | bash
log_info "NVM ${NVM_VERSION} installed. Run 'source ~/.bashrc' then 'nvm install --lts'."

# =============================================================================
# 11. GO LANGUAGE  (always installed)
# =============================================================================
log "Installing Go..."
# Download the current stable version dynamically (was hardcoded at go1.16.2)
GO_VERSION=$(curl -s "https://go.dev/VERSION?m=text" | head -1)
curl -LO "https://go.dev/dl/${GO_VERSION}.linux-amd64.tar.gz"
sudo rm -rf /usr/local/go
sudo tar -C /usr/local -xzf "${GO_VERSION}.linux-amd64.tar.gz"
rm "${GO_VERSION}.linux-amd64.tar.gz"

# Persist Go PATH across sessions
if ! grep -q '/usr/local/go/bin' "$HOME/.bashrc"; then
    echo 'export PATH=$PATH:/usr/local/go/bin' >> "$HOME/.bashrc"
fi
export PATH=$PATH:/usr/local/go/bin
go version

# =============================================================================
# 12. SERVERLESS FRAMEWORK  (always installed)
# =============================================================================
log "Installing Serverless Framework..."
curl -o- -L https://slss.io/install | bash \
    || log_warn "Serverless install failed — ensure NVM/Node is active and retry."

# =============================================================================
# 13. JETBRAINS TOOLBOX  (skipped in VM — GUI app)
# =============================================================================
# Replaces the manual tarball extraction per-IDE from pop-os-downloads.sh.
# Toolbox manages all JetBrains IDEs (IntelliJ, WebStorm, GoLand, DataGrip, etc.)
if [[ "$SKIP_GUI" == "false" ]]; then
    log "Installing JetBrains Toolbox..."
    TOOLBOX_URL=$(curl -s \
        'https://data.services.jetbrains.com/products/releases?code=TBA&latest=true&type=release' \
        | grep -o '"linux":{"link":"[^"]*"' | grep -o 'https://[^"]*' | head -1)

    if [[ -n "$TOOLBOX_URL" ]]; then
        wget -qO /tmp/jetbrains-toolbox.tar.gz "$TOOLBOX_URL"
        TOOLBOX_DIR=$(tar -tzf /tmp/jetbrains-toolbox.tar.gz | head -1 | cut -f1 -d"/")
        tar -xzf /tmp/jetbrains-toolbox.tar.gz -C /tmp/
        sudo mv "/tmp/${TOOLBOX_DIR}/jetbrains-toolbox" /usr/local/bin/
        rm -rf /tmp/jetbrains-toolbox.tar.gz "/tmp/${TOOLBOX_DIR}"
        log_info "Run 'jetbrains-toolbox' to install IntelliJ, WebStorm, GoLand, DataGrip, etc."
    else
        log_warn "Could not fetch Toolbox URL — download manually: https://www.jetbrains.com/toolbox-app/"
    fi
else
    log_info "Skipping JetBrains Toolbox (VM mode)."
fi

# =============================================================================
# 14. KVM / VIRTUALIZATION  (bare-metal only)
# =============================================================================
# Installing KVM inside a VM (without nested virtualization) is not useful.
# Updated packages: libvirt-bin was split into libvirt-daemon-system + libvirt-clients
# Removed: ubuntu-vm-builder (deprecated), ia32-libs-multiarch (non-existent)
if [[ "$IS_VM" == "false" ]]; then
    log "Checking KVM support..."
    apt_install cpu-checker
    if grep -qE '(vmx|svm)' /proc/cpuinfo && kvm-ok &>/dev/null 2>&1; then
        log "Installing KVM..."
        apt_install \
            qemu-kvm libvirt-daemon-system libvirt-clients \
            bridge-utils virt-manager
        sudo usermod -aG libvirt "$USER"
        sudo usermod -aG kvm "$USER"
        log_info "KVM installed. Logout/login for group changes to take effect."
    else
        log_warn "KVM not supported on this CPU — skipping."
    fi
else
    log_info "Skipping KVM install (already running inside a VM)."
fi

# =============================================================================
# 15. GAMES  (skipped in VM)
# =============================================================================
if [[ "$SKIP_GAMES" == "false" ]]; then
    log "Installing gaming applications..."
    apt_install steam lutris
    apt_install ratbagd piper   # Logitech mouse driver + GUI
else
    log_info "Skipping games (VM mode or --skip-games)."
fi

# =============================================================================
# 16. SYSTEM CONFIGURATION
# =============================================================================
log "Applying system configuration..."

# 24-hour clock (requires GNOME session — skips gracefully in headless/VM)
gsettings set org.gnome.desktop.interface clock-format 24h 2>/dev/null \
    || log_warn "gsettings unavailable — skipping clock format (normal in headless/VM)."

# =============================================================================
# 17. CLEANUP
# =============================================================================
log "Cleaning up..."
sudo apt-get autoremove -y
sudo apt-get clean

# =============================================================================
# 18. VERIFICATION
# =============================================================================
echo ""
log "Verifying installed tools..."
echo ""

check_tool() {
    local name="$1"; shift
    if "$@" &>/dev/null 2>&1; then
        echo -e "  ${GREEN}✓${NC} ${name}"
    else
        echo -e "  ${RED}✗${NC} ${name}  (run: $*)"
    fi
}

check_tool "Java"           java -version
check_tool "Docker"         docker --version
check_tool "Docker Compose" docker compose version
check_tool "kubectl"        kubectl version --client
check_tool "Minikube"       minikube version
check_tool "kompose"        kompose version
check_tool "Go"             go version
check_tool "VSCode"         code --version
check_tool "SDKMAN"         sdk version
check_tool "Maven"          mvn --version
check_tool "Gradle"         gradle --version
check_tool "Kotlin"         kotlinc -version
check_tool "Elixir"         elixir --version
[[ "$SKIP_GUI" == "false" ]] && check_tool "JetBrains Toolbox" jetbrains-toolbox --version

echo ""

# =============================================================================
# 19. SUMMARY
# =============================================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
log "Setup complete!"
echo ""
log_info "Next steps:"
echo "  1. source ~/.bashrc        — activate NVM and Go PATH"
echo "  2. nvm install --lts       — install latest Node.js LTS"
echo "  3. Log out and back in     — apply Docker/KVM group changes"
echo "  4. sudo update-alternatives --config java  — switch Java version"
if [[ "$SKIP_GUI" == "false" ]]; then
    echo "  5. jetbrains-toolbox       — install JetBrains IDEs"
fi
if [[ "$IS_VM" == "true" ]]; then
    echo ""
    log_info "VM mode was active. Skipped: GUI apps, OBS, games, KVM, Vulkan, JetBrains Toolbox."
    log_info "Re-run with --all to install everything regardless of VM detection."
fi
echo ""
log_info "Manual downloads (no silent/automated install available):"
echo "  - DaVinci Resolve    https://www.blackmagicdesign.com/products/davinciresolve"
echo "  - MongoDB Compass    https://www.mongodb.com/try/download/compass"
echo "  - Insomnia           https://insomnia.rest/download"
echo "  - draw.io Desktop    https://github.com/jgraph/drawio-desktop/releases"
echo "  - Skype              https://www.skype.com/get-skype"
echo "  - MegaSync           https://mega.io/desktop"
echo "  - Dropbox            https://www.dropbox.com/install"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
