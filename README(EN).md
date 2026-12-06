```markdown
# Nanopore Viral Iterative Assembly & Variant Calling Pipeline

An automated bioinformatics workflow for **Oxford Nanopore long-read sequencing data**, covering environment preflight checks, read quality and length filtering, reference genome merging and indexing, multi-target (> 3% abundance) iterative assembly and variant calling, post-processing normalization, and end-to-end computational integrity auditing.

---

## Directory Structure

The pipeline is orchestrated by `main_2.sh` together with modular scripts in `06_Code/`, creating or aligning numbered project directories (`01_` through `05_`) automatically from relative paths:

```text
<project_root>/
├── main_2.sh
├── README(EN).md
├── sample_reference_mapping.tsv          # Generated during Stage 4
├── 01_Data_FASTQ/                        # Input raw Nanopore FASTQ / FASTQ.GZ files
├── 02_Clean_FASTQ/                       # Filtered *_clean.fastq.gz outputs
├── 03_Reference/
│   ├── 03-1_Merged_Reference(FASTA)/     # Merged reference.fasta and indices
│   ├── 03-2_Reference_Data(FASTA)/     # Input reference FASTA/FA/FNA files
│   └── 03-3_Temp_Selected_Ref/         # Temporary per-iteration reference sequences
├── 04_Assembly(FASTA_and_FASTQ)/
│   ├── 04-1_Merged_FASTA_files/          # Final consensus sequences (*_consensus.fasta)
│   ├── 04-2_Intermediate_product/        # Per-sample and per-contig intermediate files
│   ├── 04-3_VC/                          # Final variant call files (*.vcf.gz)
│   └── 04-4_Post_Processing/             # Normalized FASTAs, depth QC, and filtered VCFs
├── 05_Report/
│   ├── 05-1_All_sample_location/         # Clean read and reference location logs
│   ├── 05-2_Version_History/             # Environment and version provenance records
│   └── 05-3_Logs/                        # Master, stage, and audit log files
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

## Dependencies

Before running the pipeline, make sure the following tools are available in your `PATH` or active environment:

* `chopper` (Nanopore read quality and length filtering)
* `minimap2` (ONT long-read alignment and indexing)
* `samtools` (BAM sorting, indexing, subsequence extraction, and depth calculation)
* `bcftools` (variant calling, header updates, filtering, and indexing)
* `NanoPlot` (checked during `env_check.sh`)

---

## Quick Start

1. **Place Input Files**
* Put raw sequencing files (`.fastq`, `.fq`, `.fastq.gz`, `.fq.gz`) into `01_Data_FASTQ/`.
* Put reference genome files (`.fasta`, `.fa`, `.fna`) into `03_Reference/03-2_Reference_Data(FASTA)/`.


2. **Configure Parameters (Optional)**
* Edit `06_Code/config.sh` to adjust `THREADS`, filtering thresholds (`MIN_READ_LEN`, `MIN_QUAL`, `MIN_MAP_LEN`), or directory paths.


3. **Run the Pipeline**
```bash
bash main_2.sh

```



---

## Pipeline Stages

| Stage | Script | Summary |
| --- | --- | --- |
| Master Entry | `main_2.sh` | Enables `set -Eeuo pipefail`, resolves the project root, mirrors output to `05_Report/05-3_Logs/pipeline_main.log`, runs each stage script in order, and invokes `post_processing.sh` in Stage 5 for each consensus FASTA matched with its final BAM and VCF. |
| Global Config | `06_Code/config.sh` | Defines project paths, thread count (default `8`), and ONT filtering defaults, while creating required directories. |
| Stage 1 | `06_Code/env_check.sh` | Validates source tree integrity, directory write permissions, required tools, and free disk space (20 GB recommended), recording version and Git provenance under `05_Report/05-2_Version_History/`. |
| Stage 2 | `06_Code/nanopore_filtering.sh` | Scans `01_Data_FASTQ/` and runs `chopper` to filter reads by quality and length, writing `*_clean.fastq.gz` to `02_Clean_FASTQ/`. |
| Stage 3 | `06_Code/ref_prepare.sh` | Concatenates reference sequences from `03-2_Reference_Data(FASTA)/` into `03_Reference/03-1_Merged_Reference(FASTA)/reference.fasta` and builds `samtools faidx` and `minimap2 -x map-ont` (`.mmi`) indices. |
| Stage 4 | `06_Code/iterative_assembly.sh` | Aligns clean reads against the merged reference, selects contigs above `ABUNDANCE_THRESHOLD` (default `0.03`, i.e., `> 3%`, logged in `sample_reference_mapping.tsv`), and runs up to `MAX_ITERATIONS` (default `3`) rounds of alignment, variant calling, and consensus updating (stopping early when variant hashes converge). |
| Stage 5 | `06_Code/post_processing.sh` | Normalizes and indexes FASTA headers, verifies Contig ID consistency across FASTA, BAM, and VCF, computes coverage depth and breadth metrics, filters VCF records by `QUAL`, and writes `Manifest.log`. |
| Stage 6 | `06_Code/validation_check.sh` | Audits merged reference length and base composition, clean FASTQ read counts, BAM `flagstat` and mean coverage depth, and consensus FASTA lengths, saving an audit log under `05_Report/05-3_Logs/`. |

---

## Notes

* **Portability Across Machines:** Most scripts derive the project root via `BASH_SOURCE[0]`, so keeping `main_2.sh` at the root, sub-scripts under `06_Code/`, and the relative folder layout intact allows moving across directories or machines—provided required bioinformatics tools and sufficient disk space are available.
* **Uploading to GitHub:** Upload scripts and documentation rather than large sequencing files (`.fastq.gz`, `.bam`, `.vcf.gz`), index files, or execution logs.

```

```
