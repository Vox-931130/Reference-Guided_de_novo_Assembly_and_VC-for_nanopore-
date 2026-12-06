#!/usr/bin/env bash
# ==============================================================================
# Configuration File for Viral Nanopore Pipeline
# Description: Centralized paths, compute resources, and ONT filtering parameters.
# ==============================================================================

# 1. 專案根目錄路徑（依腳本位置自動推導）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# 2. 執行緒與運算資源設定
THREADS=8

# 3. 輸入與前處理路徑
DATA_DIR="${PROJECT_DIR}/01_Data_FASTQ"
CLEAN_DIR="${PROJECT_DIR}/02_Clean_FASTQ"

# 4. 參考基因組與動態選株路徑
REF_BASE_DIR="${PROJECT_DIR}/03_Reference"
REF_DIR="${REF_BASE_DIR}/03-1_Merged_Reference(FASTA)"
REF_DATA_DIR="${REF_BASE_DIR}/03-2_Reference_Data(FASTA)"
TEMP_REF_DIR="${REF_BASE_DIR}/03-3_Temp_Selected_Ref"
REF_GENOME="${REF_DIR}/reference.fasta"

# 5. 組裝與中間產物路徑
ASSEMBLY_BASE_DIR="${PROJECT_DIR}/04_Assembly(FASTA_and_FASTQ)"
ASSEMBLY_FASTA_DIR="${ASSEMBLY_BASE_DIR}/04-1_Merged_FASTA_files"
OUTPUT_DIR="${ASSEMBLY_BASE_DIR}/04-2_Intermediate_product"

# 6. 報告與日誌路徑
REPORT_DIR="${PROJECT_DIR}/05_Report"
LOCATION_REPORT="${REPORT_DIR}/05-1_All_sample_location"
VERSION_HISTORY="${REPORT_DIR}/05-2_Version_History"
LOG_DIR="${REPORT_DIR}/05-3_Logs"

# 7. Nanopore 過濾與分析預設參數（可依實際定序化學版本與病毒目標調整）
MIN_READ_LEN=200
MIN_QUAL=10
MIN_MAP_LEN=200

# 建立必要目錄
mkdir -p \
    "${DATA_DIR}" \
    "${CLEAN_DIR}" \
    "${REF_DIR}" \
    "${REF_DATA_DIR}" \
    "${TEMP_REF_DIR}" \
    "${ASSEMBLY_FASTA_DIR}" \
    "${OUTPUT_DIR}" \
    "${LOCATION_REPORT}" \
    "${VERSION_HISTORY}" \
    "${LOG_DIR}"