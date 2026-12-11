# Spec 08: Lakehouse Namespace Pipeline (Stage 2 · Namespaces)

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `.github/workflows/udp-apply.yml` · `scripts/apply_namespaces.sh` · `lakehouse-cli.yaml` · `sdk-lakehouse` `LakehouseCli` |
| **Stack** | GitHub Actions · Workload Identity Federation · `sdk-lakehouse` CLI (`lakehouse-iceberg` + `lakehouse-iceberg-gcp`) |
| **Archetype / Tier** | Infrastructure-as-Code & GitOps · Mini-Spec (`6 REQs`, `8 TCs`) |
| **Depends On** | Existing `udp-apply.yml` pipeline, `bronze` catalog and per-domain buckets, `sdk-lakehouse` CLI |

---

## 1. Overview & Design

### TL;DR
Stage 1 (OpenTofu) creates the `bronze` catalog and per-domain buckets, but nothing creates the `bronze.<domain>` Iceberg namespaces that the lakehouse architecture assigns to Stage 2. This Mini-Spec adds namespace creation to `udp-apply.yml` as a third step per environment, **strictly after** that env's `platform` and `domains` applies, by running the `sdk-lakehouse` CLI once per `domain.yaml`. Table creation (the rest of Stage 2) is a later spec.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Merge(["merge to main"]) ==>|"detect-changes"| P["&lt;env&gt;/platform\nbronze catalog"]
    P ==>|"needs"| D["&lt;env&gt;/domains\nbuckets · bucket IAM"]
    D ==>|"needs"| N["&lt;env&gt;/namespaces\none CLI call per domain.yaml\nDDL as sa-lakehouse-ddl"]
    N ==>|"needs"| Next["next env: platform"]
    N ==>|"create-namespace"| Iceberg[("bronze.&lt;domain&gt;")]
    Guard{"Skip when env\nunits are unreleased"}
    Guard -.->|"gates"| N

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF
    class N core
    class P,D,Next service
    class Iceberg store
    class Merge external
    class Guard guard
```

### Key Design Decisions
- **Sequential, never parallel with Stage 1:** a namespace needs the `bronze` catalog (`platform`) and its domain bucket and bucket IAM (`domains`), so on a first onboarding a parallel run would race the resources it depends on. A failed Stage 1 apply must also stop Stage 2, which only a `needs` chain guarantees.
- **Same workflow, not a `workflow_run` follow-up:** `udp-apply.yml` already owns change detection, `dev → uat → prod` ordering, per-env concurrency and fail-closed `needs`; a second workflow would lose the diff context and duplicate all of it.
- **Re-apply every domain in the env:** `create-namespace` is idempotent, so the job loops over all of the env's manifests instead of diffing them. That self-heals a recreated catalog or a missed run, and costs one cheap call per domain.
- **Separate identity from Stage 1:** namespaces use `sa-lakehouse-ddl`, which has no OpenTofu state or project-mutating access, so a bad namespace run can't touch infrastructure.
- **Discovery and ordering stay in the repo:** the SDK runs one operation on one file; this workflow walks `domain.yaml` files.

### Done Looks Like
- Merging a new `domain.yaml` to `dev` applies `dev/domains` and then creates `bronze.<domain>` in the dev catalog, in one workflow run.
- `TC-001`–`TC-008` pass; `TC-006` also runs offline in `udp-pr-check.yml` via `scripts/test_apply_namespaces.sh`.

---

## 2. Scope

### In Scope
- A namespace job per env (`dev`, `uat`, `prod`) in `udp-apply.yml`, ordered after that env's `platform` and `domains` jobs and before the next env.
- A `namespaces` value for the manual dispatch `target_unit` input, to re-run Stage 2 for one released env.
- Pinning and fetching the `sdk-lakehouse` CLI, and mapping env settings to its flags (§4.2).
- The `sa-lakehouse-ddl` identity and its repository variable.

### Out of Scope (Non-Goals)
- **Creating or evolving tables:** a later spec.
- **Deleting or renaming namespaces:** removing a domain stays a manual PR and leaves its namespace in place.
- **A PR-time namespace plan:** the SDK has no dry-run; PRs keep the `domain.yaml` schema check and the OpenTofu plans.
- **Creating the catalog or buckets:** Stage 1 (Specs 04, 05).
- **Provisioning `sa-lakehouse-ddl`:** created per env by the platform stack (Spec 07); this spec only consumes it.

### Resolved Decisions
1. **CLI distribution:** a tagged `sdk-lakehouse` GitHub Release carries the CLI jars; the version is pinned in `lakehouse-cli.yaml` and bumped by reviewed PR.
2. **Catalog settings:** read from the env's platform outputs at run time (§4.2), so there are no repository variables or committed project ids and nothing can drift from Stage 1.

---

## 3. Functional Requirements

### Ordering & Triggering

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | Namespaces run after that env's Stage 1 | Catalog, bucket and IAM must exist, and a failed Stage 1 must stop Stage 2 | Namespace job `needs` the env's `platform` and `domains` jobs with the existing fail-closed `if` pattern (§4.1) |
| `REQ-02` | Namespaces gate the next env | A broken dev namespace must not reach uat or prod | Next env's first job `needs` this env's namespace job (§4.1) |
| `REQ-03` | Run when either Stage 1 unit applied, or on dispatch | A recreated catalog must also restore namespaces | Env selected when `(env, platform)` or `(env, domains)` is a target, or via dispatch `target_unit=namespaces` for a released env (§4.1) |

### Execution

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-04` | One CLI call per manifest, all attempted | Idempotent, file-attributed failures without hiding other domains | Sorted `infra/envs/<env>/domains/*/domain.yaml` at `main` HEAD; every file attempted; job fails if any failed (§4.3) |
| `REQ-05` | Least-privilege Stage 2 identity | Namespace DDL can't change infrastructure | Platform outputs are read first with the apply identity (read only); all DDL then runs as `sa-lakehouse-ddl`, `main` only, which has no OpenTofu or state access (§4.4) |
| `REQ-06` | Pinned, reproducible CLI | Same manifests give the same result across runs | Version pinned in-repo; no floating tag (§4.2) |

