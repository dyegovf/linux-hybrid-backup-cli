#!/bin/bash

MEDIA_ROOT="/media/$USER"
LOCAL_SSD_ROOT="$HOME/Downloads"
DATE_STR=$(date +%Y%m%d)
TEMP_REMOTE="temp_mobile_wifi"

echo "=== MOBILE WI-FI BACKUP (FTP) ==="
echo "1. Open 'Material Files' on your phone -> Menu -> FTP Server -> Start."
echo "   (Tip: Change 'Root directory' in FTP settings to switch between Internal Storage and SD Card)."
echo ""
read -p "Enter the FTP URL shown on phone (e.g., ftp://192.168.1.15:2121): " FTP_URL

CLEAN_URL="${FTP_URL#ftp://}"
CLEAN_URL="${CLEAN_URL%/}"

EMBEDDED_USER=""
if [[ "$CLEAN_URL" == *"@"* ]]; then
    EMBEDDED_USER="${CLEAN_URL%%@*}"
    CLEAN_URL="${CLEAN_URL#*@}"
fi

FTP_HOST="${CLEAN_URL%%:*}"
FTP_PORT="${CLEAN_URL#*:}"
[ "$FTP_PORT" == "$FTP_HOST" ] && FTP_PORT="2121"

if [ -z "$FTP_HOST" ]; then
    echo "[ERROR] Invalid IP address."
    exit 1
fi

if [ -n "$EMBEDDED_USER" ]; then
    read -p "FTP Username (press ENTER for '$EMBEDDED_USER'): " FTP_USER
    FTP_USER=${FTP_USER:-$EMBEDDED_USER}
else
    read -p "FTP Username (press ENTER if anonymous/empty): " FTP_USER
fi

if [ -n "$FTP_USER" ]; then
    read -s -p "FTP Password: " FTP_PASS
    echo ""
else
    FTP_USER="anonymous"
    FTP_PASS="anonymous"
fi

rclone config delete "$TEMP_REMOTE" >/dev/null 2>&1
rclone config create "$TEMP_REMOTE" ftp host="$FTP_HOST" port="$FTP_PORT" user="$FTP_USER" pass="$(rclone obscure "$FTP_PASS")" >/dev/null
trap 'rclone config delete "$TEMP_REMOTE" >/dev/null 2>&1' EXIT

echo ""
echo "Connecting to $FTP_HOST:$FTP_PORT..."
mapfile -t WIFI_FOLDERS < <(rclone lsd "$TEMP_REMOTE:" 2>/dev/null | awk '{for(i=5;i<=NF;i++) printf $i (i==NF?"\n":" ")}' | grep -v '^\.' | sort)

