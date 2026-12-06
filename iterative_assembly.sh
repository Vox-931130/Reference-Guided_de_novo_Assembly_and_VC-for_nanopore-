#!/usr/bin/env bash

# ==============================================================================
# Script Name: iterative_assembly.sh
# Description: Multi-target (>3% abundance) reference-guided iterative assembly
#              and variant calling for Nanopore long-read data.
# ==============================================================================

set -Eeuo pipefail

trap 'echo "  [ERROR] iterative_assembly.sh failed at line ${LINENO}: ${BASH_COMMAND}" >&2' ERR

# 1. Reliable Project Root Resolution
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Source config if available
CONFIG_FILE="${SCRIPT_DIR}/config.sh"
if [[ -f "${CONFIG_FILE}" ]]; then
    # shellcheck source=/dev/null
    source "${CONFIG_FILE}"
fi

THREADS="${THREADS:-4}"
MAX_ITERATIONS="${MAX_ITERATIONS:-3}"

# 門檻設定：0.03 代表 3%（嚴格大於 >；若需包含等於 3%，可改為 >=）
ABUNDANCE_THRESHOLD="${ABUNDANCE_THRESHOLD:-0.03}"

# Define paths based on current project contract
CLEAN_DIR="${PROJECT_ROOT}/02_Clean_FASTQ"
REF_MERGED_DIR="${PROJECT_ROOT}/03_Reference/03-1_Merged_Reference(FASTA)"
TEMP_REF_DIR="${PROJECT_ROOT}/03_Reference/03-3_Temp_Selected_Ref"
ASSEMBLY_DIR="${PROJECT_ROOT}/04_Assembly(FASTA_and_FASTQ)"
ASSEMBLY_FASTA_DIR="${ASSEMBLY_DIR}/04-1_Merged_FASTA_files"
ASSEMBLY_INTER_DIR="${ASSEMBLY_DIR}/04-2_Intermediate_product"
ASSEMBLY_VC_DIR="${ASSEMBLY_DIR}/04-3_VC"

mkdir -p \
    "${TEMP_REF_DIR}" \
    "${ASSEMBLY_FASTA_DIR}" \
    "${ASSEMBLY_INTER_DIR}" \
    "${ASSEMBLY_VC_DIR}"

MERGED_REF="${REF_MERGED_DIR}/reference.fasta"

if [[ ! -f "${MERGED_REF}" ]]; then
    echo "  [ERROR] Merged reference FASTA not found: ${MERGED_REF}" >&2
    exit 1
fi

# 初始化對應總表（記錄每個樣本通過門檻的所有 contig 與比例）
MAPPING_FILE="${PROJECT_ROOT}/sample_reference_mapping.tsv"
echo -e "Sample\tContig\tMapped_Reads\tTotal_Mapped_Reads\tProportion\tStatus" > "${MAPPING_FILE}"

echo "=== Multi-Target Iterative Assembly & Variant Calling (Nanopore) ==="
echo "=== Abundance Threshold: > ${ABUNDANCE_THRESHOLD} (3%) ==="
echo "=== Scanning for clean FASTQ samples in ${CLEAN_DIR} ==="

