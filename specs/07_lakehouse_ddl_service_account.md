# Spec 07: Lakehouse DDL Service Account (`sa-lakehouse-ddl`)

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `infra/stacks/platform/` · `infra/envs/root.hcl` · `.github/workflows/udp-{apply,pr-check}.yml` |
| **Stack** | OpenTofu `google` provider · Terragrunt · Workload Identity Federation |
| **Archetype / Tier** | Infrastructure-as-Code & GitOps · Mini-Spec (`5 REQs`, `7 TCs`) |
| **Depends On** | Existing `platform` stack (env project, BigLake `bronze` catalog), org WIF pool |

---

## 1. Overview & Design

### TL;DR
Stage 2 (namespaces now, tables later) needs a CI identity that can run lakehouse DDL but cannot change infrastructure or delete the catalog. This Mini-Spec adds that identity, `sa-lakehouse-ddl`, to the `platform` stack so every env gets its own service account in its own project, created by the same release train as the catalog. GitHub Actions impersonates it keylessly, from `main` only.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Apply(["sa-tofu-apply\nplatform apply"]) ==>|"creates"| SA["sa-lakehouse-ddl@&lt;env project&gt;"]
    Apply ==>|"project IAM"| Roles["biglake.editor\nserviceUsageConsumer"]
    Roles -.->|"granted to"| SA
    Pool{"Org WIF pool\nrepository_ref = repo:refs/heads/main"}
    Pool ==>|"workloadIdentityUser"| SA
    GHA(["udp-apply.yml\nnamespaces job"]) ==>|"OIDC from main"| Pool
    SA ==>|"namespace / table DDL"| Cat[("bronze catalog")]

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF
    class SA core
    class Roles service
    class Cat store
    class Apply,GHA external
    class Pool guard
```

### Key Design Decisions
- **In the platform stack, not the org bootstrap:** the account lives in each env project, so its lifecycle, tags and promotion match the catalog it operates on, and the org bootstrap stays free of per-env resources.
- **Deterministic identity:** the account id is fixed (`sa-lakehouse-ddl`), and the account email is a platform output, so a pipeline needs no repository variable for it.
- **Main-only impersonation:** the binding uses the pool's `repository_ref` attribute, the same shape the org bootstrap uses for the apply SA, so a PR or other branch can't assume it.
- **Least privilege:** BigLake Editor plus quota-project use only. No storage, IAM, Terraform state, or project-admin roles.
- **Pool derived from existing config:** the pool name is parsed from the already-synced WIF provider variable, so there is no new org-owned variable.

### Done Looks Like
- A platform apply in `dev` creates `sa-lakehouse-ddl` with exactly the §4.2 roles and the §4.3 binding.
- `TC-001`–`TC-007` pass.

---

## 2. Scope

### In Scope
- The service account, its project roles and its WIF binding, in `infra/stacks/platform/`.
- Two new platform inputs (§4.1), wired in `root.hcl`, plus the one output the pipeline needs.
- Passing the WIF provider variable to the workflow jobs that run Terragrunt.

### Out of Scope (Non-Goals)
- **Using the identity:** the namespaces job (and later the table job) consume it.
- **Other §4.4 principals** (ingest, streaming writer, domain groups, analysts) and bucket-level roles: later specs.
- **Narrower catalog- or namespace-level grants or a custom role:** project-level BigLake Editor is the starting point.
- **Changes to the org WIF pool or apply SA roles:** owned by the org bootstrap repository.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | One DDL service account per env | Stage 2 has its own identity in each environment | `google_service_account` `sa-lakehouse-ddl` in the env project, created after APIs are enabled (§4.2) |
| `REQ-02` | Least-privilege project roles | Namespace/table DDL only, no infrastructure change | Exactly `roles/biglake.editor` and `roles/serviceusage.serviceUsageConsumer` on the env project (§4.2) |
| `REQ-03` | Keyless, `main`-only impersonation | A PR can't run DDL | `roles/iam.workloadIdentityUser` for the pool's `repository_ref` principal of this repo's `main` ref only (§4.3) |
| `REQ-04` | Validated pool and repo inputs | A typo can't bind the wrong pool or repository | `wif_pool_name` and `github_repository` validated, no defaults; `root.hcl` derives them (§4.1) |
| `REQ-05` | Output the account email | Operators and later stages can read it | Output `lakehouse_ddl_service_account` |

---

## 4. Contract & Blueprint

### 4.1 Inputs

| Input | Type | Source | Rule |
| :--- | :--- | :--- | :--- |
| `wif_pool_name` | `string` | `root.hcl`: `UDP_GCP_WIF_PROVIDER` with its `/providers/<id>` suffix removed | `projects/<number>/locations/global/workloadIdentityPools/<pool>` |
| `github_repository` | `string` | `root.hcl`: `GITHUB_REPOSITORY`, default `x-ruiz/platform-unified-data` | `<owner>/<repo>` |

Offline runs use fixed placeholders so Terragrunt validate and tests need no credentials.

### 4.2 Service Account & Roles

| Item | Value |
| :--- | :--- |
| Account id | `sa-lakehouse-ddl` (email `sa-lakehouse-ddl@<env project id>.iam.gserviceaccount.com`) |
| Project roles | `roles/biglake.editor`, `roles/serviceusage.serviceUsageConsumer` |
| Not granted | Storage roles, IAM admin, project owner/editor, state bucket, catalog IAM admin |

### 4.3 WIF Binding

| Item | Value |
| :--- | :--- |
| Role | `roles/iam.workloadIdentityUser` on the service account |
| Member | `principalSet://iam.googleapis.com/<wif_pool_name>/attribute.repository_ref/<github_repository>:refs/heads/main` |

