#!/usr/bin/env bash

# ==============================================================================
# Script Name: ref_prepare.sh
# Description: Reference genome preparation, merging, and indexing module
#              for Nanopore reference-guided iterative assembly.
# ==============================================================================

set -Eeuo pipefail

# 1. Reliable Project Root Resolution using script location (BASH_SOURCE)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Optional config sourcing
CONFIG_PATH="${SCRIPT_DIR}/config.sh"
if [[ -f "${CONFIG_PATH}" ]]; then
    # shellcheck source=/dev/null
    source "${CONFIG_PATH}"
fi

THREADS="${THREADS:-4}"

# Directory contract aligned with current project structure
REF_DIR="${PROJECT_ROOT}/03_Reference"
REF_MERGED_DIR="${REF_DIR}/03-1_Merged_Reference(FASTA)"
REF_DATA_DIR="${REF_DIR}/03-2_Reference_Data(FASTA)"
LOCATION_REPORT_DIR="${PROJECT_ROOT}/05_Report/05-1_All_sample_location"
LOGS_DIR="${PROJECT_ROOT}/05_Report/05-3_Logs"

for dir in "${REF_MERGED_DIR}" "${REF_DATA_DIR}" "${LOCATION_REPORT_DIR}" "${LOGS_DIR}"; do
    if [[ ! -d "$dir" ]]; then
        echo "[ERROR] Required directory not found: $dir" >&2
        echo "Please run 'env_check.sh' first to initialize the project architecture." >&2
        exit 1
    fi
done

RUN_TIMESTAMP="$(date '+%Y%m%d_%H%M%S')_$$"
LOG_FILE="${LOGS_DIR}/ref_prepare_${RUN_TIMESTAMP}.log"
REF_LOCATION_FILE="${LOCATION_REPORT_DIR}/reference_locations_${RUN_TIMESTAMP}.txt"

{
    echo "=================================================="
    echo "Reference Preparation Module Execution Log (Nanopore)"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "=================================================="
} > "$LOG_FILE"

echo "=================================================================="
echo " Starting Nanopore Reference Genome Preparation & Indexing..."
echo " Execution Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================================="

# 2. Check required bioinformatics tools (minimap2, samtools)
echo "[1/4] Verifying required Nanopore indexing/alignment tools..."

REQUIRED_TOOLS=("minimap2" "samtools")
for tool in "${REQUIRED_TOOLS[@]}"; do
    if ! command -v "$tool" &> /dev/null; then
        echo "  [ERROR] Required tool '${tool}' not found. Please verify environment preflight." >&2
        exit 1
    else
        echo "  [OK] Found tool: $tool"
    fi
done

# 3. Discover input reference FASTA files in 03-2_Reference_Data(FASTA)
echo "[2/4] Scanning for reference FASTA files in ${REF_DATA_DIR}..."

shopt -s nullglob
REF_FILES=("${REF_DATA_DIR}"/*.fasta "${REF_DATA_DIR}"/*.fa "${REF_DATA_DIR}"/*.fna)
shopt -u nullglob

if [ ${#REF_FILES[@]} -eq 0 ]; then
    echo "  [ERROR] No reference FASTA files found in ${REF_DATA_DIR}." >&2
    echo "  Please place your reference genome file(s) into 03_Reference/03-2_Reference_Data(FASTA) before running." >&2
    exit 1
fi

echo "  [OK] Found ${#REF_FILES[@]} reference file(s)."

{
    echo "=================================================="
    echo "Reference Location Audit Record"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "=================================================="
} > "$REF_LOCATION_FILE"

for file in "${REF_FILES[@]}"; do
    ABS_PATH="$(realpath "$file")"
    echo "Reference File: ${ABS_PATH}" >> "$REF_LOCATION_FILE"
    echo "  - Found: $(basename "$file")"
done

# 4. Merge or copy reference FASTA into 03-1_Merged_Reference(FASTA)/reference.fasta
echo "[3/4] Processing and merging reference sequences into ${REF_MERGED_DIR}..."

MERGED_REF_FASTA="${REF_MERGED_DIR}/reference.fasta"
MERGED_REF_MMI="${REF_MERGED_DIR}/reference.ont.mmi"

# Clean up stale index files from previous runs
rm -f "${MERGED_REF_FASTA}" "${MERGED_REF_FASTA}.fai" "${MERGED_REF_MMI}"

: > "${MERGED_REF_FASTA}"
for file in "${REF_FILES[@]}"; do
    # Ensure newline separation between concatenated FASTA files
    awk '1' "$file" >> "${MERGED_REF_FASTA}"
    echo "" >> "${MERGED_REF_FASTA}"
done
# Remove trailing blank lines
sed -i '/^[[:space:]]*$/d' "${MERGED_REF_FASTA}"

echo "  [OK] Final reference prepared at: ${MERGED_REF_FASTA}"
echo "Merged Reference: $(realpath "$MERGED_REF_FASTA")" >> "$REF_LOCATION_FILE"

# 5. Build Samtools faidx and minimap2 ONT index
echo "[4/4] Building indices (Samtools faidx & minimap2 ONT index)..."

echo "  -> Running samtools faidx..."
if samtools faidx "${MERGED_REF_FASTA}" >> "$LOG_FILE" 2>&1; then
    echo "     [SUCCESS] Samtools fasta index completed."
else
    echo "     [ERROR] samtools faidx failed. Check log: ${LOG_FILE}" >&2
    exit 1
fi

echo "  -> Running minimap2 (-x map-ont) index..."
if minimap2 -t "${THREADS}" -x map-ont -d "${MERGED_REF_MMI}" "${MERGED_REF_FASTA}" >> "$LOG_FILE" 2>&1; then
    echo "     [SUCCESS] minimap2 ONT index (.mmi) completed."
else
    echo "     [ERROR] minimap2 index failed. Check log: ${LOG_FILE}" >&2
    exit 1
fi

# 6. Final Summary Generation
echo ""
echo "=================================================="
echo " Reference Preparation Summary"
echo "=================================================="
echo " Merged Reference Path  : ${MERGED_REF_FASTA}"
echo " minimap2 Index Path    : ${MERGED_REF_MMI}"
echo " Reference Location Log : ${REF_LOCATION_FILE}"
echo " Execution Log          : ${LOG_FILE}"
echo " Status                 : REF_PREPARE PASSED"
echo "=================================================="
echo "Reference genome preparation and indexing completed successfully."