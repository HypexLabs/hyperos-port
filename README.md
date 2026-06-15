# HyperOS ROM Porting Automation System

An automated CI/CD ROM porting workflow designed to run entirely inside **GitHub Actions** (x86_64 Linux). 

This project draws inspiration from **Unpacker Kitchen for Android (UKA)**, translating its on-device ARM shell routines into a high-performance, containerized pipeline optimized for cloud-based building.

---

## 📂 Project Structure

```
.
├── .github/
│   └── workflows/
│       └── port_hyperos.yml     # GitHub Actions workflow configuration
├── scripts/
│   ├── config.sh                # Shared paths, partitions, and logging
│   ├── setup_tools.sh           # Installs required x86_64 toolchains (payload-dumper, erofs-utils, etc.)
│   ├── extract.sh               # Functions to extract payload.bin, super.img, EROFS/EXT4 images
│   ├── port.sh                  # Assembly logic & hardware compatibility patches
│   ├── repack.sh                # Repacking directories to EROFS/EXT4, re-compiling super.img via lpmake
│   ├── build_prop_merger.py     # Intelligent Python script to merge target hardware & source OS features
│   ├── fix_contexts.sh          # SELinux file_contexts patching
│   └── port_hyperos.sh          # Main orchestrator script
└── README.md                    # Documentation
```

---

## ⚙️ How It Works

```mermaid
graph TD
    A[Trigger Workflow] --> B[Install Tools & Dependencies]
    B --> C[Download Source & Target ROMs]
    C --> D[Extract Firmware & Unpack super.img]
    D --> E[Unpack EROFS & EXT4 Images]
    E --> F[Assemble Port Workdir]
    F --> G[Patch Compatibility, build.prop & SELinux]
    G --> H[Repack Partition Images]
    H --> I[Rebuild super.img with lpmake]
    I --> J[Generate Disabled vbmeta.img]
    J --> K[Pack Flashable recovery ZIP]
    K --> L[Upload Artifacts to GitHub]
```

---

## 🚀 How to Use (GitHub Actions)

1. **Fork or Push** this codebase to a private/public repository on GitHub.
2. Navigate to the **Actions** tab in your repository.
3. Select the **HyperOS ROM Porting CI** workflow in the sidebar.
4. Click **Run workflow** and fill out the inputs:

### Inputs Configuration

| Input Parameter | Description | Example Value |
|---|---|---|
| **`source_rom_url`** | Direct download link of the Source HyperOS ZIP (the ROM you want to port FROM). | `https://ota.os.miui.com/...zip` |
| **`target_rom_url`** | Direct download link of the Target Base HyperOS/MIUI ZIP (the ROM you want to port TO). | `https://bigota.d.miui.com/...zip` |
| **`codename`** | Codename of your target device. | `marble` (Redmi Note 12 Turbo) |
| **`rom_type`** | Packaging type of the source/target ROMs. | `payload` (standard recovery OTA zip) |
| **`output_type`** | Preferred format of the compiled output. | `flashable_zip` or raw `images` |

5. Click **Run workflow**. Once completed, the flashable ROM zip will be available for download in the workflow run **Artifacts** section.

---

## 🛠️ Key Porting Features Included

- **Virtual A/B & Dynamic Partition Support**: Rebuilds correct `super.img` boundaries utilizing actual metadata sizes parsed directly from the target base image via `lpdump` & `lpmake`.
- **Flexible Filesystem Support**: Autodetects EROFS and EXT4 formats and repacks accordingly using `mkfs.erofs` and `e2fsdroid`.
- **Smart build.prop Merger**: Evaluates base properties to preserve hardware configuration (audio configurations, screen density, Wi-Fi/BT, telephony, fingerprints, and drivers) while copying over HyperOS OS optimization keys from the source build.
- **SELinux Security Alignments**: Copies and merges appropriate file_contexts for the system, product, and vendor domains to avoid bootloops caused by policy violations.
- **Device-specific XML Overlays**: Merges display notch metrics, rounded corners, and notch parameters into the ported system resources.
- **VNDK HAL Library Compatibility**: Checks for missing platform libraries and copies them dynamically from target system to the ported build to prevent vendor-daemon boot crashes.

---

## ⚠️ Requirements & Limitations

- **Storage**: Standard GitHub runners possess limited storage capacity. This workflow implements aggressive storage cleanups (removing Android SDKs, .NET SDKs, etc.) to free up over 35GB of disk space before executing.
- **Architecture**: The compiled toolchain runs natively on `x86_64` Ubuntu runners.
- **Verification**: Outputs include a generated `vbmeta.img` with disabled verification (flag `--flags 2`) to ensure compatibility with custom bootloaders.

---

## 🤝 Credits & Reference
Inspired by the **Unpacker Kitchen for Android (UKA)** project. Special thanks to `kory-vadim` and translation contributors for mapping out the critical Android layout structures.
