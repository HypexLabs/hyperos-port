#!/bin/bash
# Repacking utilities for HyperOS porting pipeline

set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"

# Cleanup function to remove temporary directories and intermediate files
cleanup() {
    log_info "Cleaning up temporary work files..."
    rm -rf "${WORK_DIR}/zip_replace"
    # Remove any split super.img parts after merging
    rm -f ${OUT_DIR}/super.img.*
    log_success "Cleanup completed."
}
# Ensure cleanup runs on script exit
trap cleanup EXIT

repack_partition_img() {
    local part_name="$1"
    local src_dir="${PORT_DIR}/${part_name}"
    local out_img="${OUT_DIR}/${part_name}.img"
    
    # Force ext4 filesystem according to porting guide
    local fs_type="ext4"
    
    log_info "Repacking ${part_name} as forced EXT4 image..."
    mkdir -p "${OUT_DIR}"
    rm -f "${out_img}"

    # Locate file_contexts and fs_config
    local contexts_arg=""
    
    local contexts_file="${PORT_DIR}/${part_name}/etc/selinux/${part_name}_file_contexts"
    [ ! -f "${contexts_file}" ] && contexts_file="${PORT_DIR}/system/etc/selinux/plat_file_contexts"
    [ ! -f "${contexts_file}" ] && contexts_file="${PORT_DIR}/vendor/etc/selinux/vendor_file_contexts"
    
    if [ -f "${contexts_file}" ]; then
        contexts_arg="${contexts_file}"
        log_info "Using file contexts: ${contexts_arg}"
    fi

    # Build EXT4 image (Calculate size dynamically: 1.15x the size of the source directory)
    local dir_size_kb
    dir_size_kb=$(du -s -k "${src_dir}" | cut -f1)
    local img_size_kb=$(( (dir_size_kb * 115) / 100 + 10240 )) # Add 10MB safety margin
    
    log_info "Creating empty ext4 image of size $(( img_size_kb / 1024 )) MB..."
    dd if=/dev/zero of="${out_img}" bs=1M count=$(( img_size_kb / 1024 ))
    
    # Format image
    mke2fs -O ^has_journal -M "/${part_name}" -m 0 -t ext4 "${out_img}"
    
    # Pack files using e2fsdroid (maintaining permissions and contexts)
    local e2fsdroid_cmd="e2fsdroid"
    if [ -n "${contexts_arg}" ]; then
        e2fsdroid_cmd="${e2fsdroid_cmd} -S ${contexts_arg}"
    fi
    e2fsdroid_cmd="${e2fsdroid_cmd} -f ${src_dir} -a /${part_name} ${out_img}"
    
    log_info "Executing e2fsdroid..."
    ${e2fsdroid_cmd}
    
    log_success "Created ${out_img} successfully."
}

# Create vbmeta with disabled dm-verity
disable_vbmeta() {
    log_info "Generating vbmeta with disabled verification..."
    avbtool make_vbmeta_image \
        --flags 2 \
        --output "${OUT_DIR}/vbmeta.img"
    log_success "Disabled vbmeta.img created at ${OUT_DIR}/vbmeta.img."
}

get_stock_partitions() {
    local target_super_img="$1"
    if [ ! -f "${WORK_DIR}/super_metadata.txt" ]; then
        lpdump "${target_super_img}" > "${WORK_DIR}/super_metadata.txt" 2>/dev/null || true
    fi
    
    if [ -f "${WORK_DIR}/super_metadata.txt" ]; then
        # Extract partition names, stripping slot suffixes
        grep -A 1 "Name:" "${WORK_DIR}/super_metadata.txt" | grep -v "Group:" | awk '{print $2}' | sed -E 's/_[ab]$//g' | sort -u
    else
        # Fallback
        echo "system vendor product system_ext odm mi_ext"
    fi
}

