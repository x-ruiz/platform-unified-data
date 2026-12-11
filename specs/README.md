# Specs

Specs are decision records: once `Implemented` they are frozen. A later change is a new spec that declares `Supersedes: NN §x`, and references only ever point to older specs. This file is the living map of what exists and what is planned.

## Index

<!-- spec-index:start -->
<!-- Generated from spec headers. Do not edit this block by hand. -->
| Spec | Title | Status | Depends On | Supersedes |
| :--- | :--- | :--- | :--- | :--- |
| [01](./01_platform_module_setup.md) | Platform Module Setup & Ownership Model | `Approved` | — | — |
| [02](./02_github_actions_cicd.md) | GitHub Actions GitOps CI/CD & Tag-Based Promotion | `Approved` | 01 | — |
| [03](./03_data_lakehouse_architecture.md) | GCP Data Lakehouse Reference Architecture | `Approved` | 01, 02 | — |
| [04](./04_lakehouse_platform_extension.md) | Lakehouse Platform Extension (APIs, BigLake Catalog & BigQuery Connection) | `Implemented` | 01, 03 | — |
| [05](./05_domain_bronze_layer.md) | Domain Manifest, Env Promotion & Bronze Storage Layer | `Implemented` | 01, 02, 03, 04 | — |
| [06](./06_domain_manifest_promotion.md) | Domain Manifest Promotion Workflow & PR Gate | `Implemented` | 02, 03, 05 | — |
<!-- spec-index:end -->

## Roadmap

Planned Mini-Specs implementing the Spec 03 reference architecture (section numbers refer to Spec 03). Hand-maintained; update this table, not the specs, as plans change.

| Spec | Title | Delivers |
| :--- | :--- | :--- |
| `04` | Lakehouse platform extension | Lakehouse APIs, catalog root bucket, BigLake REST catalog (`bronze`), BQ connection |
| `05` | Domain manifest, env promotion & Bronze storage | Cloud-agnostic `domain.yaml` schema, sibling `infra/envs/<env>/{platform,domains}/` units, unit-scoped CI & `udp-promote-stack.yml` (`unit=domains`), per-domain buckets & bucket IAM |
| `06` | [Domain manifest promotion workflow & PR gate](./06_domain_manifest_promotion.md) | Dispatch-only `domain.yaml` promotion (`dev → uat → prod`), shared preflight, PR-check parity & release gate |
| `07` | [Lakehouse DDL service account](./07_lakehouse_ddl_service_account.md) | `sa-lakehouse-ddl` per env in the platform stack: BigLake Editor, `main`-only WIF binding, derived email and warehouse |
| `08` | [Lakehouse namespace pipeline](./08_lakehouse_namespace_pipeline.md) | Stage 2 namespaces: per-env `udp-apply.yml` job after platform and domains, `sdk-lakehouse` `create-namespace` per `domain.yaml` |
| `09` | [Single-environment deployment runs](./09_single_env_deploy_runs.md) | One env per `udp-apply.yml` run, one job (platform → domains → namespaces); a promotion merge deploys its env |
| `10` | Bronze DDL (`sdk-lakehouse`) | `table.yaml` contract (`table.schema.json`, required descriptions, pre-commit gate), then Stage 2 table creation via BigLake REST + compat check (`table.proto` later) |
| `11` | Batch ingestion framework | Cloud Run job contract, `raw/` + `quarantine/` layout, Cloud Scheduler triggers |
| `12` | Streaming ingestion (opt-in) | Pub/Sub schemas, DLQ, Iceberg streaming delivery (`enable_streaming`) |
| `13` | Silver/Gold view deploy & governance | Stage 3 view deployer, `REQ-12` CI gates, `REQ-09` materialization register |
| `14` | Maintenance, DQ & alerting | Scheduled compaction/expiry (`>= 72h` orphan retention), runtime DQ, domain alerts |
| `15` | Project-level Lakehouse IAM & domain datasets | Remaining §4.4 principals, domain isolation, authorized-view wiring, `CODEOWNERS` check, `silver_`/`gold_` BQ datasets |
