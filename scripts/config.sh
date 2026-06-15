#!/bin/bash
# Shared configuration and utility functions for HyperOS porting

# Directories
export WORK_DIR="${GITHUB_WORKSPACE:-/tmp/hyperos_port}"
export SRC_DIR="${WORK_DIR}/source"
export TGT_DIR="${WORK_DIR}/target"
export OUT_DIR="${WORK_DIR}/output"
export TOOLS_DIR="${WORK_DIR}/tools"

# Extracted paths
export SRC_EXT="${SRC_DIR}/extracted"
export TGT_EXT="${TGT_DIR}/extracted"
export PORT_DIR="${WORK_DIR}/port_workspace"

# Path to tool binaries
export PATH="${TOOLS_DIR}:${PATH}"

# Partitions to process (typical Xiaomi HyperOS dynamic partitions)
export PARTITIONS=("system" "vendor" "product" "system_ext" "odm" "mi_ext")

# Color Codes
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export PURPLE='\033[0;35m'
export CYAN='\033[0;36m'
export NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Error handler
error_handler() {
    log_error "An error occurred on line $1 of script $2. Exiting."
    exit 1
}

# Check disk space
check_disk_space() {
    log_info "Checking available disk space..."
    df -h .
}