# Build super.img using lpmake by parsing original super metadata
build_super_img() {
    local target_super_img="$1"
    log_info "Parsing original super.img layout from ${target_super_img}..."
    
    # Dump super metadata
    lpdump "${target_super_img}" > "${WORK_DIR}/super_metadata.txt" || {
        log_warn "Failed to dump target super metadata, using generic fallback."
        # Generic fallback variables
        METADATA_SIZE="65536"
        METADATA_SLOT="3"
        SUPER_SIZE="9126805504" # ~8.5GB typical size
        GROUP_NAME="qti_dynamic_partitions"
        GROUP_SIZE="9122611200"
    }
    
    # Extract metadata properties if lpdump was successful
    if [ -f "${WORK_DIR}/super_metadata.txt" ]; then
        SUPER_SIZE=$(grep -i "size:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $2}')
        METADATA_SIZE=$(grep -i "Metadata max size:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $4}')
        METADATA_SLOT=$(grep -i "Metadata slot count:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $4}')
        
        # Get dynamic group name and size
        GROUP_NAME=$(grep -A 1 "Name:" "${WORK_DIR}/super_metadata.txt" | grep -v "default" | grep "Name:" | head -n 1 | awk '{print $2}')
        GROUP_SIZE=$(grep -A 3 "Name: ${GROUP_NAME}" "${WORK_DIR}/super_metadata.txt" | grep "Maximum size:" | awk '{print $3}')
        
        log_info "Parsed Super Properties:"
        log_info "- Size: ${SUPER_SIZE} bytes"
        log_info "- Metadata Max Size: ${METADATA_SIZE}"
        log_info "- Metadata Slot Count: ${METADATA_SLOT}"
        log_info "- Partition Group: ${GROUP_NAME} (Max Size: ${GROUP_SIZE} bytes)"
    fi
    
    # Build lpmake command arguments
    # lpmake --device-size=SUPER_SIZE --metadata-size=METADATA_SIZE --metadata-slots=METADATA_SLOT --group=GROUP_NAME:GROUP_SIZE ...
    local lpmake_args="--device-size=${SUPER_SIZE} \
--metadata-size=${METADATA_SIZE} \
--metadata-slots=${METADATA_SLOT} \
--group=${GROUP_NAME}:${GROUP_SIZE}"
    
    # Calculate actual size of partition images and append them
    # Only include partitions that exist on the stock super.img
    for part in $(get_stock_partitions "${target_super_img}"); do
        local img_path="${OUT_DIR}/${part}.img"
        if [ -f "${img_path}" ]; then
            local img_size
            img_size=$(stat -c %s "${img_path}")
            lpmake_args="${lpmake_args} --partition=${part}:readonly:${img_size}:${GROUP_NAME} --image=${part}=${img_path}"
            log_info "Adding partition ${part} to super.img (${img_size} bytes)"
        fi
    done
    
    # Output path
    lpmake_args="${lpmake_args} --output=${OUT_DIR}/super.img"
    
    log_info "Executing lpmake to build super.img..."
    lpmake ${lpmake_args}
    log_success "Successfully built super.img at ${OUT_DIR}/super.img"
}

# Create flashable output ZIP by replacing super.img inside stock
create_flashable_zip() {
    local codename="$1"
    local stock_zip="${TGT_DIR}/target.zip"
    local output_zip="${OUT_DIR}/HyperOS_Ported_${codename}.zip"
    
    # Merge split super.img parts if they exist (redundant safety)
    if compgen -G "${OUT_DIR}/super.img.*" > /dev/null; then
        log_info "Merging split super.img parts before ZIP creation..."
        cat $(ls ${OUT_DIR}/super.img.* | sort) > "${OUT_DIR}/super_merged.img"
        mv "${OUT_DIR}/super_merged.img" "${OUT_DIR}/super.img"
        log_success "Merged split super.img into ${OUT_DIR}/super.img"
    fi
    local ported_super="${OUT_DIR}/super.img"
    
    # Copy stock ZIP to output path to preserve it
    cp -f "${stock_zip}" "${output_zip}"
    
    # Detect where super.img is inside the ZIP
    local super_zip_path
    super_zip_path=$(unzip -l "${output_zip}" | grep -oE "(images/)?super\.img" | head -n 1 || echo "super.img")
    
    log_info "Detected super.img location in stock zip: ${super_zip_path}"
    
    # Create a temp directory for replacement
    local replace_tmp="${WORK_DIR}/zip_replace"
    rm -rf "${replace_tmp}"
    mkdir -p "${replace_tmp}"
    
    if [[ "${super_zip_path}" == *"images/"* ]]; then
        mkdir -p "${replace_tmp}/images"
        cp -f "${ported_super}" "${replace_tmp}/images/super.img"
        (cd "${replace_tmp}" && zip -ur "${output_zip}" "images/super.img")
    else
        cp -f "${ported_super}" "${replace_tmp}/super.img"
        (cd "${replace_tmp}" && zip -ur "${output_zip}" "super.img")
    fi
    
    # Clean up temporary replacement dir
    rm -rf "${replace_tmp}"
    
    log_success "Ported ROM successfully compiled. Output flashable ZIP: ${output_zip}"
}

# Repacking utilities for HyperOS porting pipeline

set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"

repack_partition_img() {
    local part_name="$1"
    local src_dir="${PORT_DIR}/${part_name}"
    local out_img="${OUT_DIR}/${part_name}.img"
    
    # Force ext4 filesystem according to porting guide
    local fs_type="ext4"
    
    log_info "Repacking ${part_name} as forced EXT4 image..."
    mkdir -p "${OUT_DIR}"
    rm -f "${out_img}"

    # Locate file_contexts and fs_config
    local contexts_arg=""
    
    local contexts_file="${PORT_DIR}/${part_name}/etc/selinux/${part_name}_file_contexts"
    [ ! -f "${contexts_file}" ] && contexts_file="${PORT_DIR}/system/etc/selinux/plat_file_contexts"
    [ ! -f "${contexts_file}" ] && contexts_file="${PORT_DIR}/vendor/etc/selinux/vendor_file_contexts"
    
    if [ -f "${contexts_file}" ]; then
        contexts_arg="${contexts_file}"
        log_info "Using file contexts: ${contexts_arg}"
    fi

    # Build EXT4 image (Calculate size dynamically: 1.15x the size of the source directory)
    local dir_size_kb
    dir_size_kb=$(du -s -k "${src_dir}" | cut -f1)
    local img_size_kb=$(( (dir_size_kb * 115) / 100 + 10240 )) # Add 10MB safety margin
    
    log_info "Creating empty ext4 image of size $(( img_size_kb / 1024 )) MB..."
    dd if=/dev/zero of="${out_img}" bs=1M count=$(( img_size_kb / 1024 ))
    
    # Format image
    mke2fs -O ^has_journal -M "/${part_name}" -m 0 -t ext4 "${out_img}"
    
    # Pack files using e2fsdroid (maintaining permissions and contexts)
    local e2fsdroid_cmd="e2fsdroid"
    if [ -n "${contexts_arg}" ]; then
        e2fsdroid_cmd="${e2fsdroid_cmd} -S ${contexts_arg}"
    fi
    e2fsdroid_cmd="${e2fsdroid_cmd} -f ${src_dir} -a /${part_name} ${out_img}"
    
    log_info "Executing e2fsdroid..."
    ${e2fsdroid_cmd}
    
    log_success "Created ${out_img} successfully."
}

# Create vbmeta with disabled dm-verity
disable_vbmeta() {
    log_info "Generating vbmeta with disabled verification..."
    avbtool make_vbmeta_image \
        --flags 2 \
        --output "${OUT_DIR}/vbmeta.img"
    log_success "Disabled vbmeta.img created at ${OUT_DIR}/vbmeta.img."
}

get_stock_partitions() {
    local target_super_img="$1"
    if [ ! -f "${WORK_DIR}/super_metadata.txt" ]; then
        lpdump "${target_super_img}" > "${WORK_DIR}/super_metadata.txt" 2>/dev/null || true
    fi
    
    if [ -f "${WORK_DIR}/super_metadata.txt" ]; then
        # Extract partition names, stripping slot suffixes
        grep -A 1 "Name:" "${WORK_DIR}/super_metadata.txt" | grep -v "Group:" | awk '{print $2}' | sed -E 's/_[ab]$//g' | sort -u
    else
        # Fallback
        echo "system vendor product system_ext odm mi_ext"
    fi
}

# Build super.img using lpmake by parsing original super metadata
build_super_img() {
    local target_super_img="$1"
    log_info "Parsing original super.img layout from ${target_super_img}..."

    # Dump super metadata
    lpdump "${target_super_img}" > "${WORK_DIR}/super_metadata.txt" || {
        log_warn "Failed to dump target super metadata, using generic fallback."
        # Generic fallback variables
        METADATA_SIZE="65536"
        METADATA_SLOT="3"
        SUPER_SIZE="9126805504" # ~8.5GB typical size
        GROUP_NAME="qti_dynamic_partitions"
        GROUP_SIZE="9122611200"
    }

    # Extract metadata properties if lpdump was successful
    if [ -f "${WORK_DIR}/super_metadata.txt" ]; then
        SUPER_SIZE=$(grep -i "size:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $2}')
        METADATA_SIZE=$(grep -i "Metadata max size:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $4}')
        METADATA_SLOT=$(grep -i "Metadata slot count:" "${WORK_DIR}/super_metadata.txt" | head -n 1 | awk '{print $4}')
        
        # Get dynamic group name and size
        GROUP_NAME=$(grep -A 1 "Name:" "${WORK_DIR}/super_metadata.txt" | grep -v "default" | grep "Name:" | head -n 1 | awk '{print $2}')
        GROUP_SIZE=$(grep -A 3 "Name: ${GROUP_NAME}" "${WORK_DIR}/super_metadata.txt" | grep "Maximum size:" | awk '{print $3}')
        
        log_info "Parsed Super Properties:"
        log_info "- Size: ${SUPER_SIZE} bytes"
        log_info "- Metadata Max Size: ${METADATA_SIZE}"
        log_info "- Metadata Slot Count: ${METADATA_SLOT}"
        log_info "- Partition Group: ${GROUP_NAME} (Max Size: ${GROUP_SIZE} bytes)"
    fi

    # Build lpmake command arguments
    # lpmake --device-size=SUPER_SIZE --metadata-size=METADATA_SIZE --metadata-slots=METADATA_SLOT --group=GROUP_NAME:GROUP_SIZE ...
    local lpmake_args="--device-size=${SUPER_SIZE} \
--metadata-size=${METADATA_SIZE} \
--metadata-slots=${METADATA_SLOT} \
--group=${GROUP_NAME}:${GROUP_SIZE}"

    # Calculate actual size of partition images and append them
    # Only include partitions that exist on the stock super.img
    for part in $(get_stock_partitions "${target_super_img}"); do
        local img_path="${OUT_DIR}/${part}.img"
        if [ -f "${img_path}" ]; then
            local img_size
            img_size=$(stat -c %s "${img_path}")
            lpmake_args="${lpmake_args} --partition=${part}:readonly:${img_size}:${GROUP_NAME} --image=${part}=${img_path}"
            log_info "Adding partition ${part} to super.img (${img_size} bytes)"
        fi
    done

    # Output path
    lpmake_args="${lpmake_args} --output=${OUT_DIR}/super.img"

    log_info "Executing lpmake to build super.img..."
    lpmake ${lpmake_args}
    log_success "Successfully built super.img at ${OUT_DIR}/super.img"
}

# Create flashable output ZIP by replacing super.img inside stock
create_flashable_zip() {
    local codename="$1"
    local stock_zip="${TGT_DIR}/target.zip"
    local output_zip="${OUT_DIR}/HyperOS_Ported_${codename}.zip"
    
    # Merge split super.img parts if they exist
    if compgen -G "${OUT_DIR}/super.img.*" > /dev/null; then
        log_info "Merging split super.img parts..."
        cat $(ls ${OUT_DIR}/super.img.* | sort) > "${OUT_DIR}/super_merged.img"
        mv "${OUT_DIR}/super_merged.img" "${OUT_DIR}/super.img"
        log_success "Merged split super.img into ${OUT_DIR}/super.img"
    fi
    local ported_super="${OUT_DIR}/super.img"
    
    # Copy stock ZIP to output path to preserve it
    cp -f "${stock_zip}" "${output_zip}"
    
    # Detect where super.img is inside the ZIP
    local super_zip_path
    super_zip_path=$(unzip -l "${output_zip}" | grep -oE "(images/)?super\.img" | head -n 1 || echo "super.img")
    
    log_info "Detected super.img location in stock zip: ${super_zip_path}"
    
    # Create a temp directory for replacement
    local replace_tmp="${WORK_DIR}/zip_replace"
    rm -rf "${replace_tmp}"
    mkdir -p "${replace_tmp}"
    
    if [[ "${super_zip_path}" == *"images/"* ]]; then
        mkdir -p "${replace_tmp}/images"
        cp -f "${ported_super}" "${replace_tmp}/images/super.img"
        cd "${replace_tmp}"
        zip -ur "${output_zip}" "images/super.img"
        cd - >/dev/null
    else
        cp -f "${ported_super}" "${replace_tmp}/super.img"
        cd "${replace_tmp}"
        zip -ur "${output_zip}" "super.img"
        cd - >/dev/null
    fi
    
    # Clean up
    rm -rf "${replace_tmp}"
    
    log_success "Ported ROM successfully compiled. Output flashable ZIP: ${output_zip}"
}
