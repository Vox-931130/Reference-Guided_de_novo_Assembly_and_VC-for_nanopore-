#!/usr/bin/env bash

# ==============================================================================
# Script Name: nanopore_filtering.sh
# Description: Quality and length filtering module using chopper for Oxford
#              Nanopore long-read FASTQ data.
# ==============================================================================

set -Eeuo pipefail

# 1. Reliable Project Root Resolution using script location (BASH_SOURCE)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Optional config sourcing (inherits THREADS, MIN_READ_LEN, MIN_QUAL if defined)
CONFIG_PATH="${SCRIPT_DIR}/config.sh"
if [[ -f "${CONFIG_PATH}" ]]; then
    # shellcheck source=/dev/null
    source "${CONFIG_PATH}"
fi

# Defaults if not set in config.sh
THREADS="${THREADS:-8}"
MIN_QUAL="${MIN_QUAL:-10}"
MIN_READ_LEN="${MIN_READ_LEN:-200}"

# Directory contract aligned with current project structure
DATA_DIR="${PROJECT_ROOT}/01_Data_FASTQ"
CLEAN_DIR="${PROJECT_ROOT}/02_Clean_FASTQ"
LOCATION_REPORT_DIR="${PROJECT_ROOT}/05_Report/05-1_All_sample_location"
LOGS_DIR="${PROJECT_ROOT}/05_Report/05-3_Logs"

for dir in "${DATA_DIR}" "${CLEAN_DIR}" "${LOCATION_REPORT_DIR}" "${LOGS_DIR}"; do
    if [[ ! -d "$dir" ]]; then
        echo "[ERROR] Required directory not found: $dir" >&2
        echo "Please run 'env_check.sh' first to initialize the project architecture." >&2
        exit 1
    fi
done

RUN_TIMESTAMP="$(date '+%Y%m%d_%H%M%S')_$$"
LOG_FILE="${LOGS_DIR}/nanopore_filtering_${RUN_TIMESTAMP}.log"
CLEAN_LOCATION_FILE="${LOCATION_REPORT_DIR}/clean_sample_locations_${RUN_TIMESTAMP}.txt"

{
    echo "=================================================="
    echo "Nanopore Filtering Module Execution Log (chopper)"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Min Quality (Q): ${MIN_QUAL}"
    echo "Min Read Length: ${MIN_READ_LEN}"
    echo "Threads: ${THREADS}"
    echo "=================================================="
} > "$LOG_FILE"

echo "=================================================================="
echo " Starting Nanopore Quality & Length Filtering (chopper)..."
echo " Execution Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================================="

# 2. Check chopper availability
if ! command -v chopper &> /dev/null; then
    echo "  [ERROR] 'chopper' command not found. Please verify environment preflight." >&2
    exit 1
fi

# 3. Discover input FASTQ files in 01_Data_FASTQ
echo "[1/3] Scanning raw Nanopore FASTQ files in ${DATA_DIR}..."

shopt -s nullglob
ALL_RAW_FILES=("${DATA_DIR}"/*.fastq.gz "${DATA_DIR}"/*.fq.gz "${DATA_DIR}"/*.fastq "${DATA_DIR}"/*.fq)
shopt -u nullglob

if [ ${#ALL_RAW_FILES[@]} -eq 0 ]; then
    echo "  [ERROR] No raw FASTQ files found in ${DATA_DIR}." >&2
    exit 1
fi

{
    echo "=================================================="
    echo "Clean Nanopore Sample Location Audit Record"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "=================================================="
} > "$CLEAN_LOCATION_FILE"

echo "  [OK] Found ${#ALL_RAW_FILES[@]} raw FASTQ file(s)."

# 4. Run chopper filtering loop
echo "[2/3] Executing chopper filtering..."

for raw_file in "${ALL_RAW_FILES[@]}"; do
    raw_name="$(basename "$raw_file")"

    # Strip common FASTQ extensions cleanly
    sample_base="$raw_name"
    sample_base="${sample_base%.fastq.gz}"
    sample_base="${sample_base%.fq.gz}"
    sample_base="${sample_base%.fastq}"
    sample_base="${sample_base%.fq}"

    out_clean="${CLEAN_DIR}/${sample_base}_clean.fastq.gz"

    echo "  -> Processing Sample: ${raw_name}"
    echo "     Output: $(basename "$out_clean")"

    if [[ "$raw_file" == *.gz ]]; then
        if gzip -dc "$raw_file" \
            | chopper -q "$MIN_QUAL" -l "$MIN_READ_LEN" --threads "$THREADS" \
            | gzip -c > "$out_clean" 2>> "$LOG_FILE"; then

            echo "     [SUCCESS] chopper completed for ${raw_name}"
            echo "Clean File: $(realpath "$out_clean")" >> "$CLEAN_LOCATION_FILE"
        else
            echo "     [ERROR] chopper failed for ${raw_name}. Check log: ${LOG_FILE}" >&2
            exit 1
        fi
    else
        if chopper -q "$MIN_QUAL" -l "$MIN_READ_LEN" --threads "$THREADS" -i "$raw_file" \
            | gzip -c > "$out_clean" 2>> "$LOG_FILE"; then

            echo "     [SUCCESS] chopper completed for ${raw_name}"
            echo "Clean File: $(realpath "$out_clean")" >> "$CLEAN_LOCATION_FILE"
        else
            echo "     [ERROR] chopper failed for ${raw_name}. Check log: ${LOG_FILE}" >&2
            exit 1
        fi
    fi
done

# 5. Final Summary Generation
echo "[3/3] Generating Nanopore Filtering Summary..."
echo ""
echo "=================================================="
echo " Nanopore Filtering Summary"
echo "=================================================="
echo " Clean Files Output Dir : ${CLEAN_DIR}"
echo " Clean Locations Log    : ${CLEAN_LOCATION_FILE}"
echo " Execution Log          : ${LOG_FILE}"
echo " Status                 : NANOPORE_FILTERING PASSED"
echo "=================================================="
echo "Nanopore quality and length filtering completed successfully."