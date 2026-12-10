# Spec 08: `table.yaml` Bronze Table Definition Contract

| Field | Value |
| :--- | :--- |
| **Status** | `Draft (Pending Approval)` |
| **Owner** | Xavier Ruiz |
| **Component** | `domains/<domain>/tables/*.yaml` · `domains/table.schema.json` · `.pre-commit-config.yaml` · `.github/workflows/udp-pr-check.yml` |
| **Stack** | YAML · JSON Schema Draft 2020-12 · `check-jsonschema` (pre-commit) · `sdk-lakehouse` `lakehouse-core` table format |
| **Archetype / Tier** | Data Contract & GitOps · Mini-Spec (`5 REQs`, `8 TCs`) |
| **Depends On** | [Spec 03](./03_data_lakehouse_architecture.md), [Spec 05](./05_domain_bronze_layer.md) · `sdk-lakehouse` `lakehouse-core` Specs 01–02, 07 |

---

## 1. Overview & Design

### TL;DR
Domains need a reviewed, validated way to declare Bronze tables before Stage 2 can create them. This Mini-Spec defines `table.yaml`: one file per table holding its name, description, and column schema (each documented), as a **strict subset of `sdk-lakehouse`'s existing table format**, validated against `table.schema.json` by a pre-commit hook that CI also runs. Creating the tables (Stage 2) is [Spec 09](./03_data_lakehouse_architecture.md#46-mini-spec-roadmap).

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Author(["Domain team"]) ==>|"writes"| Table["domains/&lt;domain&gt;/tables/&lt;table&gt;.yaml\ntableName · columns"]
    Schema{"domains/table.schema.json\nDraft 2020-12 · strict"}
    Table ==>|"pre-commit + CI"| Gate["check-jsonschema hook"]
    Schema -.->|"validates"| Gate
    Gate ==>|"valid definitions"| Stage2["Spec 09 · Stage 2 apply\nadds catalog · namespace\nmetadata columns · layout"]
    Stage2 ==>|"sdk-lakehouse"| Iceberg[("bronze.&lt;domain&gt;.&lt;table&gt;")]

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF
    class Table core
    class Gate,Stage2 service
    class Iceberg store
    class Author external
    class Schema guard
```

### Key Design Decisions
- **One format, owned by the SDK:** `table.yaml` uses the `lakehouse-core` field names and type enum unchanged, so Stage 2 never translates between two formats.
- **Location carries identity:** `catalog` (`bronze`) and `namespace` (`<domain>`) come from the file path, so a definition can't target another domain.
- **Platform columns and layout are not per table:** Stage 2 appends the Spec 03 §4.2 metadata columns and applies REQ-08 partitioning and sort order, which keeps every Bronze table uniform.
- **No custom validation code:** a pinned `check-jsonschema` pre-commit hook is the only gate; cross-file problems (e.g. a missing domain) surface when Stage 2 runs.

### Done Looks Like
- `pre-commit run --all-files` passes locally and in `udp-pr-check.yml`, and rejects every invalid fixture.
- `TC-001`–`TC-008` pass.

---

## 2. Scope

### In Scope
- The `table.yaml` file contract and its location under `domains/<domain>/tables/`.
- `domains/table.schema.json` and valid/invalid test fixtures.
- A `check-jsonschema` pre-commit hook, run by CI as well.

### Out of Scope (Non-Goals)
- **Creating, evolving, or promoting tables:** Spec 09 (Stage 2 apply via `sdk-lakehouse`).
- **Breaking-change detection** against a table's previous version: Spec 09 (Spec 03 §4.5 compat gate).
- **`table.proto` definitions:** a later spec.
- **Declaring the `_event_key` business key:** the ingestion specs (roadmap `10`/`11`).
- **Per-table partitioning, sort order, or owners:** not in the SDK format today; added only together with an SDK extension.

---

## 3. Functional Requirements

### Contract

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | One env-agnostic file per table | Small reviewable diffs and one definition for every environment | `domains/<domain>/tables/<tableName>.yaml` (§4.1); never copied per env |
| `REQ-02` | Strict subset of the SDK table format, fully documented | Stage 2 hands files to `sdk-lakehouse` without translation | Only `tableName`, `description`, and `columns[name, type, nullable, description]`, with the SDK's types (§4.2) |
| `REQ-03` | Reserved platform names | Platform metadata columns can't collide with business columns | Names starting with `_` are rejected; `catalog`, `namespace`, `partitionColumn` are not allowed (§4.3) |

### Validation

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-04` | Strict JSON Schema | Rejects typos and unsupported fields before review | `domains/table.schema.json`, Draft 2020-12, no additional properties at any level (§4.2) |
| `REQ-05` | Pre-commit gate, mirrored in CI | Same result on a laptop and in the PR | Pinned `check-jsonschema` hook for `domains/*/tables/*.yaml`; `udp-pr-check.yml` runs the same hooks (§4.4) |

---

## 4. Contract & Blueprint

### 4.1 Layout