### 4.4 Pipeline Contract

| Value | Platform output |
| :--- | :--- |
| Env project id | `project_id` |
| Warehouse | `biglake_warehouse_uri` |
| Service account email | `lakehouse_ddl_service_account` |

A pipeline reads these three outputs from the env's platform state (as the apply identity) and then authenticates as the service account. No repository variable or committed project id is involved.

---

## 5. Invariants & Failure Modes

### Key Invariants
- **Main only:** no principal other than this repository's `main` ref can impersonate the account.
- **No infrastructure reach:** the account holds no role that can change IAM, storage, state, or project settings.
- **Per-env isolation:** each env's account exists only in that env's project.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Malformed `wif_pool_name` or `github_repository` | Variable validation fails the plan | Nothing is bound |
| `UDP_GCP_WIF_PROVIDER` unset or not a provider path | `root.hcl` fails with a clear error | Plan and apply stop |
| Apply SA lacks permission to create the account or set its IAM policy | Platform apply fails | No partial binding; the missing role is added in the org bootstrap |
| IAM API not yet enabled (Day-0) | Account waits on API enablement | No race on first apply |
| Env not yet promoted to a release containing this change | Account absent in that env | The namespaces job fails closed at authentication |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Account created | Mocked test asserts account id `sa-lakehouse-ddl` in the env project. |
| `TC-002` (`REQ-02`) | Roles | Mocked test asserts exactly the two §4.2 project roles are granted to it. |
| `TC-003` (`REQ-03`) | Binding | Mocked test asserts the single `workloadIdentityUser` member equals the §4.3 string. |
| `TC-004` (`REQ-04`) | Input validation | Malformed pool name and repository each fail the plan. |
| `TC-005` (`REQ-04`) | Offline Terragrunt | `terragrunt validate` and `terragrunt test` pass for every env without credentials. |
| `TC-006` (`REQ-05`) | Output | Mocked test asserts `lakehouse_ddl_service_account` equals the account email. |
| `TC-007` (`REQ-01`–`REQ-03`) | Live `dev` apply | After the first `dev/platform` apply, `main` can impersonate the account and a PR run cannot. |
