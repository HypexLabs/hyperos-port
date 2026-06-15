#!/bin/bash
# Setup required x86_64 Linux tools for HyperOS porting

set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"

log_info "Setting up workspace tools in ${TOOLS_DIR}..."
mkdir -p "${TOOLS_DIR}"

# Update apt and install standard packages
log_info "Installing package dependencies..."
sudo apt-get update
sudo apt-get install -y \
    brotli \
    erofs-utils \
    e2fsprogs \
    android-sdk-libres-utils \
    android-sdk-platform-tools-common \
    python3 \
    python3-pip \
    unzip \
    wget \
    curl \
    git \
    liblz4-tool \
    aria2

# Download payload-dumper-go (x86_64 Linux)
log_info "Installing payload-dumper-go..."
PAYLOAD_DUMPER_VER="1.2.2"
wget -q "https://github.com/ssut/payload-dumper-go/releases/download/1.2.2/payload-dumper-go_${PAYLOAD_DUMPER_VER}_linux_amd64.tar.gz" -O "${TOOLS_DIR}/payload-dumper.tar.gz"
tar -xzf "${TOOLS_DIR}/payload-dumper.tar.gz" -C "${TOOLS_DIR}" payload-dumper-go
mv "${TOOLS_DIR}/payload-dumper-go" "${TOOLS_DIR}/payload-dumper"
chmod +x "${TOOLS_DIR}/payload-dumper"
rm "${TOOLS_DIR}/payload-dumper.tar.gz"

# Download lpunpack and lpmake if not installed
log_info "Checking/Installing lpunpack and lpmake..."
if ! command -v lpunpack &> /dev/null || ! command -v lpmake &> /dev/null; then
    log_info "lpunpack/lpmake not found in PATH, compiling or downloading prebuilts..."
    # Download prebuilt android-tools for x86_64 Linux (lpmake, lpunpack, lpdump)
    # Using a reliable host of static binaries or compiling
    wget -q "https://github.com/n00b-dev/android-tools-binaries/raw/master/linux-x86_64/lpunpack" -O "${TOOLS_DIR}/lpunpack"
    wget -q "https://github.com/n00b-dev/android-tools-binaries/raw/master/linux-x86_64/lpmake" -O "${TOOLS_DIR}/lpmake"
    wget -q "https://github.com/n00b-dev/android-tools-binaries/raw/master/linux-x86_64/lpdump" -O "${TOOLS_DIR}/lpdump"
    chmod +x "${TOOLS_DIR}/lpunpack" "${TOOLS_DIR}/lpmake" "${TOOLS_DIR}/lpdump"
else
    log_success "lpunpack and lpmake are already installed via apt."
    cp "$(which lpunpack)" "${TOOLS_DIR}/lpunpack" 2>/dev/null || true
    cp "$(which lpmake)" "${TOOLS_DIR}/lpmake" 2>/dev/null || true
fi

# Download avbtool.py
log_info "Downloading avbtool..."
wget -q "https://android.googlesource.com/platform/external/avb/+/refs/heads/main/libavb/avbtool.py?format=TEXT" -O "${TOOLS_DIR}/avbtool.b64"
base64 -d "${TOOLS_DIR}/avbtool.b64" > "${TOOLS_DIR}/avbtool"
chmod +x "${TOOLS_DIR}/avbtool"
rm "${TOOLS_DIR}/avbtool.b64"

# Download sdat2img.py
log_info "Downloading sdat2img..."
wget -q "https://raw.githubusercontent.com/xpirt/sdat2img/master/sdat2img.py" -O "${TOOLS_DIR}/sdat2img.py"
chmod +x "${TOOLS_DIR}/sdat2img.py"

log_success "Tools setup successfully!"
ls -la "${TOOLS_DIR}"
