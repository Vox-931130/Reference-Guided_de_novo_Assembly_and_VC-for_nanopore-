#!/usr/bin/env bash

# ==============================================================================
# Script Name: post_processing.sh
# Description: Post-processing pipeline for Nanopore reference-guided assembly
#              and variant calling outputs.
#              Logic: Normalization -> Indexing -> Identity Validation -> QC/Filter.
# ==============================================================================

set -euo pipefail
IFS=$'\n\t'

# --- Global Constants ---
readonly SCRIPT_VERSION="3.5.0-ONT"
readonly BLUE='\033[0;34m'
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly NC='\033[0m'

# --- Default Parameters ---
INPUT_FASTA=""
INPUT_BAM=""
INPUT_VCF=""
OUTPUT_DIR=""
MIN_DEPTH_THRESHOLD=10
MIN_QUAL_THRESHOLD=20
THREADS=$(nproc 2>/dev/null || echo 4)

# --- Utilities ---
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; exit 1; }

usage() {
    echo "Usage: $0 -i <fasta> -b <bam> -v <vcf> -o <outdir> [-d depth] [-q qual] [-t threads]"
    exit 1
}

# --- Parse Arguments ---
while getopts ":i:b:v:o:d:q:t:h" opt; do
    case ${opt} in
        i) INPUT_FASTA="${OPTARG}" ;;
        b) INPUT_BAM="${OPTARG}" ;;
        v) INPUT_VCF="${OPTARG}" ;;
        o) OUTPUT_DIR="${OPTARG}" ;;
        d) MIN_DEPTH_THRESHOLD="${OPTARG}" ;;
        q) MIN_QUAL_THRESHOLD="${OPTARG}" ;;
        t) THREADS="${OPTARG}" ;;
        h) usage ;;
        *) usage ;;
    esac
done

# --- 1. Validation Logic ---
if [[ -z "${INPUT_FASTA}" || -z "${INPUT_BAM}" || -z "${INPUT_VCF}" || -z "${OUTPUT_DIR}" ]]; then
    log_error "Missing mandatory arguments."
fi

[[ "${THREADS}" =~ ^[1-9][0-9]*$ ]] || log_error "Invalid thread count (must be >= 1)."
[[ "${MIN_DEPTH_THRESHOLD}" =~ ^[0-9]+$ ]] || log_error "Invalid depth threshold."
[[ "${MIN_QUAL_THRESHOLD}" =~ ^[0-9]+$ ]] || log_error "Invalid quality threshold."

[[ -f "${INPUT_FASTA}" ]] || log_error "Input FASTA missing: ${INPUT_FASTA}"
[[ -f "${INPUT_BAM}" ]]   || log_error "Input BAM missing: ${INPUT_BAM}"
[[ -f "${INPUT_VCF}" ]]   || log_error "Input VCF missing: ${INPUT_VCF}"

mkdir -p "${OUTPUT_DIR}/qc" "${OUTPUT_DIR}/variants"

# --- 2. Identity Validation Module ---
validate_identity() {
    local fa_path="$1"
    local bam_path="$2"
    local vcf_path="$3"

    local fa_ids
    local bam_ids
    local vcf_ids

    fa_ids=$(awk '/^>/{sub(/^>/,"",$1); print $1}' "${fa_path}" | sort -u)
    bam_ids=$(samtools idxstats "${bam_path}" | cut -f1 | grep -v '^\*$' | sort -u)
    vcf_ids=$(bcftools query -f '%CHROM\n' "${vcf_path}" 2>/dev/null | sort -u || true)

    if [[ -z "${fa_ids}" ]]; then
        log_error "No contig IDs found in FASTA: ${fa_path}"
    fi

    if [[ "$fa_ids" != "$bam_ids" ]]; then
        log_error "Identity mismatch: FASTA and BAM Contig IDs must be exactly equal."
    fi

    if [[ -n "$vcf_ids" ]]; then
        while IFS= read -r chrom; do
            [[ -z "$chrom" ]] && continue
            if ! echo "$fa_ids" | grep -qFx "$chrom"; then
                log_error "Identity mismatch: VCF contains Contig ID '$chrom' not present in FASTA/BAM."
            fi
        done <<< "$vcf_ids"
    fi

    log_success "Identity validation passed (FASTA == BAM, VCF ⊆ FASTA)."
}

# --- 3. Processing Pipeline ---
main() {
    log_info "Starting Nanopore Post-Processing (v${SCRIPT_VERSION})"

    local base_name
    base_name=$(basename "${INPUT_FASTA}")
    base_name="${base_name%.consensus.fasta}"
    base_name="${base_name%.fasta}"
    base_name="${base_name%.fa}"

    local norm_fasta="${OUTPUT_DIR}/${base_name}.normalized.fasta"
    local filtered_vcf="${OUTPUT_DIR}/variants/${base_name}.filtered.vcf.gz"

    # 1. FASTA header normalization & indexing
    awk '/^>/{print $1; next} {print}' "${INPUT_FASTA}" > "${norm_fasta}"
    samtools faidx "${norm_fasta}"

    # 2. Ensure BAM is indexed & validate ID consistency
    if [[ ! -f "${INPUT_BAM}.bai" && ! -f "${INPUT_BAM%.*}.bai" ]]; then
        samtools index -@ "${THREADS}" "${INPUT_BAM}"
    fi
    validate_identity "${norm_fasta}" "${INPUT_BAM}" "${INPUT_VCF}"

    # 3. Depth & Coverage Metrics (for Nanopore coverage audit)
    local depth_stats="${OUTPUT_DIR}/qc/${base_name}.depth_stats.txt"
    samtools depth -aa "${INPUT_BAM}" > "${depth_stats}"

    local qc_report="${OUTPUT_DIR}/qc/${base_name}.qc_summary.txt"
    awk -v min_d="${MIN_DEPTH_THRESHOLD}" '
    BEGIN { total=0; covered=0; sum_depth=0; }
    { total++; sum_depth += $3; if ($3 >= min_d) covered++; }
    END {
        printf "Total_Length: %d\nAverage_Depth: %.2f\nBreadth_At_Depth_%d_Pct: %.2f%%\n",
               total, (total>0 ? sum_depth/total : 0), min_d, (total>0 ? (covered/total)*100 : 0);
    }' "${depth_stats}" > "${qc_report}"

    # 4. VCF Filtering & Indexing
    bcftools view -i "QUAL >= ${MIN_QUAL_THRESHOLD}" -Oz -o "${filtered_vcf}" "${INPUT_VCF}"
    bcftools index -t "${filtered_vcf}"

    {
        echo "--- QC Report (${base_name}) ---"
        cat "${qc_report}"
        echo "Min_QUAL_Filter: ${MIN_QUAL_THRESHOLD}"
    } > "${OUTPUT_DIR}/Manifest.log"

    log_success "Post-processing completed for ${base_name}."
}

main "$@"