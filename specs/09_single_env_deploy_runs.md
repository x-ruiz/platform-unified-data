# Spec 09: Single-Environment Deployment Runs

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `.github/workflows/udp-apply.yml` · `scripts/udp_apply.sh` |
| **Stack** | GitHub Actions |
| **Archetype / Tier** | Infrastructure-as-Code & GitOps · Mini-Spec (`4 REQs`, `4 TCs`) |
| **Depends On** | 02, 08 |
| **Supersedes** | 02 (cross-env `dev` → `uat` → `prod` chaining inside one apply run), 08 `REQ-02` and the cross-env rows of §4.1 |

---

## 1. Overview & Design

### TL;DR
`udp-apply.yml` used to chain `dev` → `uat` → `prod` in one run. A run now deploys **exactly one environment**, in the order `platform` → `domains` → `namespaces`, as a single job. A push to `main` deploys the one env its diff touches, which is what the promotion workflows already produce: they open a one-env PR, and merging it deploys that env. A manual dispatch re-deploys one released env.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Promo(["udp-promote-domain / udp-promote-stack\nopens the env's PR"]) ==>|"merge to main"| Run
    Dev(["merge touching dev"]) ==> Run
    Disp(["workflow_dispatch\ntarget_env"]) ==> Run
    Run["one run, one env\nplatform → domains → namespaces"]
    Guard{"More than one env\nin a push: fail"}
    Guard -.->|"enforces"| Run

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF
    class Run core
    class Promo,Dev,Disp external
    class Guard guard
```

### Key Design Decisions
- **Promotion stays in the promotion workflows:** `udp-promote-domain.yml` and `udp-promote-stack.yml` copy the manifest or release pin into the next env and open the PR; this spec only changes what a merge deploys.
- **Env, not unit:** a run applies the whole env (platform, domains, namespaces). Applies are idempotent, so there are no per-unit flags to compute.
- **One job:** the same steps ran in nine near-identical jobs; one job per run removes the duplication and the cross-env `needs`.
- **A guard, not a convention:** a push whose diff touches more than one env fails.

### Done Looks Like
- Merging a promotion PR for `uat` deploys `uat` only.
- Merging a `dev` change deploys `dev` only; no run touches two envs.
- `TC-001`–`TC-004` pass.

---

## 2. Scope

### In Scope
- Env selection for push and dispatch runs, and the single-job run in `udp-apply.yml`.
- Small step functions in `scripts/udp_apply.sh`.

### Out of Scope (Non-Goals)
- **Promotion mechanics:** both promotion workflows are unchanged.
- **PR plans:** `udp-pr-check.yml` still plans every affected env.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | At most one env per run | A change can't roll through every env unattended | Push selection fails if its diff touches more than one released env (§4.1) |
| `REQ-02` | Merge deploys the touched env | A promotion PR deploys exactly its env | Push selects the env from the diff with `detect_affected_envs.sh` (§4.1) |
| `REQ-03` | Dispatch deploys one released env | Manual re-deploys | `target_env`; unreleased stacks fail closed (§4.1) |
| `REQ-04` | Fixed order in one job | Namespaces need the catalog and buckets | `platform`, `domains`, then namespaces as steps of one job (§4.2) |

---

## 4. Contract & Blueprint

### 4.1 Env Selection

| Trigger | Selected env | Failure |
| :--- | :--- | :--- |
| Push to `main` | The single released env in the diff; none if the diff touches no deployable path | More than one env in the diff |
| Dispatch | `target_env` | Its `platform` or `domains` `release.yaml` is unreleased |

### 4.2 Run Steps

| Step | Identity |
| :--- | :--- |
| Apply `platform`, then `domains` | Apply service account |
| Read platform outputs, fetch the pinned CLI | Apply service account |
| Create namespaces (Spec 08) | `sa-lakehouse-ddl` |

Concurrency group `udp-<env>-apply`, no cancel.

---

## 5. Invariants & Failure Modes

- **One env per run:** the steps of two envs never share a run.
- **Fail closed:** any failed step stops the run before namespaces.

| Condition | Expected Behavior |
| :--- | :--- |
| Push touches `dev` and `uat` | Run fails before any apply |
| Push touches only unreleased or non-deployable paths | No deploy |
| Dispatch for an unreleased env | Fails with "promote it first" |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Mixed diff | A push touching two envs fails selection. |
| `TC-002` (`REQ-02`) | Promotion merge | Merging a `uat` promotion PR runs one `uat` deploy. |
| `TC-003` (`REQ-03`) | Dispatch | An unreleased env fails; a released env deploys. |
| `TC-004` (`REQ-04`) | Order | Platform, domains and namespaces run in that order, and a failure stops the rest. |
