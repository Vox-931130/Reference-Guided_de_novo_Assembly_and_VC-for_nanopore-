# Reference-Guided_de_novo_Assembly_and_VC-for_nanopore-
這是一套針對 **Oxford Nanopore 長讀長定序資料**所設計的自動化生資分析主控與模組化流程，核心任務是完成**資料前處理、參考基因組準備、多目標（豐度 > 3%）迭代組裝與變異位點偵測、後處理品管，以及全流程完整性稽核**。

整套程式碼以 `main_2.sh` 作為總調度入口，串聯 `06_Code/` 下的設定檔與各階段腳本，並將執行日誌同時輸出至終端機與 `05_Report/05-3_Logs/pipeline_main.log`。

---

### 一、 主控流程與各階段模組作用

| 階段 / 角色 | 對應腳本 | 主要作用 |
| --- | --- | --- |
| **總控入口** | `main_2.sh` | 解析專案根目錄與 `06_Code/` 路徑、啟用嚴格錯誤檢查（`set -Eeuo pipefail`）、記錄總日誌，並依序呼叫各階段腳本；在階段五會逐一比對共識序列、最後一輪 BAM 與 VCF 後傳入 `post_processing.sh`。

 |
| **全域設定** | `config.sh` | 集中定義專案各層級資料夾路徑（`01_Data_FASTQ` 至 `05_Report`）、執行緒數（預設 `8`）與 ONT 過濾/比對預設門檻（`MIN_READ_LEN=200`、`MIN_QUAL=10`、`MIN_MAP_LEN=200`），並自動建立所需目錄。

 |
| **階段一：環境預檢** | `env_check.sh` | 檢查原始碼與目錄讀寫權限、確認必要生資工具（`NanoPlot`、`chopper`、`minimap2`、`samtools`、`bcftools`）是否存在、檢查磁碟剩餘空間（建議 20 GB 以上），並記錄版本與 Git 狀態至 `05-2_Version_History`。

 |
| **階段二：長讀長過濾** | `nanopore_filtering.sh` | 掃描 `01_Data_FASTQ` 中的 FASTQ/FASTQ.GZ 檔案，呼叫 `chopper` 依最低品質分數（`-q`）與最短讀長（`-l`）過濾，輸出清洗後的 `*_clean.fastq.gz` 至 `02_Clean_FASTQ` 並記錄檔案位置。

 |
| **階段三：參考庫建置** | `ref_prepare.sh` | 讀取 `03-2_Reference_Data(FASTA)` 中的參考序列檔案，合併為單一 `reference.fasta`（置於 `03-1_Merged_Reference(FASTA)`），並建立 `samtools faidx` 與 `minimap2 -x map-ont`（`.mmi`）索引。

 |
| **階段四：迭代組裝與變異偵測** | `iterative_assembly.sh` | 先以 `minimap2` 將清洗後 reads 比對至合併參考基因組並計算各 contig 佔比，篩選出比例大於 `ABUNDANCE_THRESHOLD`（預設 `0.03`，即 `> 3%`）的目標 contig（結果寫入 `sample_reference_mapping.tsv`）；接著針對每個目標執行最多 `MAX_ITERATIONS`（預設 `3`）輪的比對、`bcftools mpileup/call` 變異呼叫與共識序列更新，當變異清單雜湊值收斂時提前停止，最後匯出共識 FASTA 與 VCF。

 |
| **階段五：後處理標準化** | `post_processing.sh` | 接收共識 FASTA、BAM 與 VCF，進行 FASTA 標頭標準化與建索、驗證三者 Contig ID 一致性、計算定序深度與覆蓋廣度摘要，並依 `QUAL` 門檻篩選 VCF 產生 `Manifest.log`。

 |
| **階段六：完整性稽核** | `validation_check.sh` | 稽核合併參考基因組長度與鹼基組成、清洗後 FASTQ 讀數、組裝相關 BAM 的 `flagstat` 與平均覆蓋深度，以及 `04-1_Merged_FASTA_files` 中共識序列長度，輸出稽核報告至 `05-3_Logs`。

 |

---

### 二、 關鍵設計與實作特色

* **路徑與目錄契約一致：** 各腳本皆透過 `BASH_SOURCE[0]` 推導專案根目錄，並以 `01_` 至 `05_` 編號資料夾串接上下游輸入輸出，降低從不同工作目錄執行時出錯的風險。


* **多目標與收斂式迭代更新：** `iterative_assembly.sh` 不只挑單一最高豐度參考序列，而是針對所有超過 3% 門檻的 contig 獨立進行迭代組裝，並以 `md5sum` 比對變異位點是否不再變化來判斷收斂。


* **一致性與可追溯性防護：** `post_processing.sh` 在後處理前會先核對 FASTA、BAM 與 VCF 的序列編號是否吻合；`env_check.sh` 與 `validation_check.sh` 則分別在起點與終點留下版本、磁碟與數據量紀錄。



---

### 三、 閱讀程式碼時可留意的小細節

* `env_check.sh` 的版本查詢 `case` 區塊中列出了 `filtlong`、`flye`、`medaka` 等工具名稱，但實際檢查清單 `REQUIRED_TOOLS` 目前為 `("NanoPlot" "chopper" "minimap2" "samtools" "bcftools")`，若後續有調整依賴工具可一併對齊。


* `config.sh` 中有設定 `MIN_MAP_LEN=200`，目前在提供的腳本片段中尚未直接被呼叫，若後續要加入比對長度過濾可在此延伸使用。