# 2. Discover single-read Nanopore clean FASTQ files
shopt -s nullglob
READ_FILES=(
    "${CLEAN_DIR}"/*_clean.fastq.gz
    "${CLEAN_DIR}"/*_clean.fq.gz
    "${CLEAN_DIR}"/*.fastq.gz
    "${CLEAN_DIR}"/*.fq.gz
    "${CLEAN_DIR}"/*.fastq
    "${CLEAN_DIR}"/*.fq
)
shopt -u nullglob

if [ ${#READ_FILES[@]} -gt 0 ]; then
    mapfile -t READ_FILES < <(printf '%s\n' "${READ_FILES[@]}" | sort -u)
fi

if [ ${#READ_FILES[@]} -eq 0 ]; then
    echo "  [ERROR] No clean FASTQ files found in ${CLEAN_DIR}" >&2
    exit 1
fi

for reads_file in "${READ_FILES[@]}"; do
    [[ -f "$reads_file" ]] || continue
    filename="$(basename "$reads_file")"

    sample_name="$filename"
    sample_name="${sample_name%_clean.fastq.gz}"
    sample_name="${sample_name%_clean.fq.gz}"
    sample_name="${sample_name%.fastq.gz}"
    sample_name="${sample_name%.fq.gz}"
    sample_name="${sample_name%.fastq}"
    sample_name="${sample_name%.fq}"

    echo "=================================================="
    echo "Processing Nanopore Sample: ${sample_name}"
    echo "Input Reads: ${filename}"
    echo "=================================================="

    SAMPLE_BASE_OUT_DIR="${ASSEMBLY_INTER_DIR}/${sample_name}"
    mkdir -p "${SAMPLE_BASE_OUT_DIR}"
    cd "${SAMPLE_BASE_OUT_DIR}"

    # === Step 1: Initial alignment against Merged Reference ===
    echo "=== Step 1: Initial minimap2 alignment against Merged Reference ==="
    minimap2 -ax map-ont -t "${THREADS}" "${MERGED_REF}" "${reads_file}" 2>/dev/null | \
        samtools view -bS - | \
        samtools sort -@ "${THREADS}" -o initial_align.bam
    samtools index initial_align.bam

    # 計算各 contig mapped reads（第 3 欄）及樣本總 mapped reads
    total_mapped_reads=$(samtools idxstats initial_align.bam | awk '$1 != "*" {sum += $3} END {print sum+0}')

    if [[ "${total_mapped_reads}" -eq 0 ]]; then
        echo "  [WARNING] No mapped reads found against merged reference for ${sample_name}. Skipping."
        echo -e "${sample_name}\tNONE\t0\t0\t0.000000\tNO_MAPPED_READS" >> "${MAPPING_FILE}"
        cd "${PROJECT_ROOT}"
        continue
    fi

    echo "Total mapped reads in ${sample_name}: ${total_mapped_reads}"

    # 篩選出比例 > ABUNDANCE_THRESHOLD 的所有 contig（依 mapped reads 由高到低排序）
    SELECTED_TARGETS=()
    while IFS=$'\t' read -r ctg_name ctg_len ctg_mapped ctg_unmapped; do
        [[ "$ctg_name" == "*" ]] && continue
        [[ "$ctg_mapped" -le 0 ]] && continue

        is_selected=$(awk -v m="${ctg_mapped}" -v tot="${total_mapped_reads}" -v th="${ABUNDANCE_THRESHOLD}" '
            BEGIN {
                prop = m / tot;
                if (prop > th) print "YES"; else print "NO";
            }
        ')
        prop_formatted=$(awk -v m="${ctg_mapped}" -v tot="${total_mapped_reads}" 'BEGIN {printf "%.6f", m / tot}')

        if [[ "${is_selected}" == "YES" ]]; then
            echo "  [SELECTED] Contig: ${ctg_name} | Mapped: ${ctg_mapped}/${total_mapped_reads} (${prop_formatted})"
            echo -e "${sample_name}\t${ctg_name}\t${ctg_mapped}\t${total_mapped_reads}\t${prop_formatted}\tSELECTED" >> "${MAPPING_FILE}"
            SELECTED_TARGETS+=("${ctg_name}")
        else
            echo "  [SKIPPED ] Contig: ${ctg_name} | Mapped: ${ctg_mapped}/${total_mapped_reads} (${prop_formatted} <= ${ABUNDANCE_THRESHOLD})"
            echo -e "${sample_name}\t${ctg_name}\t${ctg_mapped}\t${total_mapped_reads}\t${prop_formatted}\tBELOW_THRESHOLD" >> "${MAPPING_FILE}"
        fi
    done < <(samtools idxstats initial_align.bam | awk '$1 != "*" && $3 > 0 {print $0}' | sort -k3,3nr)

    if [ ${#SELECTED_TARGETS[@]} -eq 0 ]; then
        echo "  [WARNING] No reference contig exceeded ${ABUNDANCE_THRESHOLD} threshold for ${sample_name}."
        cd "${PROJECT_ROOT}"
        continue
    fi

    echo "Found ${#SELECTED_TARGETS[@]} target contig(s) > ${ABUNDANCE_THRESHOLD} for ${sample_name}."

    # === Step 2: 對每個通過門檻的 Contig 分別進行迭代組裝與變異偵測 ===
    for target_contig in "${SELECTED_TARGETS[@]}"; do
        safe_contig="$(printf '%s' "${target_contig}" | tr -c 'A-Za-z0-9._-' '_')"
        target_tag="${sample_name}__${safe_contig}"
        TARGET_WORK_DIR="${SAMPLE_BASE_OUT_DIR}/${safe_contig}"

        mkdir -p "${TARGET_WORK_DIR}"
        cd "${TARGET_WORK_DIR}"

        echo "--------------------------------------------------"
        echo "Target Assembly -> Sample: ${sample_name} | Contig: ${target_contig}"
        echo "--------------------------------------------------"

        CURRENT_REF="${TEMP_REF_DIR}/${target_tag}_iter0.fasta"
        if ! samtools faidx "${MERGED_REF}" "${target_contig}" > "${CURRENT_REF}" || [[ ! -s "${CURRENT_REF}" ]]; then
            echo "  [ERROR] Failed to extract contig '${target_contig}' from ${MERGED_REF}." >&2
            continue
        fi

        # 維持通用標頭格式：>target_contig
        sed -i "s/^>.*/>${target_contig}/" "${CURRENT_REF}"
        samtools faidx "${CURRENT_REF}"

        PREV_VCF_HASH=""
        FINAL_CONSENSUS=""
        FINAL_VCF=""

        for ((i=1; i<=MAX_ITERATIONS; i++)); do
            echo "  >>> [${target_contig}] Iteration ${i}/${MAX_ITERATIONS}..."

            iter_bam="align_iter_${i}.bam"
            raw_vcf="raw_calls_iter_${i}.vcf.gz"
            iter_vcf="calls_iter_${i}.vcf.gz"
            iter_consensus="consensus_iter_${i}.fasta"

            minimap2 -ax map-ont -t "${THREADS}" \
                -R "@RG\tID:${target_tag}\tSM:${sample_name}\tPL:ONT" \
                "${CURRENT_REF}" "${reads_file}" 2>/dev/null | \
                samtools view -bS - | \
                samtools sort -@ "${THREADS}" -o "${iter_bam}"
            samtools index "${iter_bam}"

            bcftools mpileup -f "${CURRENT_REF}" "${iter_bam}" | \
                bcftools call -mv -Oz -o "${raw_vcf}"
            bcftools index "${raw_vcf}"

            ref_length=$(awk -v ctg="${target_contig}" '$1 == ctg {print $2; exit}' "${CURRENT_REF}.fai")
            if [[ -z "${ref_length}" ]]; then
                ref_length=$(samtools faidx "${CURRENT_REF}" "${target_contig}" | tail -n +2 | tr -d '\n' | wc -c)
            fi

            contig_line="##contig=<ID=${target_contig},length=${ref_length}>"
            bcftools view -h "${raw_vcf}" | awk -v cline="${contig_line}" '
                /^##contig=/ && !inserted { print cline; inserted=1 }
                /^#CHROM/ && !inserted { print cline; inserted=1 }
                { print }
            ' > "full_header_${i}.vcf"

            bcftools reheader -h "full_header_${i}.vcf" "${raw_vcf}" | \
                bcftools sort -Oz -o "${iter_vcf}"
            bcftools index "${iter_vcf}"

            bcftools consensus -f "${CURRENT_REF}" "${iter_vcf}" > "${iter_consensus}"
            sed -i "s/^>.*/>${target_contig}/" "${iter_consensus}"

            # 4. Convergence Check（先匯出變異列再計算 md5，避免管線狀態碼干擾）
            bcftools view -H "${iter_vcf}" > "variants_only_${i}.txt"
            curr_vcf_hash=$(md5sum "variants_only_${i}.txt" | awk '{print $1}')

            if [[ "${curr_vcf_hash}" == "${PREV_VCF_HASH}" ]]; then
                echo "  [INFO] [${target_contig}] Convergence reached at iteration ${i}."
                FINAL_CONSENSUS="${iter_consensus}"
                FINAL_VCF="${iter_vcf}"
                break
            fi

            PREV_VCF_HASH="${curr_vcf_hash}"
            FINAL_CONSENSUS="${iter_consensus}"
            FINAL_VCF="${iter_vcf}"

            if [ $i -lt ${MAX_ITERATIONS} ]; then
                NEXT_REF="${TEMP_REF_DIR}/${target_tag}_iter${i}.fasta"
                cp "${iter_consensus}" "${NEXT_REF}"
                samtools faidx "${NEXT_REF}"
                CURRENT_REF="${NEXT_REF}"
            fi
        done

        cp "${FINAL_CONSENSUS}" "${ASSEMBLY_FASTA_DIR}/${target_tag}_consensus.fasta"
        cp "${FINAL_VCF}" "${ASSEMBLY_VC_DIR}/${target_tag}.vcf.gz"
        cp "${FINAL_VCF}.csi" "${ASSEMBLY_VC_DIR}/${target_tag}.vcf.gz.csi"

        echo "  [SUCCESS] Exported: ${ASSEMBLY_FASTA_DIR}/${target_tag}_consensus.fasta"
    done

    cd "${PROJECT_ROOT}"
    echo "=== Finished processing all selected targets for: ${sample_name} ==="
done

echo "=================================================="
echo "=== All Multi-Target Iterative Assemblies Completed ==="
echo "Consensus FASTA 目錄: ${ASSEMBLY_FASTA_DIR}"
echo "VCF 變異位點目錄: ${ASSEMBLY_VC_DIR}"
echo "比例與篩選紀錄總表: ${MAPPING_FILE}"
echo "=================================================="