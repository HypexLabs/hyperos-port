#!/bin/bash
# Extraction utilities for HyperOS porting pipeline

set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"

# Extract ROM firmware zip (either OTA with payload.bin or Fastboot ROM zip)
extract_rom() {
    local rom_zip="$1"
    local dest_dir="$2"
    log_info "Extracting ROM ZIP: ${rom_zip} into ${dest_dir}..."
    mkdir -p "${dest_dir}"
    
    # Extract to target directory
    unzip -q "${rom_zip}" -d "${dest_dir}" || log_warn "Unzip completed with warnings"
    
    # Check if payload.bin exists
    if [ -f "${dest_dir}/payload.bin" ]; then
        log_info "Found payload.bin, dumping partitions..."
        mkdir -p "${dest_dir}/payload_out"
        payload-dumper -o "${dest_dir}/payload_out" "${dest_dir}/payload.bin"
        # Move dumped partition images to dest_dir
        mv "${dest_dir}/payload_out"/*.img "${dest_dir}/" 2>/dev/null || true
        rm -rf "${dest_dir}/payload_out" "${dest_dir}/payload.bin"
    fi
}

# Unpack super.img to separate partition images
unpack_super() {
    local super_img="$1"
    local output_dir="$2"
    log_info "Unpacking super image ${super_img}..."
    mkdir -p "${output_dir}"
    
    # Convert sparse to raw if necessary
    local raw_super="${super_img}"
    if simg2img "${super_img}" "${super_img}.raw" 2>/dev/null; then
        log_info "Converted sparse super.img to raw."
        raw_super="${super_img}.raw"
    fi
    
    # Run lpunpack
    lpunpack "${raw_super}" "${output_dir}"
    log_success "Unpacked super image partitions into ${output_dir}."
    
    if [ -f "${super_img}.raw" ]; then
        rm "${super_img}.raw"
    fi
}

# Extract individual partition image (EROFS or EXT4)
extract_partition_img() {
    local img_file="$1"
    local extract_dir="$2"
    local part_name
    part_name=$(basename "${img_file}" .img)
    
    log_info "Extracting partition ${part_name} image..."
    mkdir -p "${extract_dir}"
    
    # Detect filesystem type using file command or magic bytes
    # EROFS magic at offset 1024: 0xe2e1f5e0 (in little endian: e0 f5 e1 e2)
    # EXT4 magic at offset 1080: 0xef53 (in little endian: 53 ef)
    local filesystem="unknown"
    if od -An -t x1 -j 1024 -N 4 "${img_file}" | grep -q "e0 f5 e1 e2" || od -An -t x1 -j 1024 -N 4 "${img_file}" | grep -q "e2 e1 f5 e0"; then
        filesystem="erofs"
    elif od -An -t x1 -j 1080 -N 2 "${img_file}" | grep -q "53 ef" || od -An -t x1 -j 1080 -N 2 "${img_file}" | grep -q "ef 53"; then
        filesystem="ext4"
    fi
    
    log_info "Detected filesystem for ${part_name}: ${filesystem}"
    
    # Save the filesystem type for repacking later
    echo "${filesystem}" > "$(dirname "${extract_dir}")/${part_name}_fs_type.txt"
    
    if [ "${filesystem}" = "erofs" ]; then
        log_info "Extracting EROFS image using extract.erofs..."
        # Extract files and generate a fs_config and file_contexts file
        extract.erofs -x -i "${img_file}" -d "${extract_dir}"
        
        # Extract configuration metadata for recompiling (fs_config / file_contexts)
        # Some versions of extract.erofs can output configuration, otherwise we'll parse it
        # or recreate from system properties and base target.
    elif [ "${filesystem}" = "ext4" ]; then
        log_info "Mounting and extracting EXT4 image..."
        # In GitHub Actions, we can use sudo mount since we have root permissions
        local mount_point="${extract_dir}_mount"
        mkdir -p "${mount_point}"
        sudo mount -o ro,loop "${img_file}" "${mount_point}"
        
        # Copy files preserving permissions, owners, and contexts
        sudo cp -a "${mount_point}"/. "${extract_dir}/"
        sudo umount "${mount_point}"
        rmdir "${mount_point}"
    else
        log_warn "Unknown filesystem for ${part_name}, attempting mounting as fallback..."
        local mount_point="${extract_dir}_mount"
        mkdir -p "${mount_point}"
        if sudo mount -o ro,loop "${img_file}" "${mount_point}" 2>/dev/null; then
            sudo cp -a "${mount_point}"/. "${extract_dir}/"
            sudo umount "${mount_point}"
            log_success "Extracted via generic mount loop."
        else
            log_error "Failed to extract partition image ${img_file}!"
            rmdir "${mount_point}"
            return 1
        fi
        rmdir "${mount_point}"
    fi
    log_success "Partition ${part_name} extracted to ${extract_dir}."
}
