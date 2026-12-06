#!/usr/bin/env bash

# ==============================================================================
# Pipeline Main Entry Script (Nanopore)
# Description: Master script to orchestrate all Nanopore pipeline stages
#              located in 06_Code/.
# ==============================================================================

set -Eeuo pipefail

# 1. 解析專案根目錄與程式碼目錄（支援從任何工作目錄執行）
MAIN_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${MAIN_SCRIPT_DIR}"
CODE_DIR="${PROJECT_ROOT}/06_Code"

# 2. 建立並設定日誌儲存路徑（對齊 05_Report/05-3_Logs）
LOG_DIR="${PROJECT_ROOT}/05_Report/05-3_Logs"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/pipeline_main.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Nanopore Pipeline Started ==="
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] Project Root: ${PROJECT_ROOT}"
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] Code Dir    : ${CODE_DIR}"

# 3. 引入全域設定檔
CONFIG_PATH="${CODE_DIR}/config.sh"
if [[ -f "${CONFIG_PATH}" ]]; then
    # shellcheck source=/dev/null
    source "${CONFIG_PATH}"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] Loaded config from ${CONFIG_PATH}"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARNING] config.sh not found, continuing with defaults..."
fi

THREADS="${THREADS:-4}"
ASSEMBLY_BASE_DIR="${ASSEMBLY_BASE_DIR:-${PROJECT_ROOT}/04_Assembly(FASTA_and_FASTQ)}"
ASSEMBLY_FASTA_DIR="${ASSEMBLY_FASTA_DIR:-${ASSEMBLY_BASE_DIR}/04-1_Merged_FASTA_files}"
ASSEMBLY_INTER_DIR="${OUTPUT_DIR:-${ASSEMBLY_BASE_DIR}/04-2_Intermediate_product}"
ASSEMBLY_VC_DIR="${ASSEMBLY_BASE_DIR}/04-3_VC"
POST_PROC_OUT_DIR="${ASSEMBLY_BASE_DIR}/04-4_Post_Processing"

# 4. 階段一：執行環境與前置依賴檢查
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 1: Environment Preflight Check ==="
if [[ -f "${CODE_DIR}/env_check.sh" ]]; then
    bash "${CODE_DIR}/env_check.sh"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] env_check.sh not found in ${CODE_DIR}/"
    exit 1
fi

# 5. 階段二：Nanopore 長讀長品質與長度過濾
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 2: Nanopore Quality & Length Filtering ==="
FILTER_SCRIPT="${CODE_DIR}/nanopore_filtering.sh"
if [[ -f "${FILTER_SCRIPT}" ]]; then
    bash "${FILTER_SCRIPT}"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] nanopore_filtering.sh not found in ${CODE_DIR}/"
    exit 1
fi

# 6. 階段三：參考基因庫準備與索引建立
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 3: Reference Genome Preparation & Indexing ==="
if [[ -f "${CODE_DIR}/ref_prepare.sh" ]]; then
    bash "${CODE_DIR}/ref_prepare.sh"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] ref_prepare.sh not found in ${CODE_DIR}/"
    exit 1
fi

# 7. 階段四：多目標 (>3%) 疊代組裝與變異位點分析
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 4: Multi-Target Iterative Assembly & Variant Calling ==="
if [[ -f "${CODE_DIR}/iterative_assembly.sh" ]]; then
    bash "${CODE_DIR}/iterative_assembly.sh"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] iterative_assembly.sh not found in ${CODE_DIR}/"
    exit 1
fi

# 8. 階段五：後處理與標準化
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 5: Post-Processing & Normalization ==="
if [[ -f "${CODE_DIR}/post_processing.sh" ]]; then
    shopt -s nullglob
    CONSENSUS_LIST=("${ASSEMBLY_FASTA_DIR}"/*_consensus.fasta)
    shopt -u nullglob

    if [ ${#CONSENSUS_LIST[@]} -eq 0 ]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARNING] No consensus FASTA files found in ${ASSEMBLY_FASTA_DIR}, skipping post-processing."
    else
        for fa_file in "${CONSENSUS_LIST[@]}"; do
            fa_base="$(basename "${fa_file}")"
            target_tag="${fa_base%_consensus.fasta}"
            vcf_file="${ASSEMBLY_VC_DIR}/${target_tag}.vcf.gz"

            # target_tag 格式為 ${sample_name}__${safe_contig}
            if [[ "${target_tag}" == *"__"* ]]; then
                sample_part="${target_tag%%__*}"
                contig_part="${target_tag#*__}"
                work_dir="${ASSEMBLY_INTER_DIR}/${sample_part}/${contig_part}"
            else
                work_dir="${ASSEMBLY_INTER_DIR}/${target_tag}"
            fi

            # 尋找該目標最後一輪迭代產出的 BAM
            last_bam=""
            if [[ -d "${work_dir}" ]]; then
                last_bam="$(ls -1 "${work_dir}"/align_iter_*.bam 2>/dev/null | sort -V | tail -n1 || true)"
            fi

            if [[ -n "${last_bam}" && -f "${last_bam}" && -f "${vcf_file}" ]]; then
                target_out_dir="${POST_PROC_OUT_DIR}/${target_tag}"
                echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] Post-processing target: ${target_tag}"
                bash "${CODE_DIR}/post_processing.sh" \
                    -i "${fa_file}" \
                    -b "${last_bam}" \
                    -v "${vcf_file}" \
                    -o "${target_out_dir}" \
                    -t "${THREADS}"
            else
                echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARNING] Missing BAM or VCF for ${target_tag} (BAM: ${last_bam:-N/A}, VCF: ${vcf_file}), skipping."
            fi
        done
    fi
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARNING] post_processing.sh not found in ${CODE_DIR}/, skipping."
fi

# 9. 階段六：全流程計算完整性稽核
echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Stage 6: Computational Integrity Audit ==="
if [[ -f "${CODE_DIR}/validation_check.sh" ]]; then
    bash "${CODE_DIR}/validation_check.sh"
else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [WARNING] validation_check.sh not found, skipping final audit."
fi

echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] === Nanopore Pipeline Completed Successfully ==="