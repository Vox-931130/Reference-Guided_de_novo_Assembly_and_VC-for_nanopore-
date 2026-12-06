#!/usr/bin/env bash

# ==============================================================================
# Script Name: validation_check.sh
# Description: Pipeline Computational Integrity & Data Validity Auditor
#              (adapted for Nanopore single-read & multi-target assembly).
# ==============================================================================

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.sh"

if [[ -f "${CONFIG_FILE}" ]]; then
    # shellcheck source=/dev/null
    source "${CONFIG_FILE}"
else
    echo "[ERROR] config.sh not found at ${CONFIG_FILE}!" >&2
    exit 1
fi

REF_GENOME="${REF_GENOME:-${PROJECT_ROOT}/03_Reference/03-1_Merged_Reference(FASTA)/reference.fasta}"
CLEAN_DIR="${CLEAN_DIR:-${PROJECT_ROOT}/02_Clean_FASTQ}"
ASSEMBLY_DIR="${ASSEMBLY_BASE_DIR:-${PROJECT_ROOT}/04_Assembly(FASTA_and_FASTQ)}"
REPORT_DIR="${LOG_DIR:-${PROJECT_ROOT}/05_Report/05-3_Logs}"

mkdir -p "${REPORT_DIR}"
AUDIT_LOG="${REPORT_DIR}/validation_audit_$(date '+%Y%m%d_%H%M%S')_$$.txt"

log_msg() {
    local msg="[AUDIT] $(date '+%Y-%m-%d %H:%M:%S') - $1"
    echo "${msg}"
    echo "${msg}" >> "${AUDIT_LOG}"
}

log_msg "=== Starting Pipeline Computational Integrity Audit (Nanopore) ==="

# ------------------------------------------------------------------------------
# 1. 檢查 03-1 合併參考基因組 (Reference FASTA) 的長度與鹼基組成
# ------------------------------------------------------------------------------
log_msg "--- [Check 1] Auditing Merged Reference Genome ---"
if [[ -f "${REF_GENOME}" ]]; then
    ref_len=$(grep -v "^>" "${REF_GENOME}" | tr -d '\r\n' | wc -c)
    contig_count=$(grep -c "^>" "${REF_GENOME}" || true)
    log_msg "Reference File: ${REF_GENOME}"
    log_msg "Contig Count: ${contig_count} | Total Reference Length: ${ref_len} bp"

    seq_content=$(grep -v "^>" "${REF_GENOME}" | tr -d '\r\n' | fold -w 1 | sort | uniq -c)
    log_msg "Base Composition & Ambiguities:"
    while IFS= read -r line; do
        log_msg "  ${line}"
    done <<< "${seq_content}"
else
    log_msg "[WARNING] Reference genome not found at ${REF_GENOME}"
fi

# ------------------------------------------------------------------------------
# 2. 檢查 02_Clean_FASTQ 清洗後單一長讀長檔案的存在性與讀數
# ------------------------------------------------------------------------------
log_msg "--- [Check 2] Auditing Clean Nanopore FASTQ Files ---"
if [[ -d "${CLEAN_DIR}" ]]; then
    shopt -s nullglob
    clean_files=("${CLEAN_DIR}"/*.fastq.gz "${CLEAN_DIR}"/*.fq.gz "${CLEAN_DIR}"/*.fastq "${CLEAN_DIR}"/*.fq)
    shopt -u nullglob

    if [ ${#clean_files[@]} -eq 0 ]; then
        log_msg "[WARNING] No clean FASTQ files found in ${CLEAN_DIR}."
    else
        for fq in "${clean_files[@]}"; do
            [[ -f "${fq}" ]] || continue
            fq_name=$(basename "${fq}")
            if [[ "${fq}" == *.gz ]]; then
                line_count=$(gzip -dc "${fq}" | wc -l)
            else
                line_count=$(wc -l < "${fq}")
            fi
            total_reads=$((line_count / 4))
            log_msg "File: ${fq_name} | Total Clean Reads: ${total_reads}"
        done
    fi
else
    log_msg "[WARNING] Clean FASTQ directory not found: ${CLEAN_DIR}"
fi

# ------------------------------------------------------------------------------
# 3. 檢查 04_Assembly 的比對品質 (BAM Flagstat & 平均覆蓋深度)
# ------------------------------------------------------------------------------
log_msg "--- [Check 3] Auditing Alignment & Mapping Quality (Samtools Flagstat) ---"
if [[ -d "${ASSEMBLY_DIR}" ]]; then
    bam_found=0
    while IFS= read -r -d '' bam_file; do
        bam_found=1
        rel_bam="${bam_file#${ASSEMBLY_DIR}/}"
        log_msg "Auditing BAM: ${rel_bam}"

        flagstat_out=$(samtools flagstat "${bam_file}")
        while IFS= read -r stat_line; do
            log_msg "  [Flagstat] ${stat_line}"
        done <<< "${flagstat_out}"

        depth_file="${REPORT_DIR}/depth_stats_$$.tmp"
        samtools depth -aa "${bam_file}" > "${depth_file}" 2>/dev/null || true
        if [[ -s "${depth_file}" ]]; then
            avg_depth=$(awk '{sum+=$3; count++} END {if(count>0) printf "%.2f", sum/count; else print "0.00"}' "${depth_file}")
            log_msg "  [Depth Metric] Average Coverage Depth: ${avg_depth} X"
        else
            log_msg "  [Depth Metric] Insufficient alignment to calculate depth (0 mapped)."
        fi
        rm -f "${depth_file}"
    done < <(find "${ASSEMBLY_DIR}" -name "*.bam" -print0 | sort -z)

    if [[ "${bam_found}" -eq 0 ]]; then
        log_msg "[INFO] No BAM files found under ${ASSEMBLY_DIR}."
    fi
else
    log_msg "[WARNING] Assembly directory not found: ${ASSEMBLY_DIR}"
fi

# ------------------------------------------------------------------------------
# 4. 檢查 04-1 共識序列 (Consensus FASTA) 的完整性
# ------------------------------------------------------------------------------
log_msg "--- [Check 4] Auditing Consensus FASTA Files ---"
ASSEMBLY_FASTA_DIR="${ASSEMBLY_DIR}/04-1_Merged_FASTA_files"
if [[ -d "${ASSEMBLY_FASTA_DIR}" ]]; then
    shopt -s nullglob
    consensus_files=("${ASSEMBLY_FASTA_DIR}"/*.fasta "${ASSEMBLY_FASTA_DIR}"/*.fa "${ASSEMBLY_FASTA_DIR}"/*.fna)
    shopt -u nullglob

    if [ ${#consensus_files[@]} -eq 0 ]; then
        log_msg "[INFO] No consensus FASTA files found in ${ASSEMBLY_FASTA_DIR}."
    else
        for con_fa in "${consensus_files[@]}"; do
            [[ -f "${con_fa}" ]] || continue
            con_name=$(basename "${con_fa}")
            con_len=$(grep -v "^>" "${con_fa}" | tr -d '\r\n' | wc -c)
            log_msg "Consensus File: ${con_name} | Length: ${con_len} bp"
        done
    fi
else
    log_msg "[INFO] Consensus FASTA directory not found: ${ASSEMBLY_FASTA_DIR}"
fi

log_msg "=== Audit Complete. Full audit log saved to: ${AUDIT_LOG} ==="