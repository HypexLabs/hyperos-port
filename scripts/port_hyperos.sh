#!/bin/bash
# Main HyperOS porting automation orchestrator script

set -euo pipefail
trap 'error_handler $LINENO "$BASH_SOURCE"' ERR

# Locate script directory
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"
source "${MY_DIR}/extract.sh"
source "${MY_DIR}/port.sh"
source "${MY_DIR}/repack.sh"

# Input Arguments
SRC_URL="${1:-}"
TGT_URL="${2:-}"
CODENAME="${3:-generic}"
ROM_TYPE="${4:-payload}" # payload or fastboot
OUTPUT_TYPE="${5:-flashable_zip}" # images or flashable_zip
export MERGE_PROP="${6:-true}"
export MERGE_SELINUX="${7:-true}"

usage() {
    echo "Usage: ./port_hyperos.sh <source_url> <target_url> <target_codename> [rom_type] [output_type]"
    echo "  rom_type: payload | fastboot"
    echo "  output_type: images | flashable_zip"
    exit 1
}

if [ -z "${SRC_URL}" ] || [ -z "${TGT_URL}" ]; then
    usage
fi

download_file() {
    local url="$1"
    local dest_dir="$2"
    local dest_name="$3"
    local output_path="${dest_dir}/${dest_name}"
    
    mkdir -p "${dest_dir}"
    
    # Check for Google Drive URL
    if [[ "${url}" == *"drive.google.com"* ]] || [[ "${url}" == *"docs.google.com"* ]]; then
        log_info "Detected Google Drive URL. Extracting file ID..."
        local file_id=""
        if [[ "${url}" == *"/file/d/"* ]]; then
            file_id=$(echo "${url}" | sed -E 's/.*\/file\/d\/([a-zA-Z0-9_-]+).*/\1/')
        elif [[ "${url}" == *"id="* ]]; then
            file_id=$(echo "${url}" | sed -E 's/.*id=([a-zA-Z0-9_-]+).*/\1/')
        fi
        
        if [ -n "${file_id}" ]; then
            log_info "Google Drive File ID: ${file_id}"
            log_info "Downloading from Google Drive (handling virus scan confirmation token)..."
            
            local confirm_code
            confirm_code=$(curl -s -L -c "${dest_dir}/cookies.txt" "https://docs.google.com/uc?export=download&id=${file_id}" | grep -oE 'confirm=[a-zA-Z0-9_]+' | head -n 1 | cut -d= -f2 || echo "")
            
            if [ -n "${confirm_code}" ]; then
                log_info "Confirmation token acquired: ${confirm_code}"
                if command -v aria2c &> /dev/null; then
                    aria2c --load-cookies="${dest_dir}/cookies.txt" -s 16 -x 16 -k 1M -d "${dest_dir}" -o "${dest_name}" "https://docs.google.com/uc?export=download&confirm=${confirm_code}&id=${file_id}"
                else
                    wget --load-cookies "${dest_dir}/cookies.txt" "https://docs.google.com/uc?export=download&confirm=${confirm_code}&id=${file_id}" -O "${output_path}"
                fi
            else
                log_info "No confirmation token needed (file is small or direct link available)."
                if command -v aria2c &> /dev/null; then
                    aria2c -s 16 -x 16 -k 1M -d "${dest_dir}" -o "${dest_name}" "https://docs.google.com/uc?export=download&id=${file_id}"
                else
                    wget -q --show-progress "https://docs.google.com/uc?export=download&id=${file_id}" -O "${output_path}"
                fi
            fi
            rm -f "${dest_dir}/cookies.txt"
        else
            log_error "Failed to parse Google Drive File ID from URL: ${url}"
            exit 1
        fi
    else
        # Direct link / other wget supported link
        log_info "Downloading via standard URL downloader..."
        if command -v aria2c &> /dev/null; then
            aria2c -s 16 -x 16 -k 1M -j 5 -d "${dest_dir}" -o "${dest_name}" "${url}"
        else
            wget -q --show-progress "${url}" -O "${output_path}"
        fi
    fi
}