---

## 4. Contract & Blueprint

### 4.1 Job Graph (per env)

| Job | `needs` | Runs when |
| :--- | :--- | :--- |
| `apply-<env>-platform` | previous env's namespace job (`dev` has none) | `(env, platform)` targeted (unchanged) |
| `apply-<env>-domains` | `apply-<env>-platform` | `(env, domains)` targeted (unchanged) |
| `apply-<env>-namespaces` | `detect-changes`, `apply-<env>-platform`, `apply-<env>-domains` | `(env, platform)` or `(env, domains)` targeted, or dispatched with `target_unit=namespaces`, and the env is released; no dependency `failure` or `cancelled` |

Concurrency group `udp-<env>-namespaces-apply`, no cancel. A skipped Stage 1 job (nothing changed) does not block the namespace job.

### 4.2 CLI Configuration

| Setting | Source | Value |
| :--- | :--- | :--- |
| Backend (`LAKEHOUSE_CATALOG_BACKEND`) | Workflow constant | `gcp_biglake` |
| Catalog (`LAKEHOUSE_CATALOG_NAME`) | Stage 1 `catalog_name` output | `bronze` |
| Warehouse (`LAKEHOUSE_PROP_WAREHOUSE`) | Platform output `biglake_warehouse_uri` | `bl://projects/<project id>/catalogs/bronze` |
| GCP project (`LAKEHOUSE_PROP_GCP_PROJECT`) | Platform output `project_id` | Per-env project id |
| CLI version | `lakehouse-cli.yaml` `sdk_lakehouse_version` (`vX.Y.Z`; `"unreleased"` fails closed) | Release jars `lakehouse-iceberg` + `lakehouse-iceberg-gcp` |
| Auth | WIF ambient credentials | `sa-lakehouse-ddl` (§4.4) |

### 4.3 Invocation Contract

| Aspect | Rule |
| :--- | :--- |
| Command | `create-namespace --file infra/envs/<env>/domains/<domain>/domain.yaml`, one per file |
| Order | Lexicographic by domain; no inter-domain dependency |
| Source of files | The checked-out `main` HEAD, for every env (manifests are repo files, not part of the tagged stack code) |
| Result | Per-domain `ok` / `failed` lines and a job-summary table; job fails if any domain failed |
| Empty set | An env with no manifests succeeds with a "nothing to do" summary |

### 4.4 Identity & Permissions

| Setting | Value |
| :--- | :--- |
| Job permissions | `contents: read`, `id-token: write` |
| Step 1 identity | Apply identity, only to run `terragrunt output` on the env's platform unit (no apply) |
| DDL identity | Platform output `lakehouse_ddl_service_account` (`sa-lakehouse-ddl`), created by the platform stack |
| WIF condition | `refs/heads/main` only, same as `sa-tofu-apply` |
| Excluded for the DDL identity | OpenTofu, Terragrunt and state-bucket access; catalog create/delete |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **Stage ordering:** within an env, `platform` → `domains` → `namespaces`; across envs, `dev` → `uat` → `prod`. No namespace job overlaps a Stage 1 job of the same env.
- **Idempotent and additive:** re-running changes nothing that exists and never deletes a namespace.
- **Released envs only:** an env whose stacks are `"unreleased"` is never touched.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Stage 1 job fails | Namespace job skipped, run fails | No namespace against a half-applied env |
| Bucket or IAM not yet created (first onboarding) | Impossible in-order; on a manual dispatch the CLI fails for that domain | Failure names the file; re-run after Stage 1 |
| One domain fails | Remaining domains still attempted; job fails | All failures reported in one run; next env blocked |
| Catalog `bronze` absent | Every call fails with `CatalogNotFoundException` | Job fails; nothing created |
| Invalid `domain.yaml` | CLI exits non-zero naming the file | Caught earlier by the `domain.yaml` schema check on the PR |
| Platform outputs missing (the env's platform release predates Spec 07) | Output read fails naming the missing output | No CLI call runs |
| Env `release.yaml` is `"unreleased"` | Job not selected; dispatch fails with the existing "promote it first" error | Zero cloud calls |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Ordering | In the run graph, `apply-dev-namespaces` starts only after `apply-dev-platform` and `apply-dev-domains` finish. |
| `TC-002` (`REQ-01`) | Stage 1 failure | Forcing `apply-dev-domains` to fail skips `apply-dev-namespaces` and every later job. |
| `TC-003` (`REQ-02`) | Env gating | A failed `apply-dev-namespaces` prevents `apply-uat-platform` from starting. |
| `TC-004` (`REQ-03`) | Selection | A merge touching only `infra/envs/dev/domains/<d>/domain.yaml` runs the dev namespace job; a docs-only merge runs none. |
| `TC-005` (`REQ-03`) | Manual re-run | Dispatch with `target_unit=namespaces` for a released env runs only that env's namespace job; for an unreleased env it fails closed. |
| `TC-006` (`REQ-04`) | Idempotence and isolation | Second run exits `0` with no changes; a broken manifest fails the job while the other domains still report `ok`. |
| `TC-007` (`REQ-05`) | Identity | DDL calls run as `sa-lakehouse-ddl` on `main` only; that identity has no state-bucket or OpenTofu access. |
| `TC-008` (`REQ-06`) | Pinned CLI | Changing the pinned version is the only way the CLI changes; the workflow resolves no floating tag. |
