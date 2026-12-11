# Spec 09: Single-Environment Deployment Runs

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `.github/workflows/udp-apply.yml` |
| **Stack** | GitHub Actions |
| **Archetype / Tier** | Infrastructure-as-Code & GitOps · Mini-Spec (`4 REQs`, `5 TCs`) |
| **Depends On** | 02, 08 |
| **Supersedes** | 02 (cross-env `dev` → `uat` → `prod` chaining inside one apply run), 08 `REQ-02` and the cross-env rows of §4.1 |

---

## 1. Overview & Design

### TL;DR
`udp-apply.yml` used to chain `dev` → `uat` → `prod` in one run, so one merge could roll a change through every environment. A run now deploys **exactly one environment**. A push to `main` deploys `dev` (which tracks `main` HEAD); `uat` and `prod` deploy only when someone dispatches the workflow for that env. Inside an env the order is still `platform` → `domains` → `namespaces`.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Push(["push to main"]) ==>|"dev only"| Dev["dev run\nplatform → domains → namespaces"]
    Disp(["workflow_dispatch\ntarget_env = uat | prod"]) ==>|"one env"| One["that env's run\nplatform → domains → namespaces"]
    Guard{"At most one env\nper run"}
    Guard -.->|"enforces"| Dev
    Guard -.->|"enforces"| One
    Dev -.-x|"no chaining"| One

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF
    class Dev,One core
    class Push,Disp external
    class Guard guard
```

### Key Design Decisions
- **Promotion is deliberate:** moving a release into `uat` or `prod` is already a reviewed PR; applying it is a separate, visible act, so a `dev` merge can never reach `prod` by itself.
- **Push means `dev`:** `dev` is the only env that follows `main` HEAD, so it is the only one a push can legitimately apply. Pinned envs apply the pinned tag when dispatched.
- **No cross-env `needs`:** each env's jobs depend only on that env's earlier jobs, so a failed `dev` run no longer blocks a `uat` dispatch.
- **A guard, not a convention:** change detection fails the run if more than one env would be selected.

### Done Looks Like
- A merge touching `dev` and `uat` paths applies `dev` only and lists `uat` as not deployed.
- Dispatching `target_env=uat` with `target_unit=all` runs only the `uat` jobs, in order.
- `TC-001`–`TC-005` pass.

---

## 2. Scope

### In Scope
- Env selection for push and dispatch runs in `udp-apply.yml`.
- A `target_unit=all` dispatch value (platform, then domains, then namespaces for one env).
- Removing dependencies between different envs' jobs.

### Out of Scope (Non-Goals)
- **Promotion mechanics:** `udp-promote-stack.yml` and `udp-promote-domain.yml` are unchanged.
- **Auto-applying `uat` or `prod` on merge:** pinned envs are dispatch-only.
- **PR plans:** `udp-pr-check.yml` still plans every affected env.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | At most one env per run | A change can't roll through every env unattended | Detection fails the run if more than one env is selected (§4.1) |
| `REQ-02` | Push deploys `dev` only | `dev` tracks `main`; pinned envs must be a deliberate act | Push targets are filtered to `env == dev`; the rest are listed in the summary (§4.1) |
| `REQ-03` | Dispatch deploys one released env | Pinned envs need an explicit trigger | `target_env` plus `target_unit` of `all`, `platform`, `domains` or `namespaces`; unreleased units fail closed (§4.2) |
| `REQ-04` | No cross-env job dependencies | One env's run is independent of another's | Each job `needs` only `detect-changes` and the same env's earlier jobs (§4.3) |

---

## 4. Contract & Blueprint

### 4.1 Env Selection

| Trigger | Selected env | Other affected envs |
| :--- | :--- | :--- |
| Push to `main` | `dev` | Not deployed; named in the job summary |
| Dispatch | `target_env` | Not applicable |

More than one selected env is an error.

### 4.2 Dispatch Units

| `target_unit` | Jobs run for `target_env` |
| :--- | :--- |
| `all` | `platform`, `domains`, `namespaces` in order |
| `platform` | `platform`, then `namespaces` |
| `domains` | `domains`, then `namespaces` |
| `namespaces` | `namespaces` only |

`all`, `platform`, `domains` and `namespaces` all require the env's `platform` and `domains` `release.yaml` to be released (`namespaces` and `all` check both).

### 4.3 Job Graph

| Job | `needs` |
| :--- | :--- |
| `apply-<env>-platform` | `detect-changes` |
| `apply-<env>-domains` | `detect-changes`, `apply-<env>-platform` |
| `apply-<env>-namespaces` | `detect-changes`, `apply-<env>-platform`, `apply-<env>-domains` |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **One env per run:** the jobs of two different envs never appear in the same run.
- **Order inside an env:** `platform` → `domains` → `namespaces`, fail closed.
- **Released envs only:** unchanged from Spec 08.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Push changes `dev` and `uat` paths | `dev` applies; `uat` named as not deployed | No unattended `uat` change |
| Push changes only `uat` or `prod` paths | No apply job runs | Dispatch to deploy |
| Dispatch for an unreleased env | Detection fails with "promote it first" | Zero cloud calls |
| Detection selects more than one env | Run fails before any job | Nothing is applied |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Guard | Detection fails when more than one env is selected. |
| `TC-002` (`REQ-02`) | Push | A merge touching `dev` and `uat` paths runs only `dev` jobs and names `uat` in the summary. |
| `TC-003` (`REQ-03`) | Dispatch `all` | `target_env=uat`, `target_unit=all` runs only the three `uat` jobs, in order. |
| `TC-004` (`REQ-03`) | Unreleased | Dispatch for an unreleased env fails closed. |
| `TC-005` (`REQ-04`) | Independence | A failed `dev` run does not block a later `uat` dispatch; no job lists another env's job in `needs`. |
