# Linux Hybrid Backup Suite (CLI)

A modular, interactive Bash backup suite for Linux designed to manage **Full**, **Incremental**, and **Read-Only Audit** snapshots across **local workstations** and **mobile devices (USB & Wi-Fi)**.

Built with native Linux utilities (`rsync`, `rclone`, `gvfs`, `gio`, `lsusb`), this toolset enforces snapshot immutability, prevents storage exhaustion before transferring data, and automatically organizes backups by hardware identity.

---

## Key Features

- **Immutable Backup Strategy.**
  - **Incremental (`--compare-dest`).** Saves only new or modified files into dated folders (`YYYYMMDD`) by referencing the latest `full/` snapshot without altering historical data.
  - **Full Snapshots.** Creates standalone, complete point-in-time backups.
  - **Verify / Resume Full (`--ignore-existing`).** Resumes interrupted backups by filling in missing files without overwriting existing ones, followed by a read-only audit (`--itemize-changes` / `rclone check`) that flags modified files in logs.
- **Dynamic Hardware & Volume Detection.**
  - Automatically identifies workstation vendor, OS, and model via `/sys/class/dmi/id/`.
  - Detects connected Android (`MTP`) and iOS (`AFC`) devices via GVFS/USB, separating internal storage from external SD cards.
- **Multi-Protocol Mobile Sync.**
  - **USB Mode.** High-speed local transfer over MTP/AFC.
  - **Wi-Fi Mode.** Wireless sync via ephemeral `rclone` FTP sessions (with automatic credential cleanup via `trap`).
- **Pre-Flight Space Verification.** Calculates exact transfer size (`--dry-run --stats`) and verifies target drive capacity (`df -B1`) with a **5% safety buffer** before copying a single byte.
- **Interactive CLI & State Persistence.**
  - Live drive/device refresh (`R`) without restarting the script.
  - Remembers per-device folder selections via hidden `.last_folders` profiles.
  - Excludes development build artifacts (`node_modules`, `.venv`, `__pycache__`, `dist`) and mobile cache/trash directories automatically.

---

## Directory Hierarchy

All scripts follow a standardized, collision-free hierarchy across external drives and local SSDs:

```text
<TARGET_MOUNT>/
├── bkp_ubuntu/
│   └── <Brand>_<OS>_<Model>/              # e.g., Dell_Ubuntu_Inspiron-15-3520
│       ├── .last_folders                  # Saved folder selection profile
│       ├── full/
│       │   └── 20261217/
│       ├── incremental/
│       │   └── 20261219/
│       └── logs/
│           └── backup_20261219.log
│
└── bkp_mobile/
    └── <Brand>_<OS>_<Model>/              # e.g., Samsung_Android_A71
        └── <Storage_Volume>/              # e.g., Internal_Storage or SD_Card
            ├── .last_folders
            ├── full/
            │   └── 20261218/
            ├── incremental/
            │   └── 20261220/
            └── logs/
                └── backup_wifi_20261220.log
```

---

## Architecture & Scripts

| Script | Alias | Purpose | Protocol / Engine |
| :--- | :--- | :--- | :--- |
| `routine_backup.sh` | `bkpdefault` | Workstation `/home` backup to external USB/HDD drives | `rsync` |
| `mobile_backup.sh` | `bkpmobile` | Mobile device backup (Entry point + USB MTP/AFC mode) | `gvfs` + `rsync` |
| `mobile_wifi_backup.sh` | *(called by `bkpmobile`)* | Wireless mobile backup via local FTP server (e.g., Material Files) | `rclone` (FTP) |

---

## Prerequisites

Install the required dependencies on Debian/Ubuntu-based distributions:

```bash
sudo apt update
sudo apt install -y rsync rclone gvfs-backends libimobiledevice-utils usbutils coreutils
```

---

## Installation & Setup

1. **Clone the repository.**
   ```bash
   git clone https://github.com ~/scripts
   chmod +x ~/scripts/*.sh
   ```

2. **Configure convenient shell aliases** in `~/.bashrc`:
   ```bash
   echo 'alias bkpdefault="\$HOME/scripts/routine_backup.sh"' >> ~/.bashrc
   echo 'alias bkpmobile="\$HOME/scripts/mobile_backup.sh"' >> ~/.bashrc
   source ~/.bashrc
   ```

---

## Usage Examples

### Workstation Backup
```bash
bkpdefault
```
1. Select the target external drive (or press `R` to refresh newly plugged drives).
2. Choose `1) Incremental`, `2) Full`, or `3) Verify / Resume Full`.
3. Press `ENTER` to use your saved folder profile (`Documents`, `Downloads`, `scripts`) or enter custom folder numbers.

### Mobile Backup (USB or Wi-Fi)
```bash
bkpmobile
```
1. Choose **`1) USB Cable`** (plug in device and enable *File Transfer / MTP*) or **`2) Wi-Fi`** (start the FTP server in *Material Files* on Android).
2. Select destination (Local SSD or External Drive), device profile, and storage volume.
3. Choose backup mode and confirm folder selection.

---

## License

This project is open-source and available under the [ISC License](LICENSE).

