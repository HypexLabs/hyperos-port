#!/bin/bash
# Core porting logic for HyperOS/MIUI ROM porting

set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${MY_DIR}/config.sh"

port_core_components() {
    log_info "Assembling partitions: System/Product/System_ext from Source; Vendor/ODM from Target..."
    mkdir -p "${PORT_DIR}"
    
    # 1. Copy OS partitions from Source ROM (the features we want to port)
    for part in "system" "system_ext" "product"; do
        if [ -d "${SRC_EXT}/${part}" ]; then
            log_info "Copying ${part} from Source..."
            mkdir -p "${PORT_DIR}/${part}"
            cp -a "${SRC_EXT}/${part}"/. "${PORT_DIR}/${part}/"
        else
            log_warn "Source partition ${part} not found."
        fi
    done
    
    # 2. Copy Hardware partitions from Target ROM (the base hardware we port to)
    for part in "vendor" "odm"; do
        if [ -d "${TGT_EXT}/${part}" ]; then
            log_info "Copying ${part} from Target..."
            mkdir -p "${PORT_DIR}/${part}"
            cp -a "${TGT_EXT}/${part}"/. "${PORT_DIR}/${part}/"
        else
            log_warn "Target partition ${part} not found."
        fi
    done

    # 3. Handle mi_ext partition
    # mi_ext usually contains region-specific and device-specific Xiaomi features
    # Best practice is to take Source's mi_ext for UI features, but merge Target's region overlays if needed.
    if [ -d "${SRC_EXT}/mi_ext" ]; then
        log_info "Copying mi_ext from Source..."
        mkdir -p "${PORT_DIR}/mi_ext"
        cp -a "${SRC_EXT}/mi_ext"/. "${PORT_DIR}/mi_ext/"
    elif [ -d "${TGT_EXT}/mi_ext" ]; then
        log_info "Copying mi_ext from Target..."
        mkdir -p "${PORT_DIR}/mi_ext"
        cp -a "${TGT_EXT}/mi_ext"/. "${PORT_DIR}/mi_ext/"
    fi
}

patch_compatibility() {
    log_info "Patching compatibility fixes based on HyperOS Porting Guide..."

    # 1. Overlay Integration from Stock (Target)
    # Copy exactly: DevicesAndroidOverlay.apk, DevicesOverlay.apk, MiuiFrameworkResOverlay.apk, AospFrameworkResOverlay.apk
    log_info "Copying overlays from stock/target..."
    mkdir -p "${PORT_DIR}/product/overlay"
    for overlay_apk in "DevicesAndroidOverlay.apk" "DevicesOverlay.apk" "MiuiFrameworkResOverlay.apk" "AospFrameworkResOverlay.apk"; do
        if [ -f "${TGT_EXT}/product/overlay/${overlay_apk}" ]; then
            cp -f "${TGT_EXT}/product/overlay/${overlay_apk}" "${PORT_DIR}/product/overlay/"
            log_info "Copied overlay: ${overlay_apk}"
        else
            log_warn "Stock overlay not found: ${overlay_apk}"
        fi
    done

    # 2. Display Config Integration
    # Open /etc/displayconfig and copy display_id_xxx.xml from stock
    log_info "Copying displayconfig display_id xmls from stock/target..."
    find "${TGT_EXT}" -path "*/etc/displayconfig" -type d | while read -r src_dir; do
        local rel_path="${src_dir#${TGT_EXT}/}"
        mkdir -p "${PORT_DIR}/${rel_path}"
        cp -f "${src_dir}"/display_id_*.xml "${PORT_DIR}/${rel_path}/" 2>/dev/null || true
        log_info "Copied display_id configs from ${rel_path}"
    done

    # 3. Display Features Integration
    # Open /etc/display_features and copy {device_codename}.xml from stock
    log_info "Copying display features xml from stock/target..."
    find "${TGT_EXT}" -path "*/etc/display_features" -type d | while read -r src_dir; do
        local rel_path="${src_dir#${TGT_EXT}/}"
        if [ -f "${src_dir}/${CODENAME}.xml" ]; then
            mkdir -p "${PORT_DIR}/${rel_path}"
            cp -f "${src_dir}/${CODENAME}.xml" "${PORT_DIR}/${rel_path}/"
            log_info "Copied display feature ${CODENAME}.xml to ${rel_path}"
        fi
    done

    # 4. VNDK Apexes Integration
    # Open /system_ext/apex/ and copy com.android.vndk.*.apex from stock
    log_info "Copying com.android.vndk.*.apex from stock/target..."
    if [ -d "${TGT_EXT}/system_ext/apex" ]; then
        mkdir -p "${PORT_DIR}/system_ext/apex"
        cp -f "${TGT_EXT}/system_ext/apex"/com.android.vndk.*.apex "${PORT_DIR}/system_ext/apex/" 2>/dev/null || true
        log_info "Copied VNDK apexes successfully"
    else
        log_warn "Target/Stock system_ext/apex directory not found."
    fi

    # 5. Merge build.prop files using python builder (for stability)
    if [ "${MERGE_PROP:-true}" = "true" ]; then
        log_info "Merging system, product, and system_ext build properties..."
        if [ -f "${TGT_EXT}/system/build.prop" ] && [ -f "${SRC_EXT}/system/build.prop" ]; then
            python3 "${MY_DIR}/build_prop_merger.py" "${TGT_EXT}/system/build.prop" "${SRC_EXT}/system/build.prop" "${PORT_DIR}/system/build.prop"
        fi
        if [ -f "${TGT_EXT}/product/build.prop" ] && [ -f "${SRC_EXT}/product/build.prop" ]; then
            python3 "${MY_DIR}/build_prop_merger.py" "${TGT_EXT}/product/build.prop" "${SRC_EXT}/product/build.prop" "${PORT_DIR}/product/build.prop"
        fi
        if [ -f "${TGT_EXT}/system_ext/build.prop" ] && [ -f "${SRC_EXT}/system_ext/build.prop" ]; then
            python3 "${MY_DIR}/build_prop_merger.py" "${TGT_EXT}/system_ext/build.prop" "${SRC_EXT}/system_ext/build.prop" "${PORT_DIR}/system_ext/build.prop"
        fi
    else
        log_info "Skipping build.prop merge (disabled in config)."
    fi

    # 6. Merge SELinux contexts
    if [ "${MERGE_SELINUX:-true}" = "true" ]; then
        log_info "Applying SELinux file contexts merge..."
        bash "${MY_DIR}/fix_contexts.sh" "${SRC_EXT}" "${TGT_EXT}" "${PORT_DIR}"
    else
        log_info "Skipping SELinux contexts merge (disabled in config)."
    fi

    log_success "Compatibility patches applied successfully."
}

# Run standalone if called directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    port_core_components
    patch_compatibility
fi
