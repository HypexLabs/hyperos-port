#!/usr/bin/env python3
# Smart build.prop merger for HyperOS porting

import sys
import os

def parse_prop_file(file_path):
    props = {}
    comments = []
    if not os.path.exists(file_path):
        return props
    
    with open(file_path, 'r', encoding='utf-8', errors='ignore') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            if '=' in line:
                key, val = line.split('=', 1)
                props[key.strip()] = val.strip()
    return props

def merge_props(target_file, source_file, output_file):
    print(f"[build_prop_merger] Merging target:{target_file} and source:{source_file} -> {output_file}")
    
    target_props = parse_prop_file(target_file)
    source_props = parse_prop_file(source_file)
    
    merged_props = {}
    
    # List of hardware/device-specific properties that MUST come from Target (Base Device)
    target_override_keys = [
        # Product & Device info
        "ro.product.model", "ro.product.brand", "ro.product.device", 
        "ro.product.name", "ro.product.manufacturer", "ro.product.marketname",
        "ro.product.board", "ro.product.cpu.abi", "ro.product.cpu.abilist",
        "ro.product.cpu.abilist32", "ro.product.cpu.abilist64",
        "ro.product.locale",
        
        # SoC & Board platforms
        "ro.board.platform", "ro.hardware", "ro.chipname", "ro.arch",
        "ro.soc.manufacturer", "ro.soc.model",
        
        # Display/DPI (Keep target's density for screen scaling)
        "ro.sf.lcd_density", "qemu.sf.lcd_density",
        
        # Wi-Fi / BT / Hardware configs
        "ro.boot.hardware", "ro.boot.selinux",
        
        # Fingerprint / Biometrics
        "ro.hardware.fingerprint",
        
        # Graphics & Perf
        "ro.hardware.egl", "ro.hardware.gralloc", "ro.hardware.vulkan",
        "ro.opengles.version",
        
        # Audio / Bluetooth HAL
        "ro.bluetooth.a2dp_offload.supported", "persist.bluetooth.a2dp_offload.disabled",
        
        # RIL / Telephony (Target specific bands/modem config)
        "rild.libpath", "ril.subscription.types", "telephony.lteOnGsmDevice"
    ]
    
    # Start with all Source props (OS features, MIUI/HyperOS modifications)
    merged_props.update(source_props)
    
    # Overwrite with Target's essential hardware props
    for key in target_override_keys:
        # Match base keys and also sub-device keys (e.g. ro.product.system.model, ro.product.vendor.model, etc)
        for t_key, t_val in target_props.items():
            if t_key == key or t_key.endswith("." + key.split("ro.product.")[-1]) or t_key.endswith("." + key.split("ro.")[-1]):
                merged_props[t_key] = t_val
    
    # Ensure standard Android build identifiers are kept coherent
    # Typically, we want system/product/system_ext versions to match the OS version we are porting (Source),
    # but the fingerprint, device name, and device description should match target for compatibility.
    for k, v in target_props.items():
        if "fingerprint" in k:
            merged_props[k] = v
        # Keep base hardware properties
        if k.startswith("ro.boot.") or k.startswith("ro.mediatek.") or k.startswith("ro.hardware."):
            merged_props[k] = v

    # Write merged properties to output file
    os.makedirs(os.path.dirname(output_file), exist_ok=True)
    with open(output_file, 'w', encoding='utf-8') as f:
        f.write("# Merged build.prop by HyperOS porting tool\n")
        f.write("# Base Hardware Props + Port OS Features\n\n")
        for key in sorted(merged_props.keys()):
            f.write(f"{key}={merged_props[key]}\n")
            
    print(f"[build_prop_merger] Merged {len(merged_props)} properties successfully.")

if __name__ == "__main__":
    if len(sys.argv) < 4:
        print("Usage: build_prop_merger.py <target_build.prop> <source_build.prop> <output_build.prop>")
        sys.exit(1)
    merge_props(sys.argv[1], sys.argv[2], sys.argv[3])