main() {
    log_info "=========================================================="
    log_info "      Starting HyperOS Porting Automation Pipeline"
    log_info "      Target Device Codename: ${CODENAME}"
    log_info "=========================================================="
    
    check_disk_space
 
    # Step 1: Tool verification
    log_info "[Step 1/9] Checking dependencies..."
    if [ ! -d "${TOOLS_DIR}" ] || [ ! -f "${TOOLS_DIR}/payload-dumper" ]; then
        log_warn "Tools directory not set up. Running setup_tools.sh..."
        bash "${MY_DIR}/setup_tools.sh"
    fi
 
    # Step 2: Download ROM packages
    log_info "[Step 2/9] Downloading firmware packages..."
    mkdir -p "${SRC_DIR}" "${TGT_DIR}"
    
    log_info "Downloading Source ROM..."
    download_file "${SRC_URL}" "${SRC_DIR}" "source.zip"
    
    log_info "Downloading Target ROM..."
    download_file "${TGT_URL}" "${TGT_DIR}" "target.zip"

    # Step 3: Extract ROM zips
    log_info "[Step 3/9] Extracting ROM firmware ZIP files..."
    extract_rom "${SRC_DIR}/source.zip" "${SRC_DIR}"
    extract_rom "${TGT_DIR}/target.zip" "${TGT_DIR}"

    # Step 4: Locate and unpack super.img from both
    log_info "[Step 4/9] Locating and unpacking super images..."
    
    # Locate super.img in Target (Base Device)
    local tgt_super=""
    if [ -f "${TGT_DIR}/super.img" ]; then
        tgt_super="${TGT_DIR}/super.img"
    elif [ -f "${TGT_DIR}/images/super.img" ]; then
        tgt_super="${TGT_DIR}/images/super.img"
    fi
    
    # Locate super.img or partitions in Source
    local src_super=""
    if [ -f "${SRC_DIR}/super.img" ]; then
        src_super="${SRC_DIR}/super.img"
    elif [ -f "${SRC_DIR}/images/super.img" ]; then
        src_super="${SRC_DIR}/images/super.img"
    fi

    # Unpack target super
    if [ -n "${tgt_super}" ]; then
        unpack_super "${tgt_super}" "${TGT_EXT}"
    else
        log_error "Target super.img not found! Target ROM must contain super.img or partition images."
        exit 1
    fi

    # Unpack source super
    if [ -n "${src_super}" ]; then
        unpack_super "${src_super}" "${SRC_EXT}"
    else
        # If source does not have super.img, check if partitions are already dumped via payload-dumper
        log_info "Source super.img not found, checking for individual partition images..."
        mkdir -p "${SRC_EXT}"
        for part in "${PARTITIONS[@]}"; do
            if [ -f "${SRC_DIR}/${part}.img" ]; then
                cp "${SRC_DIR}/${part}.img" "${SRC_EXT}/"
            fi
        done
    fi

    # Step 5: Extract filesystem contents of partition images
    log_info "[Step 5/9] Extracting partition images filesystem..."
    for part in "${PARTITIONS[@]}"; do
        # Extract target partitions (required for base vendor, odm)
        if [ -f "${TGT_EXT}/${part}.img" ]; then
            extract_partition_img "${TGT_EXT}/${part}.img" "${TGT_DIR}/extracted_${part}"
        fi
        
        # Extract source partitions (required for system, product, system_ext)
        if [ -f "${SRC_EXT}/${part}.img" ]; then
            extract_partition_img "${SRC_EXT}/${part}.img" "${SRC_DIR}/extracted_${part}"
        fi
    done

    # Re-map extraction paths to conform to porting script structure
    # Source Extracted Directories
    mkdir -p "${SRC_EXT}"
    for part in "${PARTITIONS[@]}"; do
        if [ -d "${SRC_DIR}/extracted_${part}" ]; then
            mv "${SRC_DIR}/extracted_${part}" "${SRC_EXT}/${part}"
        fi
    done
    
    # Target Extracted Directories
    mkdir -p "${TGT_EXT}"
    for part in "${PARTITIONS[@]}"; do
        if [ -d "${TGT_DIR}/extracted_${part}" ]; then
            mv "${TGT_DIR}/extracted_${part}" "${TGT_EXT}/${part}"
        fi
    done

    # Step 6: Core porting assembly & modifications
    log_info "[Step 6/9] Performing core porting assembly & compatibility patching..."
    port_core_components
    patch_compatibility

    # Step 7: Repack partitions filesystem back to image files
    log_info "[Step 7/9] Repacking modified filesystems to partition images..."
    mkdir -p "${OUT_DIR}"
    
    # Get stock partitions list to only repack what is on stock super.img
    local stock_parts
    stock_parts=$(get_stock_partitions "${tgt_super}")
    log_info "Stock super partition list: ${stock_parts}"

    # Repack all assembled partitions that exist in stock super.img
    for part in ${stock_parts}; do
        if [ -d "${PORT_DIR}/${part}" ]; then
            repack_partition_img "${part}"
        else
            log_warn "Stock partition ${part} not found in ported sources, skipping repack."
        fi
    done

    # Generate disabled vbmeta for security bypass
    disable_vbmeta

    # Step 8: Build the new super.img
    log_info "[Step 8/9] Compiling new super.img..."
    build_super_img "${tgt_super}"

    # Step 9: Package Output Artifacts
    log_info "[Step 9/9] Generating output packages..."
    if [ "${OUTPUT_TYPE}" = "flashable_zip" ]; then
        create_flashable_zip "${CODENAME}"
    else
        log_info "Output type 'images' selected. Raw images are ready in ${OUT_DIR}/"
    fi

    # Cleanup temporary workdir to free space
    log_info "Cleaning up workspace..."
    # Keep only the final outputs
    find "${WORK_DIR}" -mindepth 1 -maxdepth 1 ! -name "output" -exec rm -rf {} + || true

    log_success "=========================================================="
    log_success "      HyperOS Porting Completed Successfully!"
    log_success "      Output files located in: ${OUT_DIR}/"
    log_success "=========================================================="
}

main
EOF
