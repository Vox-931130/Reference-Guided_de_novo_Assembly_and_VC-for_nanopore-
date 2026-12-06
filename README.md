```markdown
# Nanopore Viral Iterative Assembly & Variant Calling Pipeline

一套用於 **Oxford Nanopore 長讀長定序資料** 的自動化生資分析流程，涵蓋環境預檢、長讀長品質與長度過濾、參考基因組合併與建索、多目標（豐度 > 3%）迭代組裝與變異位點偵測、後處理標準化，以及全流程完整性稽核。

---

## 目錄結構

專案以主控腳本 `main_2.sh` 搭配 `06_Code/` 模組運作，執行時會依相對路徑自動建立或對齊 `01_` 至 `05_` 目錄：

```text
<專案根目錄>/
├── main.sh
├── README.md
├── sample_reference_mapping.tsv          # 執行階段四後產生
├── 01_Data_FASTQ/                        # 放入原始 Nanopore FASTQ / FASTQ.GZ 檔
├── 02_Clean_FASTQ/                       # 過濾後的 *_clean.fastq.gz
├── 03_Reference/
│   ├── 03-1_Merged_Reference(FASTA)/     # 合併後的 reference.fasta 與索引
│   ├── 03-2_Reference_Data(FASTA)/     # 放入輸入參考基因組 FASTA/FA/FNA 檔
│   └── 03-3_Temp_Selected_Ref/         # 迭代組裝暫存參考序列
├── 04_Assembly(FASTA_and_FASTQ)/
│   ├── 04-1_Merged_FASTA_files/          # 各目標最終共識序列 (*_consensus.fasta)
│   ├── 04-2_Intermediate_product/        # 各樣本與 contig 中間比對/VCF/共識檔
│   ├── 04-3_VC/                          # 各目標最終變異位點檔案 (*.vcf.gz)
│   └── 04-4_Post_Processing/             # 後處理標準化、深度 QC 與篩選後 VCF
├── 05_Report/
│   ├── 05-1_All_sample_location/         # 清洗後樣本與參考檔位置紀錄
│   ├── 05-2_Version_History/             # 環境與版本稽核紀錄
│   └── 05-3_Logs/                        # 總日誌與各階段執行/稽核日誌
└── 06_Code/
    ├── config.sh
    ├── env_check.sh
    ├── nanopore_filtering.sh
    ├── ref_prepare.sh
    ├── iterative_assembly.sh
    ├── post_processing.sh
    └── validation_check.sh

```

---

## 依賴工具

在執行流程前，請確保系統環境（`PATH` 或 Conda/虛擬環境）已安裝下列工具：

* `chopper`（Nanopore 讀長與品質過濾）
* `minimap2`（ONT 長讀長比對與建索）
* `samtools`（BAM 排序、建索、序列擷取與深度統計）
* `bcftools`（變異位點呼叫、重新標頭、篩選與建索）
* `NanoPlot`（由 `env_check.sh` 進行依賴檢查）

---

## 快速開始

1. **放入輸入檔案**
* 將原始定序檔案（`.fastq`、`.fq`、`.fastq.gz`、`.fq.gz`）放入 `01_Data_FASTQ/`。
* 將參考基因組檔案（`.fasta`、`.fa`、`.fna`）放入 `03_Reference/03-2_Reference_Data(FASTA)/`。


2. **調整設定（選用）**
* 編輯 `06_Code/config.sh` 調整 `THREADS`、過濾參數（`MIN_READ_LEN`、`MIN_QUAL`、`MIN_MAP_LEN`）或目錄路徑。


3. **執行完整流程**
```bash
bash main_2.sh

```



---

## 各階段流程說明

| 階段 | 腳本 | 功能摘要 |
| --- | --- | --- |
| 主控入口 | `main_2.sh` | 啟用 `set -Eeuo pipefail`，解析專案根目錄，將輸出寫入 `05_Report/05-3_Logs/pipeline_main.log`，並依序呼叫各階段腳本；於階段五逐一比對共識 FASTA、最後一輪 BAM 與 VCF 後呼叫 `post_processing.sh`。 |
| 全域設定 | `06_Code/config.sh` | 定義專案路徑、執行緒數（預設 `8`）與 ONT 過濾門檻，並建立必要資料夾。 |
| Stage 1 | `06_Code/env_check.sh` | 檢查程式碼樹、目錄讀寫權限、必要工具與磁碟可用空間（建議 20 GB 以上），並輸出版本與 Git 狀態至 `05_Report/05-2_Version_History/`。 |
| Stage 2 | `06_Code/nanopore_filtering.sh` | 掃描 `01_Data_FASTQ/`，使用 `chopper` 進行品質與長度過濾，輸出 `*_clean.fastq.gz` 至 `02_Clean_FASTQ/`。 |
| Stage 3 | `06_Code/ref_prepare.sh` | 合併 `03-2_Reference_Data(FASTA)/` 的參考序列為 `03_Reference/03-1_Merged_Reference(FASTA)/reference.fasta`，並建立 `samtools faidx` 與 `minimap2 -x map-ont`（`.mmi`）索引。 |
| Stage 4 | `06_Code/iterative_assembly.sh` | 將清洗後 reads 比對至合併參考基因組，篩選比例大於 `ABUNDANCE_THRESHOLD`（預設 `0.03`，即 `> 3%`）的 contig（記錄於 `sample_reference_mapping.tsv`），並對各目標執行最多 `MAX_ITERATIONS`（預設 `3`）輪疊代比對、變異呼叫與共識更新（變異雜湊收斂即提前停止）。 |
| Stage 5 | `06_Code/post_processing.sh` | 標準化 FASTA 標頭並建索、驗證 FASTA / BAM / VCF 的 Contig ID 一致性、計算定序深度與覆蓋廣度摘要，並依 `QUAL` 門檻篩選 VCF 產出 `Manifest.log`。 |
| Stage 6 | `06_Code/validation_check.sh` | 稽核合併參考基因組長度與鹼基組成、清洗後 FASTQ 讀數、BAM `flagstat` 與平均覆蓋深度，以及共識 FASTA 長度，寫入稽核報告至 `05_Report/05-3_Logs/`。 |

---

## 注意事項

* **跨電腦與目錄移轉：** 腳本多使用 `BASH_SOURCE[0]` 推導專案根目錄，只要維持 `main_2.sh` 在根目錄、各子腳本在 `06_Code/` 且相對目錄結構不變，通常可在不同電腦或路徑下執行；但須確保目標機器已安裝對應生資工具並具備足夠磁碟空間。
* **上傳 GitHub：** 建議僅上傳程式碼與說明文件，避免將大型定序資料（`.fastq.gz`、`.bam`、`.vcf.gz`）、索引檔或執行日誌直接上傳至儲存庫。

```

```
