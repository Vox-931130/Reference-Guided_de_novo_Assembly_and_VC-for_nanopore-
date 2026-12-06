#!/usr/bin/env bash

# ==============================================================================
# Script Name: env_check.sh
# Description: Production-grade environment preflight, directory structure validation,
#              dependency gate, and provenance audit for Nanopore pipeline.
# ==============================================================================

# Enable strict mode
set -Eeuo pipefail

# 1. Reliable Project Root Resolution using script location (BASH_SOURCE)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Define directory paths contract using single-source-of-truth parent variables
DATA_DIR="${PROJECT_ROOT}/01_Data_FASTQ"
CLEAN_DIR="${PROJECT_ROOT}/02_Clean_FASTQ"

REF_DIR="${PROJECT_ROOT}/03_Reference"
REF_MERGED_DIR="${REF_DIR}/03-1_Merged_Reference(FASTA)"
REF_DATA_DIR="${REF_DIR}/03-2_Reference_Data(FASTA)"

ASSEMBLY_DIR="${PROJECT_ROOT}/04_Assembly(FASTA_and_FASTQ)"
ASSEMBLY_FASTA_DIR="${ASSEMBLY_DIR}/04-1_Merged_FASTA_files"
ASSEMBLY_INTER_DIR="${ASSEMBLY_DIR}/04-2_Intermediate_product"

REPORT_DIR="${PROJECT_ROOT}/05_Report"
LOCATION_REPORT="${REPORT_DIR}/05-1_All_sample_location"
VERSION_HISTORY="${REPORT_DIR}/05-2_Version_History"
LOGS_DIR="${REPORT_DIR}/05-3_Logs"

CODE_DIR="${SCRIPT_DIR}"

# Generate unique run timestamp with PID to avoid collision
RUN_TIMESTAMP="$(date '+%Y%m%d_%H%M%S')_$$"

echo "=================================================================="
echo " Starting Nanopore Environment Preflight & Dependency Gate Check..."
echo " Execution Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================================="

# 2. Strict Source Tree Validation
echo "[1/6] Validating source code tree integrity..."
if [[ ! -d "${CODE_DIR}" ]]; then
    echo "  [ERROR] Source code directory not found: ${CODE_DIR}" >&2
    echo "  The project source tree is corrupted or missing." >&2
    exit 1
fi
echo "  [OK] Source tree intact at ${CODE_DIR}"

# 3. Check directory permissions and initialize runtime/parent directories
echo "[2/6] Validating and initializing directory architecture..."

CONTRACT_DIRS=(
    "${DATA_DIR}"
    "${CLEAN_DIR}"
    "${REF_DIR}"
    "${REF_MERGED_DIR}"
    "${REF_DATA_DIR}"
    "${ASSEMBLY_DIR}"
    "${ASSEMBLY_FASTA_DIR}"
    "${ASSEMBLY_INTER_DIR}"
    "${REPORT_DIR}"
    "${LOCATION_REPORT}"
    "${VERSION_HISTORY}"
    "${LOGS_DIR}"
)

for dir in "${CONTRACT_DIRS[@]}"; do
    mkdir -p "$dir"
    TEST_FILE="${dir}/.env_check_write_test_${RUN_TIMESTAMP}"
    if ! touch "$TEST_FILE" 2>/dev/null; then
        echo "  [ERROR] Directory is not writable: $dir" >&2
        exit 1
    fi
    rm -f "$TEST_FILE"
done

echo "  [OK] All architecture directories verified and writable."

# 4. Check software dependencies (Nanopore & Core tools)
echo "[3/6] Checking required Nanopore bioinformatics tool dependencies..."

REQUIRED_TOOLS=("NanoPlot" "chopper" "minimap2" "samtools" "bcftools")
MISSING_TOOLS=()

for tool in "${REQUIRED_TOOLS[@]}"; do
    if ! command -v "$tool" &> /dev/null; then
        echo "  [WARNING] Required tool not found: $tool"
        MISSING_TOOLS+=("$tool")
    else
        echo "  [OK] Found: $tool"
    fi
done

