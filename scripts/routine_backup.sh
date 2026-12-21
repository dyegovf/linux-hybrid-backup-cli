#!/bin/bash

MEDIA_ROOT="/media/$USER"
HOME_DIR="$HOME"
DATE_STR=$(date +%Y%m%d)

get_pc_name() {
    local raw_vendor
    raw_vendor=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null | awk '{print $1}')
    [ -z "$raw_vendor" ] && raw_vendor="PC"
    local brand="${raw_vendor,,}"
    brand="${brand^}"

    local os_name
    os_name=$(grep -E '^NAME=' /etc/os-release 2>/dev/null | cut -d'"' -f2 | awk '{print $1}')
    [ -z "$os_name" ] && os_name="Linux"

    local raw_model
    raw_model=$(cat /sys/class/dmi/id/product_name 2>/dev/null)
    [ -z "$raw_model" ] && raw_model=$(hostname)

    local model
    model=$(echo "$raw_model" | sed -E "s/^${raw_vendor}[ _-]*//I; s/[^a-zA-Z0-9-]+/-/g; s/^-+|-+$//g")

    if [ -n "$model" ]; then
        echo "${brand}_${os_name}_${model}"
    else
        echo "${brand}_${os_name}_$(hostname)"
    fi
}

PC_NAME=$(get_pc_name)