if [ ${#WIFI_FOLDERS[@]} -eq 0 ]; then
    echo "[ERROR] Could not connect or list folders at $FTP_HOST:$FTP_PORT."
    exit 1
fi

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

mapfile -t KNOWN_DEVICES < <(find "$TARGET_MOUNT/bkp_mobile" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" 2>/dev/null | sort)

echo ""
if [ ${#KNOWN_DEVICES[@]} -gt 0 ]; then
    echo "Known mobile devices in destination:"
    for i in "${!KNOWN_DEVICES[@]}"; do
        printf "  %d) %s\n" "$((i+1))" "${KNOWN_DEVICES[$i]}"
    done
    echo "  N) Register new device name"
    echo ""
    read -p "Select device [1-${#KNOWN_DEVICES[@]} or N] (or ENTER for 1): " DEV_CHOICE
    DEV_CHOICE=${DEV_CHOICE:-1}

    if [[ "${DEV_CHOICE,,}" == "n" ]]; then
        read -p "Enter new device name [Brand_OS_Model]: " RAW_DEV_NAME
        DEVICE_NAME=$(echo "$RAW_DEV_NAME" | sed -E 's/[^a-zA-Z0-9_-]+/_/g')
    else
        DEV_IDX=$((DEV_CHOICE-1))
        DEVICE_NAME="${KNOWN_DEVICES[$DEV_IDX]}"
    fi
else
    read -p "Enter device name [Brand_OS_Model] (e.g., Samsung_Android_A71_de_Lolita): " RAW_DEV_NAME
    DEVICE_NAME=$(echo "$RAW_DEV_NAME" | sed -E 's/[^a-zA-Z0-9_-]+/_/g')
fi

[ -z "$DEVICE_NAME" ] && { echo "[ERROR] Invalid device name."; exit 1; }

DEVICE_ROOT="$TARGET_MOUNT/bkp_mobile/$DEVICE_NAME"
mapfile -t KNOWN_VOLUMES < <(find "$DEVICE_ROOT" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" 2>/dev/null | sort)

echo ""
if [ ${#KNOWN_VOLUMES[@]} -gt 0 ]; then
    echo "Known storage volumes for $DEVICE_NAME:"
    for i in "${!KNOWN_VOLUMES[@]}"; do
        printf "  %d) %s\n" "$((i+1))" "${KNOWN_VOLUMES[$i]}"
    done
    echo "  N) Register new storage volume (e.g., RVF1)"
    echo ""
    read -p "Select storage volume [1-${#KNOWN_VOLUMES[@]} or N] (or ENTER for 1): " VOL_CHOICE
    VOL_CHOICE=${VOL_CHOICE:-1}

    if [[ "${VOL_CHOICE,,}" == "n" ]]; then
        read -p "Enter exact storage volume name (e.g., Armazenamento_interno or RVF1): " RAW_VOL_NAME
        SAFE_VOL_NAME=$(echo "$RAW_VOL_NAME" | sed -E 's/[^a-zA-Z0-9_-]+/_/g; s/^_+|_+$//g')
    else
        VOL_IDX=$((VOL_CHOICE-1))
        SAFE_VOL_NAME="${KNOWN_VOLUMES[$VOL_IDX]}"
    fi
else
    read -p "Enter exact storage volume name (e.g., Armazenamento_interno or RVF1): " RAW_VOL_NAME
    SAFE_VOL_NAME=$(echo "$RAW_VOL_NAME" | sed -E 's/[^a-zA-Z0-9_-]+/_/g; s/^_+|_+$//g')
fi

[ -z "$SAFE_VOL_NAME" ] && { echo "[ERROR] Invalid storage volume name."; exit 1; }

BASE_DIR="$DEVICE_ROOT/$SAFE_VOL_NAME"
LOG_FILE="$BASE_DIR/logs/backup_wifi_${DATE_STR}.log"
PROFILE_FILE="$BASE_DIR/.last_folders"

mkdir -p "$BASE_DIR/full" "$BASE_DIR/incremental" "$BASE_DIR/logs"

LATEST_FULL=$(ls -1dt "$BASE_DIR/full/"*/ 2>/dev/null | head -n 1)

echo ""
echo "Device  : $DEVICE_NAME (Wi-Fi)"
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
echo "Folders available via Wi-Fi ($SAFE_VOL_NAME):"
for i in "${!WIFI_FOLDERS[@]}"; do
    printf "  %d) %s\n" "$((i+1))" "${WIFI_FOLDERS[$i]}"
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

CHOSEN_FOLDERS=()
if [ -z "$SELECTION" ] && [ ${#SAVED_FOLDERS[@]} -gt 0 ]; then
    CHOSEN_FOLDERS=("${SAVED_FOLDERS[@]}")
elif [ -n "$SELECTION" ]; then
    for NUM in $SELECTION; do
        IDX=$((NUM-1))
        if [ -n "${WIFI_FOLDERS[$IDX]}" ]; then
            CHOSEN_FOLDERS+=("${WIFI_FOLDERS[$IDX]}")
        else
            echo "[WARNING] Invalid number ignored: $NUM"
        fi
    done
    if [ ${#CHOSEN_FOLDERS[@]} -gt 0 ]; then
        printf "%s\n" "${CHOSEN_FOLDERS[@]}" > "$PROFILE_FILE"
    fi
fi

[ ${#CHOSEN_FOLDERS[@]} -eq 0 ] && { echo "[ERROR] No valid folders selected."; exit 1; }

mkdir -p "$DEST"

echo ""
echo "=== Base Full Ref: ${BASE_REF:-N/A (Full Run)} ===" >> "$LOG_FILE"
[ -n "${BASE_REF:-}" ] && echo "$BASE_REF" > "$DEST/.base_full"
echo "=== Wi-Fi Mobile Backup Started: $(date) ===" | tee -a "$LOG_FILE"
echo "Device: $DEVICE_NAME | Storage: $SAFE_VOL_NAME | Host: $FTP_HOST:$FTP_PORT | Dest: $DEST" >> "$LOG_FILE"

for FOLDER in "${CHOSEN_FOLDERS[@]}"; do
    echo ">>> Syncing [$FOLDER] from $SAFE_VOL_NAME over Wi-Fi..." | tee -a "$LOG_FILE"
    rclone copy "$TEMP_REMOTE:/$FOLDER" "$DEST/$FOLDER" \
        "${COMPARE_OPT[@]}" \
        --size-only --transfers=4 --ftp-concurrency=4 \
        --exclude=".thumbnails/**" --exclude=".trashed*" --exclude=".Trash*/**" \
        --exclude=".cache/**" --exclude=".Statuses/**" \
        --progress --stats-one-line --stats 1s
    echo "    [OK] $FOLDER finished." | tee -a "$LOG_FILE"
done

if [ "$MODE" == "3" ]; then
    echo ">>> Auditing modified files (read-only)..." | tee -a "$LOG_FILE"
    for F in "${CHOSEN_FOLDERS[@]}"; do rclone check "$TEMP_REMOTE:/$F" "$DEST/$F" --size-only --one-way --exclude=".thumbnails/**" --exclude=".trashed*" --exclude=".Trash*/**" --exclude=".cache/**" --exclude=".Statuses/**" 2>&1 | grep "ERROR :" | sed "s/^/    [MODIFIED] /" | tee -a "$LOG_FILE"; done
fi
echo "=== Wi-Fi Mobile Backup Finished: $(date) ===" | tee -a "$LOG_FILE"
echo ""
echo "=================================================="
echo "[OK] BACKUP COMPLETED SUCCESSFULLY"
echo "  Mode      : $MODE_LABEL"
echo "  Target    : $DEST"
echo "  Audit Log : $LOG_FILE"
echo "=================================================="
