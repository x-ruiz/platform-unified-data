# Unified Data Platform — GCP Foundation (`platform-unified-data`)

OpenTofu + Terragrunt GCP foundation and GitOps platform governed by lifecycle-scoped specs *(Org bootstrap graduated to [x-ruiz/foundation-google-cloud](https://github.com/x-ruiz/foundation-google-cloud))*:
- [Spec 01: Platform Module Setup & Ownership Model](./specs/01_platform_module_setup.md)
- [Spec 02: GitHub Actions GitOps CI/CD & Tag-Based Environment Promotion](./specs/02_github_actions_cicd.md)
- [Spec 03: GCP Data Lakehouse Reference Architecture](./specs/03_data_lakehouse_architecture.md)
- [Spec 04: Lakehouse Platform Extension (APIs, BigLake Catalog & BigQuery Connection)](./specs/04_lakehouse_platform_extension.md)
- [Spec 05: Domain Manifest, Env Promotion & Bronze Storage Layer](./specs/05_domain_bronze_layer.md)
- [Spec 06: Domain Manifest Promotion Workflow & PR Gate](./specs/06_domain_manifest_promotion.md)
- [Spec 07: Lakehouse DDL Service Account](./specs/07_lakehouse_ddl_service_account.md)
- [Spec 08: Lakehouse Namespace Pipeline](./specs/08_lakehouse_namespace_pipeline.md)
- [Spec 09: Single-Environment Deployment Runs](./specs/09_single_env_deploy_runs.md)

## Architecture Overview

- **IaC Engine:** OpenTofu (`>= 1.12.2`, `hashicorp/google ~> 8.10`, `hashicorp/google-beta ~> 8.10`, `hashicorp/random ~> 3.6`) + **Terragrunt** (`TG_TF_PATH=tofu`) with unified sibling units under `infra/envs/<env>/{platform, domains}/` sharing `infra/envs/root.hcl`.
- **Two Isolated Stacks, Zero Local Module Duplication:**
  - `infra/stacks/platform/` (state `envs/<env>`, tag `udp-gcp-vX.Y.Z`): project, VPC, firewalls, opt-in NAT, budget, lakehouse APIs, catalog root bucket, BigLake Iceberg REST catalog `bronze`, and regional BigQuery Cloud Resource connection (`GoogleCloudPlatform/cloud-foundation-fabric` `v60.0.0`, `terraform-google-modules/terraform-google-project-factory` `v18.4.0`).
  - `infra/stacks/domains/` (state `envs/<env>/domains`, tag `udp-domains-vX.Y.Z`): cloud-agnostic `domain.schema.json` (Draft 2020-12) and per-domain hardened Bronze GCS buckets (`raw/`, `quarantine/`, `iceberg/` prefix lifecycle rules and Spec 04 BigLake/BQ Connection SA bucket IAM) driven by per-env `infra/envs/<env>/domains/<domain>/domain.yaml` manifests promoted strictly `dev` → `uat` → `prod` (`prod ⊆ uat ⊆ dev`).
- **Org & Folder Foundation (Graduated):** One-time Org bootstrap (Platform Folder, Seed Project, Cloud KMS-encrypted GCS state bucket, keyless GitHub Actions WIF, and Org/Folder policies) graduated into its own standalone repository: **[x-ruiz/foundation-google-cloud](https://github.com/x-ruiz/foundation-google-cloud)**.
- **Unit-Scoped Keyless GitOps (GitHub Actions + WIF):**
  - `sa-tofu-plan`: Read-only on Folder/Projects/GCS/KMS; runs `terragrunt plan -lock=false` on PRs for **only the `(env, unit)` pairs affected by the diff** (`platform` diffs never trigger `domains`, and `domains` diffs never trigger `platform`).
  - `sa-tofu-apply`: Restricted server-side via WIF attribute condition to `refs/heads/main`; on merge applies **only the affected `(env, unit)` pair(s)** with `platform`-before-`domains` ordering.
- **Dual Promotion Trains:**
  - **Platform stack:** `udp-promote-stack.yml` with `unit=platform` cuts/promotes `udp-gcp-vX.Y.Z` tags into `infra/envs/{uat,prod}/platform/release.yaml`.
  - **Domains stack:** `udp-promote-stack.yml` with `unit=domains` cuts/promotes `udp-domains-vX.Y.Z` tags into `infra/envs/{uat,prod}/domains/release.yaml`. The two trains stay independent (separate tags and concurrency queues).
  - **Domain manifests:** Onboarded in `infra/envs/dev/domains/<domain>/domain.yaml` and promoted `dev` → `uat` → `prod` by `udp-promote-domain.yml` (Spec 06: one domain per run, byte-identical create-or-sync PR). CI guards them with `domain.schema.json`, `scripts/validate_domain_manifests.py`, and the Spec 06 promotion gate (uat/prod copies must match their source env and land only in released envs). The repo's Claude Code skills (`onboard-domain`, `promote-domain`; see [Claude Code Skills](#claude-code-skills)) drive both steps without hand-written YAML.
- **DRY Terragrunt Root (`infra/envs/root.hcl`):**
  - Generates `backend.tf` (`envs/<env>` for `platform`, `envs/<env>/domains` for `domains`), `encryption.tf` (Cloud KMS), and `provider.tf` (env-billed `google`/`google-beta` with `user_project_override = true`, plus seed-billed `google.project_factory` for `platform` only) with zero `.tf` files inside `infra/envs/`.

## Repository Layout

```text
platform-unified-data/
├── .claude/skills/              # Claude Code skills: onboard-domain, promote-domain
├── .github/workflows/           # udp-pr-check · udp-apply · udp-promote-stack · udp-promote-domain · sdd-pr-review
├── infra/
│   ├── stacks/
│   │   ├── platform/            # Project-level & shared stack (tag udp-gcp-vX.Y.Z)
│   │   └── domains/             # Per-domain Bronze buckets + domain.schema.json (tag udp-domains-vX.Y.Z)
│   └── envs/                    # Terragrunt wrappers: root.hcl + dev / uat / prod × platform / domains
├── scripts/                     # Change detection, manifest validation, promotion preflight, repo settings + tests
├── specs/                       # Specs 01–06
└── repo-settings.env.example    # Template for scripts/sync_repo_settings.sh
```

## Local Prerequisites

```bash
brew install opentofu terragrunt trivy terraform-linters/tap/tflint uv
# Plus gcloud CLI and gh CLI for one-time bootstrap:
gcloud auth login && gcloud auth application-default login
gh auth login
```

## Quality & Offline Verification

All static checks, schema/progression checks, security scans, and mocked unit tests run locally with zero GCP credentials or cost:

```bash
# Formatting (OpenTofu + Terragrunt)
tofu fmt -check -recursive infra
terragrunt hcl fmt --check --working-dir infra/envs

# Domain manifest JSON Schema & progression (prod <= uat <= dev)
python3 scripts/validate_domain_manifests.py .
./scripts/test_validate_domain_manifests.sh

# Domain manifest promotion preflight / PR gate (Spec 06)
./scripts/test_domain_promotion_preflight.sh

# Validate Platform & Domains (OpenTofu) and Envs (Terragrunt offline)
tofu -chdir="infra/stacks/platform" init -backend=false
tofu -chdir="infra/stacks/platform" validate
tofu -chdir="infra/stacks/domains" init -backend=false
tofu -chdir="infra/stacks/domains" validate
UDP_GCP_OFFLINE_TEST=true terragrunt validate --non-interactive --working-dir infra/envs/dev/platform
UDP_GCP_OFFLINE_TEST=true terragrunt validate --non-interactive --working-dir infra/envs/dev/domains

# TFLint (Google ruleset)
tflint --init --config="$(pwd)/.tflint.hcl" && tflint --recursive --config="$(pwd)/.tflint.hcl" --chdir=infra

# Trivy IaC security scan (excluding downloaded .terraform / .terragrunt-cache vendor dirs)
trivy config --severity HIGH,CRITICAL --exit-code 1 --skip-dirs '**/.terraform' --skip-dirs '**/.terragrunt-cache' infra

# Mocked unit tests (change detection, Platform & Domains direct + via Terragrunt)
./scripts/test_detect_affected_envs.sh
./scripts/test_sync_repo_settings.sh
tofu -chdir="infra/stacks/platform" test -verbose
tofu -chdir="infra/stacks/domains" test -verbose
UDP_GCP_OFFLINE_TEST=true terragrunt test --non-interactive --working-dir infra/envs/dev/platform -verbose
UDP_GCP_OFFLINE_TEST=true terragrunt test --non-interactive --working-dir infra/envs/dev/domains -verbose
```

## Updating Upstream Module Versions (DRY — Zero Sync Scripts)

Edit the pinned semantic release tag once in [`infra/stacks/platform/module-versions.yaml`](./infra/stacks/platform/module-versions.yaml) or [`infra/stacks/domains/module-versions.yaml`](./infra/stacks/domains/module-versions.yaml). Each stack reads its manifest natively via `yamldecode(file("${path.module}/module-versions.yaml"))` into early-evaluated `locals` (OpenTofu 1.8+ Early Evaluation) so upstream bumps roll out to `dev` only and freeze atomically inside the next `udp-gcp-vX.Y.Z` or `udp-domains-vX.Y.Z` tag.

## Environment Promotion (`dev` → `uat` → `prod`)

| Change | PR Check plans | Applies (Spec 09: a push deploys `dev` only; `uat`/`prod` need a dispatch, one env per run) |
| :--- | :--- | :--- |
| `infra/stacks/platform/**`, `infra/envs/dev/platform/**` | `(dev, platform)` | `dev/platform` |
| `infra/envs/{uat,prod}/platform/**` (incl. `release.yaml`) | `(<env>, platform)` (if released) | `<env>/platform` (dispatch) |
| `infra/stacks/domains/**`, `infra/envs/dev/domains/**` (incl. `domain.yaml`) | `(dev, domains)` | `dev/domains` |
| `infra/envs/{uat,prod}/domains/**` (incl. `domain.yaml`, `release.yaml`) | `(<env>, domains)` (if released) | `<env>/domains` (dispatch) |
| `infra/envs/root.hcl` | Released `platform` then `domains` | `dev` on push (`platform` before `domains`); `uat`/`prod` by dispatch |
| any of the above applied for an env | — | that env's `namespaces` job (after `platform` and `domains`; Spec 08) |
| `scripts/**`, `specs/**`, docs, `udp-promote-stack.yml`, `udp-promote-domain.yml` | none (static checks only) | none |

1. **Develop:** merge feature PRs to `main`; they plan and deploy only the affected `dev` unit (`dev/platform` or `dev/domains`).
2. **Promote stack code (`dev` → `uat` → `prod`):** run **Actions → UDP — Promote Stack** (`udp-promote-stack.yml`) with `unit=platform` (`udp-gcp-vX.Y.Z`) or `unit=domains` (`udp-domains-vX.Y.Z`), first with `promotion=dev-to-uat` (cuts/reuses a tag and opens a 1-line `release.yaml` PR) and then `promotion=uat-to-prod` (reuses the exact `uat` tag).
3. **Deploy `uat`/`prod` (one env per run):** after a promotion PR merges, run **Actions → UDP — Apply** (`udp-apply.yml`) with `target_env` and `target_unit=all` (`platform` → `domains` → `namespaces`), or one unit. A run never chains envs (Spec 09).
4. **Onboard & promote domains:** add `infra/envs/dev/domains/<domain>/domain.yaml` via PR (applies `dev/domains` only). Then run **Actions → UDP — Promote Domain** (`udp-promote-domain.yml`, inputs `domain` + `promotion=dev-to-uat|uat-to-prod`). It copies the manifest byte-for-byte into the next env and opens or updates `promote/domain-<domain>-<env>`; rerun it to sync later dev edits downstream. The target env must have **both** its `platform` and `domains` `release.yaml` pinned to a tag (step 2 first). Never edit uat/prod manifests directly: the PR-check promotion gate rejects copies that differ from their source env. The `onboard-domain` and `promote-domain` skills drive this end to end.
4. **Rollback:** revert the Promotion PR; the 1-line `release.yaml` revert plans and applies the previous tag for that unit only.

> **PR plans always use real remote state:** there's no empty-state fallback. On a never-applied environment, `tofu init` creates an empty `default.tfstate`; the plan SA is allowed to *create* (never overwrite or delete) that object under `envs/` through a conditional grant in [`foundation-google-cloud`](https://github.com/x-ruiz/foundation-google-cloud). If state can't be read (e.g. while IAM changes from a migration are still propagating), the plan job fails. Re-run it once access is restored rather than trusting a plan.
>
> **Promotion PR checks:** The promote workflows open PRs with a short-lived token from the org **CI GitHub App** (`UDP_GCP_CI_APP_ID` + `UDP_GCP_CI_APP_PRIVATE_KEY`), so `udp-pr-check.yml` runs on them automatically. The App and both values are managed as code by [`foundation-google-cloud`](https://github.com/x-ruiz/foundation-google-cloud) (App `x-ruiz-promotion` created with the `github-bot-identity` skill's `promotion` preset; `ci_github_app_dir` tfvars); never set them by hand. Without the App, the workflows fall back to `GITHUB_TOKEN`. That needs **Settings → Actions → Allow GitHub Actions to create and approve pull requests**, and its PRs must be closed and reopened to run checks.
>
> **Local `uat`/`prod` runs:** Terragrunt fetches `${*_git_source}?ref=<tag>` over HTTPS from this repository—run `gh auth setup-git` once, or export `UDP_GCP_PLATFORM_REPO` with an SSH URL (e.g. `git@github.com:<owner>/<repo>.git`). While `release.yaml` is `"unreleased"`, `uat`/`prod` units cannot be planned (CI skips them).

## Claude Code Skills

Repo-local [Claude Code](https://claude.com/claude-code) skills live in [`.claude/skills/`](./.claude/skills/) in this repository. Claude loads them automatically when a request matches, or you can run one as `/<skill-name>`. Each skill wraps a stdlib-only script that also works without Claude.

| Skill | Use it to | Script (run directly if you prefer) | Tests |
| :--- | :--- | :--- | :--- |
| [`onboard-domain`](./.claude/skills/onboard-domain/SKILL.md) | Create `infra/envs/dev/domains/<domain>/domain.yaml` from a short prompt and open the onboarding PR | `scaffold_domain.py <project_dir> onboard --domain … --business-function … --owner-group … --description … [--cost-center …] [--raw-retention-days N] [--enable-streaming]`. Field rules are read from `domain.schema.json`, and it refuses to overwrite. | `test_scaffold_domain.sh` |
| [`promote-domain`](./.claude/skills/promote-domain/SKILL.md) | Promote or sync a domain `dev → uat` or `uat → prod`, then verify the plan and apply | `scripts/domain_promotion_preflight.py check <project_dir> --domain … --to uat\|prod` (shared with CI). The skill then dispatches `udp-promote-domain.yml`; it never copies manifests locally. | `scripts/test_domain_promotion_preflight.sh` (runs in CI) |

```bash
# Run skill-related tests from the repository root
.claude/skills/onboard-domain/scripts/test_scaffold_domain.sh
scripts/test_domain_promotion_preflight.sh
```

## One-Time Org Bootstrap & GitHub Actions Variables

One-time GCP Organization bootstrap (Platform Folder, Seed Project, GCS remote state, Cloud KMS encryption key, keyless WIF, and Org/Folder policies) now lives in **[x-ruiz/foundation-google-cloud](https://github.com/x-ruiz/foundation-google-cloud)**.

The 7 org-owned GitHub Actions repository variables (plus the optional CI GitHub App variable and secret) below are provisioned declaratively by `foundation-google-cloud` for the `unified-data-platform` folder, while the 2 platform/environment-owned variables (`UDP_GCP_DEV_PROJECT_ID`, `UDP_GCP_BUDGET_ALERT_EMAIL`) belong to this repository:

| Variable | Owner | Source |
| :--- | :--- | :--- |
| `UDP_GCP_WIF_PROVIDER` | Org Bootstrap | `foundation-google-cloud` (`wif_provider_name`) |
| `UDP_GCP_PLAN_SA` | Org Bootstrap | `foundation-google-cloud` (`folder_ci_identities["unified-data-platform"].plan_service_account_email`) |
| `UDP_GCP_APPLY_SA` | Org Bootstrap | `foundation-google-cloud` (`folder_ci_identities["unified-data-platform"].apply_service_account_email`) |
| `UDP_GCP_STATE_BUCKET` | Org Bootstrap | `foundation-google-cloud` (`state_bucket_name`) |
| `UDP_GCP_STATE_KMS_KEY_ID` | Org Bootstrap | `foundation-google-cloud` (`kms_key_id`) |
| `UDP_GCP_PLATFORM_FOLDER_ID` | Org Bootstrap | `foundation-google-cloud` (`folder_ids["unified-data-platform"]`) |
| `UDP_GCP_BILLING_ACCOUNT_ID` | Org Bootstrap | `foundation-google-cloud` (`billing_account_id`) |
| `UDP_GCP_CI_APP_ID` (variable) | Org Bootstrap (optional) | `foundation-google-cloud` (`ci_github_app_dir` → `app.json` `app_id`) |
| `UDP_GCP_CI_APP_PRIVATE_KEY` (secret) | Org Bootstrap (optional) | `foundation-google-cloud` (`ci_github_app_dir` → `private-key.pem`) |
| `UDP_GCP_DEV_PROJECT_ID` | Platform Repo | Globally unique `dev` project ID prefix (e.g., `udp-dev-<suffix>`) |
| `UDP_GCP_BUDGET_ALERT_EMAIL` | Platform Repo | Email address for environment billing budget alerts |

## Repository Setup (One-Time, Reproducible)

Every GitHub-side setting is applied by code, so a fresh clone or a rebuilt repository can be configured without hand-run `gh` commands:

| Settings | Applied by | How |
| :--- | :--- | :--- |
| 7 org-owned variables, WIF allowlist, CI App variable + secret | [`foundation-google-cloud`](https://github.com/x-ruiz/foundation-google-cloud) | Set `ci.github_repository: "x-ruiz/platform-unified-data"` in its `folders/unified-data-platform.yaml`, then `tofu apply` |
| `UDP_GCP_DEV_PROJECT_ID`, `UDP_GCP_BUDGET_ALERT_EMAIL` (+ optional uat/prod prefixes), `sdd-review` label | [`scripts/sync_repo_settings.sh`](./scripts/sync_repo_settings.sh) | `cp repo-settings.env.example repo-settings.env`, fill it in (the file is gitignored, so personal values stay local), then `scripts/sync_repo_settings.sh` (`--dry-run` to preview) |
| SDD reviewer secrets (`GEMINI_API_KEY`, `SDD_REVIEWER_APP_*`) | [`sdd-pr-review onboard`](https://github.com/x-ruiz/playground-ai-engineering/blob/main/agents/sdd-pr-reviewer/README.md#setup-onboard-a-repository) (playground-ai-engineering) | `sdd-pr-review onboard --repo x-ruiz/platform-unified-data --apply` |

The `x-ruiz-promotion` (CI) and `x-ruiz-claude` Apps are installed on all repositories, so no installation step is needed.

## Changelog

| Date | Change | Scope / Details |
| :--- | :--- | :--- |
| `2026-12-11` | **Spec 07: `sa-lakehouse-ddl` in the platform stack** | `infra/stacks/platform/lakehouse_ddl.tf` creates `sa-lakehouse-ddl` per env (BigLake Editor + Service Usage Consumer on the env project) with a `main`-only `repository_ref` WIF binding to the org pool. New inputs `wif_pool_name` (derived from `UDP_GCP_WIF_PROVIDER` in `root.hcl`) and `github_repository`, new output `lakehouse_ddl_service_account`, mocked tests. The namespaces job reads `project_id`, `biglake_warehouse_uri` and `lakehouse_ddl_service_account` from the env's platform outputs, so no repository variables are needed. |
| `2026-12-11` | **Spec 09: single-environment deployment runs** | `udp-apply.yml` now deploys exactly one env per run. A push to `main` applies `dev` only and lists affected `uat`/`prod` units in the summary; `uat`/`prod` deploy by dispatch (`target_env`, new `target_unit=all`). Cross-env `needs` between jobs are removed and detection fails if more than one env is selected. Supersedes the cross-env chaining of Spec 02 and Spec 08 `REQ-02`; the roadmap shifts the Bronze DDL spec and later rows by one. |
| `2026-12-11` | **Spec 08: lakehouse namespace pipeline** | `udp-apply.yml` gains `apply-<env>-namespaces` jobs that run after each env's `platform` and `domains` jobs and gate the next env. `scripts/apply_namespaces.sh` calls the pinned `sdk-lakehouse` CLI (`lakehouse-cli.yaml`) once per `domain.yaml` as `sa-lakehouse-ddl`; dispatch accepts `target_unit=namespaces`. Offline tests run in `udp-pr-check.yml`. Needs the Spec 07 service account (platform release containing it) applied in the env. |
| `2026-11-29` | **Org bootstrap renamed to `foundation-google-cloud`** | References updated from `x-ruiz/platform-gcp-org-bootstrap` to [`x-ruiz/foundation-google-cloud`](https://github.com/x-ruiz/foundation-google-cloud) (GCF, Google Cloud Foundation): a foundation that platforms build on. Names only; synced variable/secret names and live resources are unchanged. |
| `2026-11-29` | **Removed the Day-0 ephemeral-state fallback from PR plans** | `udp-pr-check.yml` used to plan against an empty state whenever its `gcloud storage objects describe` pre-check failed. Any error looked like "no state yet", which produced a misleading *23 to add* plan during the repo rename. PR plans now always use the real remote state: the pre-check step and `UDP_GCP_EPHEMERAL_PLAN_*` (in `root.hcl`) are gone, Day-0 state creation is handled by the plan SA's create-only grant in platform-gcp-org-bootstrap#7, and state access errors fail the job. Spec 01/02 (REQ-05, failure mode, TC-009) updated. |
| `2026-11-29` | **Kebab-case repository names** | Repository renamed `x-ruiz/platform_unified_data` → `x-ruiz/platform-unified-data` (and the bootstrap to `x-ruiz/platform-gcp-org-bootstrap`) to match the account convention. `root.hcl`'s default `UDP_GCP_PLATFORM_REPO`, docs, specs, skills, and scripts updated; WIF and synced variables were re-bound by [platform-gcp-org-bootstrap#6](https://github.com/x-ruiz/platform-gcp-org-bootstrap/pull/6). |
| `2026-11-29` | **Graduated to a standalone repository** | Extracted from `x-ruiz/playground-cloud-engineering` (`platform_unified_data_gcp/`) with full history. Release tags `udp-gcp-v0.1.0` / `udp-domains-v0.1.0` were remapped onto the split commits, so uat pins keep resolving. Workflows run from the repo root (`PROJECT_DIR: "."`), `root.hcl` defaults to this repo, the `onboard-domain` / `promote-domain` skills moved to `.claude/skills/`, and the new `scripts/sync_repo_settings.sh` (+ tests in CI) applies platform-owned repo settings. |
| `2026-11-29` | **Standardized workflow names (`udp-<action>.yml`)** | `udp-gcp-pr-check.yml` → `udp-pr-check.yml` (UDP — PR Check), `udp-gcp-apply.yml` → `udp-apply.yml` (UDP — Apply), `udp-promote.yml` → `udp-promote-stack.yml` (UDP — Promote Stack), `udp-domain-manifest-promote.yml` → `udp-promote-domain.yml` (UDP — Promote Domain). Concurrency groups follow the same prefix, `pr-check` path filters and the graduation copy step use one `udp-*.yml` glob, and all references (scripts, tests, skills, Specs 02/03/05/06, READMEs) are updated. WIF binds only repository and ref, so CI auth is unaffected. |
| `2026-11-29` | **Single stack-promotion workflow `udp-promote.yml`** | Replaced the near-duplicate `udp-gcp-promote.yml` and `udp-domains-promote.yml` with one workflow selected by a `unit` input (`platform` \| `domains`). Per-unit tag prefixes, pin files, branch names (`promote/<env>-<tag>`, `promote/domains-<env>-<tag>`) and commit scopes are unchanged, and each unit has its own concurrency queue. Updated `pr-check` path filters, change-detection and preflight hints (`run udp-promote.yml (unit=…, promotion=…)`), the `promote-domain` skill, Specs 02, 03, 05 and 06, and both READMEs. |
| `2026-11-29` | **Promotion PR titles name the release first** | `udp-gcp-promote.yml` and `udp-domains-promote.yml` now title PRs and commits `promote <tag> to <env>/<unit>` (e.g. `promote udp-gcp-v0.1.0 to uat/platform`) instead of `promote <env> to <tag>`, which read backwards. |
| `2026-11-29` | **Promotion PRs via org CI GitHub App token** | `udp-gcp-promote.yml`, `udp-domains-promote.yml`, and `udp-domain-manifest-promote.yml` now mint a short-lived token with `actions/create-github-app-token` when `UDP_GCP_CI_APP_ID` is set, using it for checkout and pushes and for opening the PR, and fall back to `GITHUB_TOKEN` otherwise. This fixes `GitHub Actions is not permitted to create or approve pull requests`, and Promotion PRs now trigger `udp-gcp-pr-check.yml`. Replaced the unused `UDP_GCP_PROMOTE_TOKEN` PAT path; the App ID and key are synced as code by `platform-gcp-org-bootstrap` (Spec 01 `REQ-08`). Specs 02, 05, and 06 updated. |
| `2026-11-29` | **Spec 06: domain manifest promotion workflow, PR gate & `promote-domain` skill** | Implemented [Spec 06](./specs/06_domain_manifest_promotion.md). Adds `udp-domain-manifest-promote.yml` (`workflow_dispatch` from `main`, one domain per run, zero GCP permissions, byte-identical create-or-sync into `promote/domain-<domain>-<env>`), the shared stdlib `scripts/domain_promotion_preflight.py` (`check` and `gate` modes) with 22 offline tests run in CI, and a **Domain manifest promotion gate** in `udp-gcp-pr-check.yml`. That gate blocks uat/prod manifests that differ from their source env or target an unreleased `platform`/`domains` stack, and only warns on placeholder owners and retention changes. Added the `promote-domain` skill as a thin dispatcher, removed the local `scaffold_domain.py promote` path, documented the skills in both READMEs, moved `CODEOWNERS` and the `silver_`/`gold_` datasets to Mini-Spec `07` in Spec 03's roadmap, and pointed Spec 05's Non-Goal at Spec 06. |
| `2026-11-28` | **First domain onboarded (`financial_market_data`) & TC-003 seed check fix** | Onboarded `financial_market_data` in `dev` (streaming flag on, placeholder owner `tbd@example.com`). Fixed `test_validate_domain_manifests.sh`: before, it required **zero** live manifests, which blocked every real onboarding. It now flags only *seed* manifests, meaning test fixture domains (`football`, `player_ops`) placed in a live env, as Spec 05 TC-003 intends, and has a regression check. |
| `2026-11-28` | **Root stacks grouped under `infra/stacks/`** | Moved `infra/platform/` → `infra/stacks/platform/` and `infra/domains/` → `infra/stacks/domains/` (lockfiles included). Repointed the `dev` Terragrunt sources, the `root.hcl` tagged Git subpaths, change-detection routing, the CI/apply/promote workflows, the domain manifest validator and the `onboard-domain` skill. Updated the layout and routing in Specs 01–05; `infra/modules/` stays forbidden (Spec 01 TC-002). No state key or resource changes; no stack tags existed yet, so no release references the old paths. |
| `2026-11-28` | **`onboard-domain` Claude Code skill** | Added `.claude/skills/onboard-domain/`: a schema-driven, stdlib-only `scaffold_domain.py` that generates `infra/envs/dev/domains/<domain>/domain.yaml` from prompts (field rules read from `domain.schema.json`; refuses overwrites), plus `promote` for byte-identical `dev` → `uat` → `prod` copies that can't skip an env. Includes regression tests in `test_scaffold_domain.sh`. No Spec 05 contract change. |
| `2026-11-28` | **Domain manifest schema, sibling env units, Bronze storage stack & CI/CD parity** | Completed Spec 05 by adding `infra/domains/` (`domain.schema.json`, CFF `//modules/gcs` per-domain buckets with prefix lifecycle rules & Spec 04 SA bucket IAM, `{}` unpromoted support, multi-platform lockfile, mocked tests), restructuring `infra/envs/<env>/` into sibling `platform/` (preserving `envs/<env>` state) and `domains/` (`envs/<env>/domains` state) units, adding `prod ⊆ uat ⊆ dev` manifest validation, unit-scoped `udp-gcp-{pr-check,apply}.yml` routing, and `.github/workflows/udp-domains-promote.yml` (`udp-domains-vX.Y.Z`). |
| `2026-11-28` | **BigLake Bronze catalog, BigQuery connection & Spec 04 outputs** | Completed Spec 04 by adding `google_biglake_iceberg_catalog.bronze` (`CATALOG_TYPE_BIGLAKE`, vended credentials, `PREVENT`), regional `google_bigquery_connection.bronze`, validated `catalog_name`/`catalog_deletion_policy` inputs, all 8 §4.4 outputs, and offline mocked tests (TC-004–TC-006); marked Spec 04 `Implemented` and clarified `bigquery_connection_id` format. |
| `2026-11-28` | **Split provider quota model & additive `extra_platform_apis` input** | Added a seed-billed `google.project_factory` provider alias (`user_project_override = false`) for `module.project`, `google_project_service.platform_apis`, and `module.budget` while keeping env-billed `user_project_override = true` for workload resources (Spec 01 §4.6, Spec 02 §4.2), added validated `extra_platform_apis` for per-env API additions, enforced split-provider checks in CI `terragrunt render`, and passed `GITHUB_TOKEN` to CI `tflint --init`. |