while true; do
    mapfile -t DRIVES < <(find "$MEDIA_ROOT" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort)

    echo ""
    echo "=== ROUTINE BACKUP ($PC_NAME) ==="
    if [ ${#DRIVES[@]} -eq 0 ]; then
        echo "[WARNING] No external drives or USB sticks detected in $MEDIA_ROOT."
        read -p "Plug in a drive and press [R] to Refresh (or Q to Quit): " DRIVE_CHOICE
        [[ "${DRIVE_CHOICE,,}" == "q" ]] && exit 0
        continue
    fi

    echo "Detected external drives:"
    for i in "${!DRIVES[@]}"; do
        DRIVE_NAME=$(basename "${DRIVES[$i]}")
        AVAIL_SPACE=$(df -h "${DRIVES[$i]}" | awk 'NR==2 {print $4}')
        printf "  %d) %s (Free: %s)\n" "$((i+1))" "$DRIVE_NAME" "$AVAIL_SPACE"
    done
    echo "  R) Refresh drives"

    echo ""
    read -p "Select target drive [1-${#DRIVES[@]} or R] (or ENTER for 1): " DRIVE_CHOICE
    DRIVE_CHOICE=${DRIVE_CHOICE:-1}
    [[ "${DRIVE_CHOICE,,}" == "r" ]] && continue

    DRIVE_IDX=$((DRIVE_CHOICE-1))
    if [ -n "${DRIVES[$DRIVE_IDX]}" ]; then
        MOUNT_POINT="${DRIVES[$DRIVE_IDX]}"
        break
    else
        echo "[ERROR] Invalid drive selection. Try again."
    fi
done

BASE_DIR="$MOUNT_POINT/bkp_ubuntu/$PC_NAME"
LOG_FILE="$BASE_DIR/logs/backup_${DATE_STR}.log"
PROFILE_FILE="$BASE_DIR/.last_folders"

mkdir -p "$BASE_DIR/full" "$BASE_DIR/incremental" "$BASE_DIR/logs"

LATEST_FULL=$(ls -1dt "$BASE_DIR/full/"*/ 2>/dev/null | head -n 1)

echo ""
echo "Source PC : $PC_NAME"
echo "Target    : $(basename "$MOUNT_POINT")"
echo "1) Incremental           (Creates incremental/$DATE_STR with only new/modified files since last Full)"
echo "2) Full (New)            (Creates complete snapshot in full/$DATE_STR)"
if [ -n "$LATEST_FULL" ]; then
    echo "3) Verify / Resume Full  (Audits & completes missing files inside $(basename "$LATEST_FULL"))"
fi
read -p "Choose mode [1/2/3]: " CHOICE

echo ""
echo "Available folders in $HOME_DIR:"
mapfile -t ALL_FOLDERS < <(find "$HOME_DIR" -maxdepth 1 -mindepth 1 -type d ! -name ".*" -printf "%f\n" | sort)

for i in "${!ALL_FOLDERS[@]}"; do
    printf "  %d) %s\n" "$((i+1))" "${ALL_FOLDERS[$i]}"
done

echo ""
SAVED_FOLDERS=("Documents" "Downloads" "scripts")
[ -f "$PROFILE_FILE" ] && mapfile -t SAVED_FOLDERS < "$PROFILE_FILE"

echo "Enter folder numbers separated by space (e.g., 2 3 4)"
read -p "Or press ENTER for [${SAVED_FOLDERS[*]}]: " SELECTION

CHOSEN_NAMES=()
SOURCES=()
if [ -z "$SELECTION" ]; then
    for FOLDER in "${SAVED_FOLDERS[@]}"; do
        if [ -d "$HOME_DIR/$FOLDER" ]; then
            CHOSEN_NAMES+=("$FOLDER")
            SOURCES+=("$HOME_DIR/$FOLDER")
        fi
    done
else
    for NUM in $SELECTION; do
        IDX=$((NUM-1))
        FOLDER="${ALL_FOLDERS[$IDX]}"
        if [ -n "$FOLDER" ] && [ -d "$HOME_DIR/$FOLDER" ]; then
            CHOSEN_NAMES+=("$FOLDER")
            SOURCES+=("$HOME_DIR/$FOLDER")
        else
            echo "[WARNING] Invalid number ignored: $NUM"
        fi
    done
    if [ ${#CHOSEN_NAMES[@]} -gt 0 ]; then
        printf "%s\n" "${CHOSEN_NAMES[@]}" > "$PROFILE_FILE"
    fi
fi

[ ${#SOURCES[@]} -eq 0 ] && { echo "[ERROR] No valid folders selected. Exiting."; exit 1; }

RSYNC_EXCLUDES=(
    --exclude=node_modules/
    --exclude=.venv/
    --exclude=venv/
    --exclude=__pycache__/
    --exclude=.next/
    --exclude=dist/
    --exclude=build/
    --exclude=1_BackupsOnedrive/
    --exclude=bkp_mobile/
)

RSYNC_OPTS=(
    -rltD
    --modify-window=2
    --inplace
    --info=progress2
    --no-inc-recursive
    "${RSYNC_EXCLUDES[@]}"
)

if [ "$CHOICE" == "1" ]; then
    if [ -z "$LATEST_FULL" ]; then
        echo "[INFO] No Full backup found on this drive. Running initial Full..."
        DEST="$BASE_DIR/full/$DATE_STR"
        EXTRA=()
        MODE_LABEL="Full (Initial)"
    else
        DEST="$BASE_DIR/incremental/$DATE_STR"
        EXTRA=("--compare-dest=$LATEST_FULL")
        BASE_REF="$(basename "$LATEST_FULL")"
        MODE_LABEL="Incremental (Base Full: $BASE_REF)"
    fi
elif [ "$CHOICE" == "2" ]; then
    DEST="$BASE_DIR/full/$DATE_STR"
    EXTRA=()
    MODE_LABEL="Full (New)"
elif [ "$CHOICE" == "3" ] && [ -n "$LATEST_FULL" ]; then
    DEST="${LATEST_FULL%/}"
    EXTRA=("--ignore-existing")
    MODE_LABEL="Verify / Resume Full ($(basename "$LATEST_FULL"))"
else
    echo "Invalid mode."
    exit 1
fi

echo ""
echo "Calculating required space..."
NEEDED_BYTES=0
for SRC in "${SOURCES[@]}"; do
    if [ -d "$SRC" ]; then
        DIR_BYTES=$(rsync -rltD --modify-window=2 --dry-run --stats "${RSYNC_EXCLUDES[@]}" "${EXTRA[@]}" "$SRC" "$DEST/" 2>/dev/null | awk '/Total transferred file size:/ {gsub(/[,.]/,"",$5); print $5}')
        NEEDED_BYTES=$((NEEDED_BYTES + ${DIR_BYTES:-0}))
    fi
done

AVAIL_BYTES=$(df -B1 "$MOUNT_POINT" | awk 'NR==2 {print $4}')
SAFE_NEEDED=$((NEEDED_BYTES + NEEDED_BYTES / 20))

NEEDED_HR=$(numfmt --to=iec-i --suffix=B "$NEEDED_BYTES" 2>/dev/null || echo "${NEEDED_BYTES} B")
AVAIL_HR=$(numfmt --to=iec-i --suffix=B "$AVAIL_BYTES" 2>/dev/null || echo "${AVAIL_BYTES} B")

if [ "$SAFE_NEEDED" -ge "$AVAIL_BYTES" ]; then
    echo "[ERROR] Not enough free space on $(basename "$MOUNT_POINT")!"
    echo "        Required (+5% margin): $NEEDED_HR | Available: $AVAIL_HR"
    exit 1
else
    echo "[OK] Space check passed (Required: $NEEDED_HR | Available: $AVAIL_HR)"
fi

mkdir -p "$DEST"

echo ""
echo "=== Base Full Ref: ${BASE_REF:-N/A (Full Run)} ===" >> "$LOG_FILE"
[ -n "${BASE_REF:-}" ] && echo "$BASE_REF" > "$DEST/.base_full"
echo "=== Started: $(date) ===" | tee -a "$LOG_FILE"
echo "Source PC   : $PC_NAME" >> "$LOG_FILE"
echo "Target Drive: $MOUNT_POINT | Needed: $NEEDED_HR | Free: $AVAIL_HR" >> "$LOG_FILE"
echo "Selected    : ${SOURCES[*]}" >> "$LOG_FILE"

for SRC in "${SOURCES[@]}"; do
    if [ -d "$SRC" ]; then
        FOLDER_NAME=$(basename "$SRC")
        echo ">>> Syncing [$FOLDER_NAME]..." | tee -a "$LOG_FILE"
        rsync "${RSYNC_OPTS[@]}" --log-file="$LOG_FILE" "${EXTRA[@]}" "$SRC" "$DEST/"
        echo "    [OK] $FOLDER_NAME finished." | tee -a "$LOG_FILE"
    fi
done

if [ "$CHOICE" == "3" ]; then
    echo ">>> Auditing modified files (read-only)..." | tee -a "$LOG_FILE"
    for S in "${SOURCES[@]}"; do [ -d "$S" ] && rsync -rltD --modify-window=2 --dry-run --itemize-changes "${RSYNC_EXCLUDES[@]}" "$S" "$DEST/" | grep "^>f" | sed "s/^/    [MODIFIED] /" | tee -a "$LOG_FILE"; done
fi
echo "=== Finished: $(date) ===" | tee -a "$LOG_FILE"
echo ""
echo "=================================================="
echo "[OK] BACKUP COMPLETED SUCCESSFULLY"
echo "  Mode      : $MODE_LABEL"
echo "  Target    : $DEST"
echo "  Audit Log : $LOG_FILE"
echo "=================================================="