```text
domains/
├── table.schema.json            # Validator for every table.yaml (REQ-04)
└── <domain>/                    # Matches infra/envs/<env>/domains/<domain>/domain.yaml
    └── tables/
        └── <tableName>.yaml     # One Bronze table → bronze.<domain>.<tableName>
```

### 4.2 Fields

| Field | Type | Required | Rule |
| :--- | :--- | :--- | :--- |
| `tableName` | `string` | yes | `^[a-z][a-z0-9_]{0,62}$`; equals the file name without `.yaml` |
| `description` | `string` | yes | 1–1024 characters, not blank (SDK rule) |
| `columns` | `array` | yes | At least 1 entry; no additional properties |
| `columns[].name` | `string` | yes | `^[a-z][a-z0-9_]{0,62}$` (lowercase, no leading `_`, no dots); unique within the table |
| `columns[].type` | `string` | yes | One of `STRING`, `INT`, `BIGINT`, `DOUBLE`, `BOOLEAN`, `DATE`, `TIMESTAMP`, `DECIMAL` |
| `columns[].nullable` | `boolean` | no | Defaults to `true` (SDK default) |
| `columns[].description` | `string` | yes | 1–1024 characters, not blank (SDK rule) |

```yaml
# domains/financial_market_data/tables/daily_prices.yaml
tableName: daily_prices
description: "End-of-day price and volume per ticker"
columns:
  - name: ticker
    type: STRING
    nullable: false
    description: "Exchange ticker symbol"
  - name: trade_date
    type: DATE
    nullable: false
    description: "Trading day (exchange local date)"
  - name: close_price
    type: DOUBLE
    description: "Closing price in the listing currency"
  - name: shares_traded
    type: BIGINT
    description: "Total shares traded that day"
```

### 4.3 Supplied by Stage 2 (Spec 09), Never in `table.yaml`

| Concern | Value | Source |
| :--- | :--- | :--- |
| `catalog` | `bronze` | Spec 04 catalog |
| `namespace` | `<domain>` from the file path | §4.1 |
| Metadata columns | `_ingested_at`, `_source`, `_batch_id`, `_source_uri`, `_event_key` | Spec 03 §4.2 |
| Layout | Partition `day(_ingested_at)`, sort on `_event_key` | Spec 03 `REQ-08` |

### 4.4 Validation Gate

| Where | What runs | Scope |
| :--- | :--- | :--- |
| Developer machine | `check-jsonschema` pre-commit hook, pinned `rev` | Staged files matching `^domains/[^/]+/tables/[^/]+\.yaml$` |
| `udp-pr-check.yml` static checks | The same pre-commit hooks against all files | Every PR touching `domains/**` or the schema |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **SDK compatibility:** every schema-valid `table.yaml`, plus the §4.3 `catalog` and `namespace`, parses with `lakehouse-core` unchanged.
- **Single definition:** a table is defined once; environments differ only in which Stage 2 release has applied it (Spec 09).
- **No custom validator:** schema validation is the pinned hook alone; rules JSON Schema can't express are enforced by Stage 2.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Unknown key (e.g. `catalog`, `partitionColumn`, `owner`) or wrong type | Hook fails locally and in CI | Never reaches Stage 2 |
| Column or table name breaks the pattern, or starts with `_` | Hook fails | Metadata columns stay reserved |
| Table or column `description` missing, blank, or over 1024 characters | Hook fails (`required`, `minLength`, `maxLength`, non-blank pattern) | Never reaches Stage 2; SDK would reject it anyway |
| Duplicate column name, or `tableName` differs from the file name | Not expressible in JSON Schema; Stage 2 rejects it (Spec 09) | Caught before any table is created |
| Table for a domain without `domain.yaml` / namespace | Stage 2 create fails (Spec 09) | No partial table |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`, `REQ-02`) | Valid fixture | The §4.2 example passes `check-jsonschema` against `table.schema.json`. |
| `TC-002` (`REQ-02`, `REQ-05`) | Nullable default | A fixture omitting `nullable` (but with descriptions) passes. |
| `TC-003` (`REQ-03`, `REQ-04`) | Forbidden keys | Fixtures adding `catalog`, `namespace`, `partitionColumn`, or `owner` fail. |
| `TC-004` (`REQ-03`) | Reserved names | A column named `_ingested_at` and a `tableName` with a dot or uppercase letter both fail. |
| `TC-005` (`REQ-04`) | Bad type and empty columns | `type: VARCHAR` fails; `columns: []` fails. |
| `TC-006` (`REQ-05`) | CI gate | A PR adding an invalid `table.yaml` fails `udp-pr-check.yml`; a valid one passes. |
| `TC-007` (`REQ-02`) | SDK parity | `table.schema.json`'s field names, required descriptions, and type enum match the `lakehouse-core` table format. |
| `TC-008` (`REQ-02`, `REQ-04`) | Descriptions required | Fixtures missing the table `description`, missing a column `description`, with a blank one, or with 1025 characters each fail. |
