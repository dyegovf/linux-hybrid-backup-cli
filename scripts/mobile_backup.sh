#!/bin/bash

echo "=== MOBILE DEVICE BACKUP ==="
echo "1) USB Cable (MTP / AFC)"
echo "2) Wi-Fi     (FTP via Material Files)"
read -p "Choose connection method [1/2]: " CONN_METHOD

if [ "$CONN_METHOD" == "2" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    exec "$SCRIPT_DIR/mobile_wifi_backup.sh"
elif [ "$CONN_METHOD" != "1" ]; then
    echo "[ERROR] Invalid option."
    exit 1
fi

GVFS_DIR="/run/user/$(id -u)/gvfs"
MEDIA_ROOT="/media/$USER"
LOCAL_SSD_ROOT="$HOME/Downloads"
DATE_STR=$(date +%Y%m%d)

get_device_name() {
    local mount_path="$1"
    local raw_name
    raw_name=$(basename "$mount_path")

    local os_type="Android"
    [[ "$raw_name" == afc:* ]] && os_type="iOS"

    local raw_brand
    raw_brand=$(echo "$raw_name" | sed -E 's/^(mtp|afc):host=//' | cut -d'_' -f1)
    local brand="${raw_brand,,}"
    brand="${brand^}"

    local model
    model=$(gio info "$mount_path" 2>/dev/null | awk -F': ' '/standard::display-name:/ {print $2}')

    if [ -z "$model" ] || [[ "${model,,}" == *"android"* ]] || [[ "$model" == mtp:* ]]; then
        model=$(lsusb -v 2>/dev/null | awk -v b="$raw_brand" 'BEGIN{IGNORECASE=1} $0 ~ b && /iProduct/ {print $3; exit}')
    fi

    model=$(echo "$model" | sed -E "s/^${raw_brand}[ _-]*//I; s/^Android[ _-]*//I; s/[^a-zA-Z0-9-]+/_/g; s/^_+|_+$//g")

    if [ -n "$model" ] && [ "${model,,}" != "${brand,,}" ]; then
        echo "${brand}_${os_type}_${model}"
    else
        echo "${brand}_${os_type}"
    fi
}

while true; do
    mapfile -t MOBILES < <(find "$GVFS_DIR" -maxdepth 1 -mindepth 1 -type d \( -name "mtp:*" -o -name "afc:*" \) 2>/dev/null)

    echo ""
    if [ ${#MOBILES[@]} -eq 0 ]; then
        echo "[WARNING] No mobile device detected via USB."
        echo "1. Plug in your phone via USB."
        echo "2. Unlock the phone screen and select 'File Transfer (MTP)'."
        read -p "Press [R] to Refresh (or Q to Quit): " MOB_CHOICE
        [[ "${MOB_CHOICE,,}" == "q" ]] && exit 0
        continue
    fi

    echo "Detected mobile devices:"
    for i in "${!MOBILES[@]}"; do
        CLEAN_NAME=$(get_device_name "${MOBILES[$i]}")
        printf "  %d) %s\n" "$((i+1))" "$CLEAN_NAME"
    done
    echo "  R) Refresh devices"

    echo ""
    read -p "Select source phone [1-${#MOBILES[@]} or R] (or ENTER for 1): " MOB_CHOICE
    MOB_CHOICE=${MOB_CHOICE:-1}
    [[ "${MOB_CHOICE,,}" == "r" ]] && continue

    MOB_IDX=$((MOB_CHOICE-1))
    if [ -n "${MOBILES[$MOB_IDX]}" ]; then
        PHONE_MOUNT="${MOBILES[$MOB_IDX]}"
        DEVICE_NAME=$(get_device_name "$PHONE_MOUNT")
        break
    else
        echo "[ERROR] Invalid device selection. Try again."
    fi
done

mapfile -t VOLUMES < <(find "$PHONE_MOUNT" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort)

if [ ${#VOLUMES[@]} -eq 0 ]; then
    echo "[ERROR] No storage volumes found. Make sure the phone screen is unlocked."
    exit 1
elif [ ${#VOLUMES[@]} -eq 1 ]; then
    STORAGE_ROOT="${VOLUMES[0]}"
    RAW_VOL_NAME=$(basename "$STORAGE_ROOT")
else
    echo ""
    echo "Storage volumes found on $DEVICE_NAME:"
    for i in "${!VOLUMES[@]}"; do
        printf "  %d) %s\n" "$((i+1))" "$(basename "${VOLUMES[$i]}")"
    done
    echo ""
    read -p "Select storage volume to browse [1-${#VOLUMES[@]}] (or ENTER for 1): " VOL_CHOICE
    VOL_CHOICE=${VOL_CHOICE:-1}
    VOL_IDX=$((VOL_CHOICE-1))
    if [ -z "${VOLUMES[$VOL_IDX]}" ]; then
        echo "[ERROR] Invalid volume selection."
        exit 1
    fi
    STORAGE_ROOT="${VOLUMES[$VOL_IDX]}"
    RAW_VOL_NAME=$(basename "$STORAGE_ROOT")
fi

SAFE_VOL_NAME=$(echo "$RAW_VOL_NAME" | sed -E 's/[^a-zA-Z0-9_-]+/_/g; s/^_+|_+$//g')

while true; do
    TARGETS=("$LOCAL_SSD_ROOT")
    mapfile -t EXT_DRIVES < <(find "$MEDIA_ROOT" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort)
    TARGETS+=("${EXT_DRIVES[@]}")

    echo ""
    echo "Available target destinations:"
    for i in "${!TARGETS[@]}"; do
        if [ "${TARGETS[$i]}" == "$LOCAL_SSD_ROOT" ]; then
            LABEL="Notebook SSD ($LOCAL_SSD_ROOT)"
        else
            LABEL="External Drive ($(basename "${TARGETS[$i]}"))"
        fi
        AVAIL_SPACE=$(df -h "${TARGETS[$i]}" | awk 'NR==2 {print $4}')
        printf "  %d) %s (Free: %s)\n" "$((i+1))" "$LABEL" "$AVAIL_SPACE"
    done
    echo "  R) Refresh drives"

    echo ""
    read -p "Select target destination [1-${#TARGETS[@]} or R] (or ENTER for 1): " DRIVE_CHOICE
    DRIVE_CHOICE=${DRIVE_CHOICE:-1}
    [[ "${DRIVE_CHOICE,,}" == "r" ]] && continue

    DRIVE_IDX=$((DRIVE_CHOICE-1))
    if [ -n "${TARGETS[$DRIVE_IDX]}" ]; then
        TARGET_MOUNT="${TARGETS[$DRIVE_IDX]}"
        break
    else
        echo "[ERROR] Invalid selection. Try again."
    fi
done

BASE_DIR="$TARGET_MOUNT/bkp_mobile/$DEVICE_NAME/$SAFE_VOL_NAME"
LOG_FILE="$BASE_DIR/logs/backup_${DATE_STR}.log"
PROFILE_FILE="$BASE_DIR/.last_folders"

mkdir -p "$BASE_DIR/full" "$BASE_DIR/incremental" "$BASE_DIR/logs"

LATEST_FULL=$(ls -1dt "$BASE_DIR/full/"*/ 2>/dev/null | head -n 1)

echo ""
echo "Device  : $DEVICE_NAME"
echo "Storage : $SAFE_VOL_NAME"
echo "Target  : $BASE_DIR"
echo "1) Incremental           (Creates incremental/$DATE_STR with only new/modified files since last Full)"
echo "2) Full (New)            (Creates complete snapshot in full/$DATE_STR)"
if [ -n "$LATEST_FULL" ]; then
    echo "3) Verify / Resume Full  (Audits & completes missing files inside $(basename "$LATEST_FULL"))"
fi
read -p "Choose mode [1/2/3]: " MODE

if [ "$MODE" == "1" ]; then
    if [ -z "$LATEST_FULL" ]; then
        echo "[INFO] No Full backup found for $SAFE_VOL_NAME. Running initial Full..."
        DEST="$BASE_DIR/full/$DATE_STR"
        COMPARE_OPT=()
        MODE_LABEL="Full (Initial)"
    else
        DEST="$BASE_DIR/incremental/$DATE_STR"
        COMPARE_OPT=("--compare-dest=$LATEST_FULL")
        BASE_REF="$(basename "$LATEST_FULL")"
        MODE_LABEL="Incremental (Base Full: $BASE_REF)"
    fi
elif [ "$MODE" == "2" ]; then
    DEST="$BASE_DIR/full/$DATE_STR"
    COMPARE_OPT=()
    MODE_LABEL="Full (New)"
elif [ "$MODE" == "3" ] && [ -n "$LATEST_FULL" ]; then
    DEST="${LATEST_FULL%/}"
    COMPARE_OPT=("--ignore-existing")
    MODE_LABEL="Verify / Resume Full ($(basename "$LATEST_FULL"))"
else
    echo "Invalid mode."
    exit 1
fi

echo ""
echo "Scanning folders inside [$RAW_VOL_NAME]..."
mapfile -t PHONE_FOLDERS < <(find "$STORAGE_ROOT" -maxdepth 1 -mindepth 1 -type d ! -name ".*" -printf "%f\n" 2>/dev/null | sort)

if [ ${#PHONE_FOLDERS[@]} -eq 0 ]; then
    echo "[ERROR] Could not read folders inside $RAW_VOL_NAME. Make sure the screen is unlocked."
    exit 1
fi

for i in "${!PHONE_FOLDERS[@]}"; do
    printf "  %d) %s\n" "$((i+1))" "${PHONE_FOLDERS[$i]}"
done

echo ""
SAVED_FOLDERS=()
if [ -f "$PROFILE_FILE" ]; then
    mapfile -t SAVED_FOLDERS < "$PROFILE_FILE"
    echo "Enter folder numbers separated by space (e.g., 5 7 8 9)"
    read -p "Or press ENTER for last saved [${SAVED_FOLDERS[*]}]: " SELECTION
else
    read -p "Enter folder numbers separated by space (e.g., 5 7 8 9): " SELECTION
fi

CHOSEN_NAMES=()
SELECTED_PATHS=()
if [ -z "$SELECTION" ] && [ ${#SAVED_FOLDERS[@]} -gt 0 ]; then
    for FOLDER in "${SAVED_FOLDERS[@]}"; do
        if [ -d "$STORAGE_ROOT/$FOLDER" ]; then
            CHOSEN_NAMES+=("$FOLDER")
            SELECTED_PATHS+=("$STORAGE_ROOT/$FOLDER")
        fi
    done
elif [ -n "$SELECTION" ]; then
    for NUM in $SELECTION; do
        IDX=$((NUM-1))
        FOLDER="${PHONE_FOLDERS[$IDX]}"
        if [ -n "$FOLDER" ] && [ -d "$STORAGE_ROOT/$FOLDER" ]; then
            CHOSEN_NAMES+=("$FOLDER")
            SELECTED_PATHS+=("$STORAGE_ROOT/$FOLDER")
        else
            echo "[WARNING] Invalid number ignored: $NUM"
        fi
    done
    if [ ${#CHOSEN_NAMES[@]} -gt 0 ]; then
        printf "%s\n" "${CHOSEN_NAMES[@]}" > "$PROFILE_FILE"
    fi
fi

[ ${#SELECTED_PATHS[@]} -eq 0 ] && { echo "[ERROR] No valid folders selected. Exiting."; exit 1; }

RSYNC_EXCLUDES=(
    --exclude=.thumbnails/
    --exclude=.trashed*
    --exclude=.Trash*
    --exclude=.cache/
    --exclude=.Statuses/
    --exclude=cache/
)

echo ""
echo "Calculating required space on $DEVICE_NAME ($SAFE_VOL_NAME)..."
NEEDED_BYTES=0
for SRC_PATH in "${SELECTED_PATHS[@]}"; do
    DIR_BYTES=$(rsync -rltD --size-only --dry-run --stats "${RSYNC_EXCLUDES[@]}" "${COMPARE_OPT[@]}" "$SRC_PATH" "$DEST/" 2>/dev/null | awk '/Total transferred file size:/ {gsub(/[,.]/,"",$5); print $5}')
    NEEDED_BYTES=$((NEEDED_BYTES + ${DIR_BYTES:-0}))
done

AVAIL_BYTES=$(df -B1 "$TARGET_MOUNT" | awk 'NR==2 {print $4}')
SAFE_NEEDED=$((NEEDED_BYTES + NEEDED_BYTES / 20))

NEEDED_HR=$(numfmt --to=iec-i --suffix=B "$NEEDED_BYTES" 2>/dev/null || echo "${NEEDED_BYTES} B")
AVAIL_HR=$(numfmt --to=iec-i --suffix=B "$AVAIL_BYTES" 2>/dev/null || echo "${AVAIL_BYTES} B")

if [ "$SAFE_NEEDED" -ge "$AVAIL_BYTES" ]; then
    echo "[ERROR] Not enough free space on $(basename "$TARGET_MOUNT")!"
    echo "        Required (+5% margin): $NEEDED_HR | Available: $AVAIL_HR"
    exit 1
else
    echo "[OK] Space check passed (Required: $NEEDED_HR | Available: $AVAIL_HR)"
fi

mkdir -p "$DEST"

RSYNC_MOBILE_OPTS=(
    -rltD
    --size-only
    --inplace
    --info=progress2
    --no-inc-recursive
    "${RSYNC_EXCLUDES[@]}"
)

echo ""
echo "=== Base Full Ref: ${BASE_REF:-N/A (Full Run)} ===" >> "$LOG_FILE"
[ -n "${BASE_REF:-}" ] && echo "$BASE_REF" > "$DEST/.base_full"
echo "=== Mobile Backup Started: $(date) ===" | tee -a "$LOG_FILE"
echo "Device: $DEVICE_NAME | Volume: $SAFE_VOL_NAME | Needed: $NEEDED_HR | Free: $AVAIL_HR" >> "$LOG_FILE"

for SRC_PATH in "${SELECTED_PATHS[@]}"; do
    FOLDER=$(basename "$SRC_PATH")
    echo ">>> Syncing [$FOLDER] from $SAFE_VOL_NAME..." | tee -a "$LOG_FILE"
    rsync "${RSYNC_MOBILE_OPTS[@]}" --log-file="$LOG_FILE" "${COMPARE_OPT[@]}" "$SRC_PATH" "$DEST/" 2>>"$LOG_FILE"
    echo "    [OK] $FOLDER finished." | tee -a "$LOG_FILE"
done

if [ "$MODE" == "3" ]; then
    echo ">>> Auditing modified files (read-only)..." | tee -a "$LOG_FILE"
    for P in "${SELECTED_PATHS[@]}"; do rsync -rltD --size-only --dry-run --itemize-changes "${RSYNC_EXCLUDES[@]}" "$P" "$DEST/" | grep "^>f" | sed "s/^/    [MODIFIED] /" | tee -a "$LOG_FILE"; done
fi
echo "=== Mobile Backup Finished: $(date) ===" | tee -a "$LOG_FILE"
echo ""
echo "=================================================="
echo "[OK] BACKUP COMPLETED SUCCESSFULLY"
echo "  Mode      : $MODE_LABEL"
echo "  Target    : $DEST"
echo "  Audit Log : $LOG_FILE"
echo "=================================================="
