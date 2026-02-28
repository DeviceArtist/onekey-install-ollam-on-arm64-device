
#!/bin/bash

# Set strict mode
set -euo pipefail

# Color definitions
red="$( (/usr/bin/tput bold || :; /usr/bin/tput setaf 1 || :) 2>&-)"
green="$( (/usr/bin/tput bold || :; /usr/bin/tput setaf 2 || :) 2>&-)"
yellow="$( (/usr/bin/tput bold || :; /usr/bin/tput setaf 3 || :) 2>&-)"
reset="$( (/usr/bin/tput sgr0 || :) 2>&-)"

# Status message function
status() { echo "${green}>>> $*${reset}" >&2; }
error() { echo "${red}ERROR:${reset} $*" >&2; exit 1; }
warning() { echo "${yellow}WARNING:${reset} $*" >&2; }

# Check and install required tools
check_and_install() {
    local tool=$1
    local install_cmd=$2
    
    if ! command -v "$tool" >/dev/null 2>&1; then
        status "$tool not found, installing..."
        if command -v sudo >/dev/null 2>&1; then
            sudo $install_cmd
        else
            error "Administrator privileges required to install $tool, please run this script with sudo"
        fi
    fi
}

# Check and install curl
check_and_install "curl" "apt update && apt install -y curl"

# Check and install zstd
check_and_install "zstd" "apt update && apt install -y zstd"

# Define filename and download URL
FILENAME="ollama-linux-arm64.tar.zst"
DOWNLOAD_URL="https://github.com/ollama/ollama/releases/download/v0.17.4/ollama-linux-arm64.tar.zst"

# Check if file exists
if [ -f "$FILENAME" ]; then
    status "File $FILENAME exists, starting decompression..."
else
    status "File $FILENAME does not exist, starting download..."
    
    # Download file with progress bar
    if curl -L --progress-bar -o "$FILENAME" "$DOWNLOAD_URL"; then
        status "Download completed! File saved as: $FILENAME"
        status "Starting decompression..."
    else
        error "Download failed, please check network connection or URL"
        exit 0
    fi
fi

available() { command -v $1 >/dev/null; }

SUDO=
if [ "$(id -u)" -ne 0 ]; then
    # Running as root, no need for sudo
    if ! available sudo; then
        error "This script requires superuser permissions. Please re-run as root."
    fi

    SUDO="sudo"
fi

for BINDIR in /usr/local/bin /usr/bin /bin; do
    echo $PATH | grep -q $BINDIR && break || continue
done

OLLAMA_INSTALL_DIR=$(dirname ${BINDIR})

if [ -d "$OLLAMA_INSTALL_DIR/lib/ollama" ] ; then
    status "Cleaning up old version at $OLLAMA_INSTALL_DIR/lib/ollama"
    $SUDO rm -rf "$OLLAMA_INSTALL_DIR/lib/ollama"
fi

status "Installing ollama to $OLLAMA_INSTALL_DIR"
$SUDO install -o0 -g0 -m755 -d $BINDIR
$SUDO install -o0 -g0 -m755 -d "$OLLAMA_INSTALL_DIR/lib/ollama"
zstd -d -c  $FILENAME | $SUDO tar -xf - -C $OLLAMA_INSTALL_DIR

if [ "$OLLAMA_INSTALL_DIR/bin/ollama" != "$BINDIR/ollama" ] ; then
    status "Making ollama accessible in the PATH in $BINDIR"
    $SUDO ln -sf "$OLLAMA_INSTALL_DIR/ollama" "$BINDIR/ollama"
fi

install_success() {
    status 'The Ollama API is now available at 127.0.0.1:11434.'
    status 'Install complete. Run "ollama" from the command line.'
}
trap install_success EXIT

configure_systemd() {
    if ! id ollama >/dev/null 2>&1; then
        status "Creating ollama user..."
        $SUDO useradd -r -s /bin/false -U -m -d /usr/share/ollama ollama
    fi
    if getent group render >/dev/null 2>&1; then
        status "Adding ollama user to render group..."
        $SUDO usermod -a -G render ollama
    fi
    if getent group video >/dev/null 2>&1; then
        status "Adding ollama user to video group..."
        $SUDO usermod -a -G video ollama
    fi

    status "Adding current user to ollama group..."
    $SUDO usermod -a -G ollama $(whoami)

    status "Creating ollama systemd service..."
    cat <<EOF | $SUDO tee /etc/systemd/system/ollama.service >/dev/null
[Unit]
Description=Ollama Service
After=network-online.target

[Service]
ExecStart=$BINDIR/ollama serve
User=ollama
Group=ollama
Restart=always
RestartSec=3
Environment="PATH=$PATH"

[Install]
WantedBy=default.target
EOF
    SYSTEMCTL_RUNNING="$(systemctl is-system-running || true)"
    case $SYSTEMCTL_RUNNING in
        running|degraded)
            status "Enabling and starting ollama service..."
            $SUDO systemctl daemon-reload
            $SUDO systemctl enable ollama

            start_service() { $SUDO systemctl restart ollama; }
            trap start_service EXIT
            ;;
        *)
            warning "systemd is not running"
            ;;
    esac
}

echo "export OLLAMA_MODELS=~/.ollama_models" >> .bashrc


if available systemctl; then
    configure_systemd
else
    echo "ollama serve" >> .bashrc
fi