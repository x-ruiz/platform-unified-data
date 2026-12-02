# AGENTS.md

OpenTofu + Terragrunt GCP data platform, deployed by GitOps (GitHub Actions + keyless WIF) and governed by specs in `specs/`. Read this instead of re-surveying the repo; `README.md` has the full architecture.

## Layout

| Path | What it is |
| :--- | :--- |
| `infra/stacks/platform/` | Project, VPC, lakehouse APIs, BigLake catalog `bronze`, BQ connection (tag `udp-gcp-vX.Y.Z`) |
| `infra/stacks/domains/` | Per-domain Bronze buckets + `domain.schema.json` (tag `udp-domains-vX.Y.Z`) |
| `infra/envs/<env>/{platform,domains}/` | Terragrunt units for `dev`/`uat`/`prod`; shared `infra/envs/root.hcl`; no `.tf` files here |
| `infra/envs/<env>/domains/<domain>/domain.yaml` | Domain manifests, promoted `dev` → `uat` → `prod` |
| `scripts/` | Change detection, manifest validation, promotion preflight, repo settings, each with a `test_*.sh` |
| `.claude/skills/` | `onboard-domain`, `promote-domain` (use these instead of hand-writing manifests) |
| `specs/` | Decision records; `specs/README.md` is the generated index and roadmap |

Org bootstrap, state bucket and WIF live in `x-ruiz/foundation-google-cloud`, not here.

## Commands (all offline, no GCP credentials)

| Task | Command |
| :--- | :--- |
| Format | `tofu fmt -check -recursive infra` and `terragrunt hcl fmt --check --working-dir infra/envs` |
| Manifest schema + progression | `python3 scripts/validate_domain_manifests.py .` |
| Script tests | `./scripts/test_detect_affected_envs.sh` · `test_sync_repo_settings.sh` · `test_validate_domain_manifests.sh` · `test_domain_promotion_preflight.sh` |
| Validate stack | `tofu -chdir=infra/stacks/<platform\|domains> init -backend=false && tofu -chdir=infra/stacks/<platform\|domains> validate` |
| Stack tests | `tofu -chdir=infra/stacks/<platform\|domains> test -verbose` |
| Terragrunt offline | `UDP_GCP_OFFLINE_TEST=true terragrunt validate --non-interactive --working-dir infra/envs/dev/<unit>` |
| Lint / security | `tflint --init --config="$(pwd)/.tflint.hcl" && tflint --recursive --config="$(pwd)/.tflint.hcl" --chdir=infra` · `trivy config --severity HIGH,CRITICAL --exit-code 1 --skip-dirs '**/.terraform' --skip-dirs '**/.terragrunt-cache' infra` |
| Spec lint (+ index) | `python3 ~/.claude/skills/spec-driven-development/scripts/check_spec.py specs [--index]` |

Prerequisites: `brew install opentofu terragrunt trivy terraform-linters/tap/tflint uv`.

## Rules that are easy to get wrong

- **Never run `apply` or a real-state `plan` locally.** CI does it: `sa-tofu-plan` on PRs, `sa-tofu-apply` only from `main`. Use the offline commands above.
- **Promotion is by workflow, not by hand.** `uat`/`prod` `release.yaml` and `domain.yaml` change only through `udp-promote-stack.yml` / `udp-promote-domain.yml` PRs. Invariant: `prod ⊆ uat ⊆ dev`; uat/prod manifests must be byte-identical to their source env.
- **Two independent trains.** `platform` and `domains` have separate tags, state and concurrency; a diff in one must not plan the other. `platform` applies before `domains`.
- **Module versions are pinned once** in `infra/stacks/<stack>/module-versions.yaml`. Don't add local module copies or sync scripts.
- **No state or lock files in git** (`*.tfstate`, `*.tfplan`, `.terragrunt-cache`).
- Domain names, bucket naming and schema rules live in `domain.schema.json` and Spec 05; don't restate them elsewhere.

## Conventions

- Branches `feat|fix|chore|docs|spec/<slug>` off `main`; never push to `main`. Spec PRs use `spec/NN-<slug>`.
- GitHub writes go through `gh-bot claude …` (skill `github-bot-identity`); never auto-merge.
- Specs: `specs/NN_<snake_case>.md`, contracts only, no application code blocks, one Obsidian Violet Mermaid diagram max. `Implemented` specs are frozen; change them with a new spec that declares `Supersedes`.
- Changes to the platform or domain behavior update `README.md` (and the specs roadmap when scope moves).
- Spec-backed work uses `spec-driven-implementation`; draft specs with `spec-driven-development`.