if [ ${#MISSING_TOOLS[@]} -ne 0 ]; then
    echo "  [ERROR] Critical tool(s) missing: ${MISSING_TOOLS[*]}" >&2
    echo "  Please install missing dependencies before launching the pipeline." >&2
    exit 1
fi

# 5. Storage Space Preflight Check with POSIX-compliant df, exit optimization, and safe validation
echo "[4/6] Performing storage space check..."
RECOMMENDED_FREE_GB=20
RECOMMENDED_FREE_KB=$((RECOMMENDED_FREE_GB * 1024 * 1024)) # 20 GB recommended threshold in KB

DF_OUTPUT="$(df -Pk "${PROJECT_ROOT}" 2>/dev/null || true)"
if [[ -z "${DF_OUTPUT}" ]]; then
    echo "  [ERROR] Failed to query disk space via 'df'." >&2
    exit 1
fi

AVAILABLE_KB="$(printf '%s\n' "${DF_OUTPUT}" | awk 'NR==2 {print $4; exit}')"
if ! [[ "${AVAILABLE_KB}" =~ ^[0-9]+$ ]]; then
    echo "  [ERROR] Invalid disk space value retrieved: '${AVAILABLE_KB}'" >&2
    exit 1
fi

STORAGE_STATUS="PASS"
if [[ "${AVAILABLE_KB}" -lt "${RECOMMENDED_FREE_KB}" ]]; then
    echo "  [WARNING] Low disk space detected on project volume!" >&2
    echo "  Available: $((AVAILABLE_KB / 1024 / 1024)) GB, Recommended minimum: ${RECOMMENDED_FREE_GB} GB" >&2
    STORAGE_STATUS="PASS_WITH_WARNING"
else
    echo "  [OK] Sufficient disk space available ($((AVAILABLE_KB / 1024 / 1024)) GB free)."
fi

# 6. Record version history and detailed execution log (Unique Audit Record)
VERSION_LOG="${VERSION_HISTORY}/version_${RUN_TIMESTAMP}.txt"
ENV_LOG="${LOGS_DIR}/env_check_${RUN_TIMESTAMP}.log"

echo "[5/6] Recording version history and provenance audit..."

# Capture Git metadata with safe edge-case handling for empty repositories
GIT_COMMIT="N/A"
GIT_BRANCH="N/A"
GIT_DIRTY="N/A"
if command -v git &> /dev/null && git -C "${PROJECT_ROOT}" rev-parse --is-inside-work-tree &> /dev/null; then
    if git -C "${PROJECT_ROOT}" rev-parse --verify HEAD >/dev/null 2>&1; then
        GIT_COMMIT="$(git -C "${PROJECT_ROOT}" rev-parse --short HEAD)"
        GIT_BRANCH="$(git -C "${PROJECT_ROOT}" rev-parse --abbrev-ref HEAD)"
    else
        GIT_COMMIT="NO_COMMIT"
        GIT_BRANCH="NO_BRANCH"
    fi
    if [[ -n "$(git -C "${PROJECT_ROOT}" status --porcelain)" ]]; then
        GIT_DIRTY="yes"
    else
        GIT_DIRTY="no"
    fi
fi

# Write version record with strict version output, empty checking, and status tracking
VERSION_AUDIT_STATUS="PASS"
{
    echo "=================================================="
    echo "Pipeline Version Audit Record (Nanopore)"
    echo "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "Pipeline Version: V3.4-RC-ONT"
    echo "Environment Check Version: 2.7"
    echo "Git Branch: ${GIT_BRANCH}"
    echo "Git Commit: ${GIT_COMMIT}"
    echo "Git Working Tree Dirty: ${GIT_DIRTY}"
    echo "=================================================="
    echo "System & Hardware Specs:"
    echo "  - OS: $(uname -s)"
    echo "  - Kernel: $(uname -r)"
    echo "  - Architecture: $(uname -m)"
    echo "  - CPU Threads: $(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 'Unknown')"
    echo "=================================================="
    echo "Tool Versions & Audit Status:"
    
    for tool in "${REQUIRED_TOOLS[@]}"; do
        echo "--------------------------------------------------"
        echo "Tool: $tool"
        VERSION_OUTPUT=""
        AUDIT_STATUS="SUCCESS"
        
        case "$tool" in
            NanoPlot)
                VERSION_OUTPUT="$(NanoPlot --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            chopper)
                VERSION_OUTPUT="$(chopper --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            filtlong)
                VERSION_OUTPUT="$(filtlong --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            minimap2)
                VERSION_OUTPUT="$(minimap2 --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            flye)
                VERSION_OUTPUT="$(flye --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            medaka)
                VERSION_OUTPUT="$(medaka --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            samtools)
                VERSION_OUTPUT="$(samtools --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            bcftools)
                VERSION_OUTPUT="$(bcftools --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
            *)
                VERSION_OUTPUT="$("$tool" --version 2>&1)" || AUDIT_STATUS="QUERY_FAILED"
                ;;
        esac
        
        if [[ "${AUDIT_STATUS}" == "SUCCESS" && -z "${VERSION_OUTPUT}" ]]; then
            AUDIT_STATUS="QUERY_EMPTY"
        fi

        if [[ "${AUDIT_STATUS}" != "SUCCESS" ]]; then
            VERSION_AUDIT_STATUS="WARNING"
        fi
        
        echo "  - Version Query Status: ${AUDIT_STATUS}"
        echo "  - Output:"
        echo "${VERSION_OUTPUT}" | sed 's/^/    /'
    done
    echo "=================================================="
} > "$VERSION_LOG"

# Write execution log separately
{
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: Initialized env_check.sh successfully."
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: Project Root resolved to: ${PROJECT_ROOT}"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: All ${#REQUIRED_TOOLS[@]} tools verified via dependency gate."
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: Storage check status: ${STORAGE_STATUS} ($((AVAILABLE_KB / 1024 / 1024)) GB available)."
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: Version audit status: ${VERSION_AUDIT_STATUS}"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: Version record saved to ${VERSION_LOG}"
} > "$ENV_LOG"

echo "  [OK] Version history recorded to $VERSION_LOG"

# 7. Final Preflight Summary with Dynamic Status Evaluation (incorporating storage and version audit warnings)
FINAL_STATUS="PRECHECK PASSED"
if [[ "${STORAGE_STATUS}" == "PASS_WITH_WARNING" || "${VERSION_AUDIT_STATUS}" == "WARNING" ]]; then
    FINAL_STATUS="PRECHECK PASSED WITH WARNING"
fi

echo "[6/6] Generating Preflight Summary..."
echo ""
echo "=================================================="
echo " Environment Preflight Summary"
echo "=================================================="
echo " Source Tree Integrity    : PASS"
echo " Architecture Directories : PASS"
echo " Directory Permissions    : PASS"
echo " Tool Dependencies        : PASS (${#REQUIRED_TOOLS[@]}/${#REQUIRED_TOOLS[@]} tools)"
echo " Storage Space Precheck   : ${STORAGE_STATUS}"
echo " Version & Provenance Audit: RECORDED (${VERSION_AUDIT_STATUS})"
echo " Status                   : ${FINAL_STATUS}"
echo "=================================================="
echo "Environment precheck completed successfully."