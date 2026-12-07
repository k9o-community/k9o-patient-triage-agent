# Patient Triage Agent: API reference

For operators and integrators. Everything the extension exposes is here. Checked against the extension's manifest, its OpenAPI file and its route code.

Every route is called at `<gateway-url>/@<project-slug>/extensions/patient-triage-agent/api` with the header `Authorization: Bearer <operator-token>`. Bodies are JSON. The snippets read the token from the environment variable `K9O_OPERATOR_TOKEN`. In `case_id`, the case id is the encounter id you sent.

## Contents

1. [Functions](#1-functions)
2. [Routes](#2-routes)
3. [Tables](#3-tables)
4. [Settings](#4-settings)
5. [Events the extension writes](#5-events-the-extension-writes)
6. [Errors](#6-errors)

The extension has no schedules and no webhooks.

## 1. Functions

### `bff`

The one function the extension packages. It hosts the five routes in section 2 and is reached only through them.

| | |
|---|---|
| Called by | the gateway, on behalf of an operator calling a route |
| Needs | the role of the route being called |
| Idempotent | no |
| Limits | none set by the extension |

## 2. Routes

Every route needs an operator token. The gateway checks the role before the function runs. Errors share one envelope: `{ "ok": false, "error": string, "code": string }`. Error messages name a field and never repeat a value you sent. A request that fails the gateway's own checks (no token, role too low) is answered by the gateway; its codes are not listed here.

A failure also carries `message` (the same text as `error`) and `context` (the other fields of the failure).

### `POST /cases/submit`

Triages one encounter and queues the result as a proposal.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR`, in the project the token belongs to |
| Idempotent | no. Each call calls the model (and reads the encounter's earlier records when `prior_history_enabled` is on) and makes a new proposal. |
| Limits | `chief_complaint` 2,000 characters; no other cap set by the extension |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `encounter_id` | string | yes | | 1 to 128 characters. Returned as `case_id`. |
| `source` | string | no | | A label of 1 to 32 lowercase letters, digits or hyphens, such as `intake-1`. A label only. |
| `patient_age_years` | integer | yes | | 0 to 130. |
| `chief_complaint` | string | yes | | 1 to 2,000 characters; the first 800 reach the model. |
| `vitals` | object | no | all null | Each key below is a finite number or null; a missing key is null. |
| `vitals.heart_rate_bpm` | number or null | no | null | Beats per minute. |
| `vitals.systolic_bp_mmhg` | number or null | no | null | mmHg. |
| `vitals.diastolic_bp_mmhg` | number or null | no | null | mmHg. |
| `vitals.respiratory_rate` | number or null | no | null | Breaths per minute. |
| `vitals.spo2_percent` | number or null | no | null | Percent. |
| `vitals.temperature_celsius` | number or null | no | null | Degrees Celsius. |
| `vitals.glasgow_coma_scale` | number or null | no | null | Glasgow Coma Scale score. |
| `history_flags` | array of string | no | `[]` | At most 50 entries of 1 to 64 characters. |
| `nurse_observations` | string | no | `""` | At most 2,000 characters; the first 600 reach the model. |
| `arrival_at` | ISO 8601 timestamp | no | time of the call | Must parse as a date. |
| `red_flag_checklist` | object | no | all false | Immediate-danger items. Allowed keys: `chest_pain`, `shortness_of_breath`, `sudden_neurological_deficit`, `severe_trauma`; each a boolean, a missing key is false. Any other key, or a value that is not a boolean, is a 400. If any item is true the case is ESI 1 by rule and the model is not called (see below). |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `case_id` | string | The `encounter_id`. |
| `status` | string | `queued`: the proposal waits for an admin to approve it in the platform approval queue. |
| `esi_level` | integer | 1 to 5. |
| `suspected_conditions` | array of object | 1 to 8 entries of `{ condition: string, likelihood: number from 0 to 1 }`. |
| `immediate_actions` | array of string | 1 to 10 entries. |
| `vitals_assessment` | object | `{ critical_vitals_flagged: boolean, flagged_vitals: array of string }`. |
| `confidence` | number | 0 to 1. |
| `rationale` | string | At most 600 characters. |
| `red_flag_escalation` | boolean | `true` when a checklist item was true. |
| `red_flags_triggered` | array of string | The checklist keys that were true; empty when none. |

**Red-flag escalation.** When any `red_flag_checklist` item is true, the agent assigns ESI 1 by rule and does not call the model or read the earlier records, and no install setting is read. The answer is HTTP 200 with `red_flag_escalation: true`, `suspected_conditions: []` (a rule match names no condition), `confidence: 1`, a fixed immediate action and a rationale that cites each flagged item. The case is still proposed through Maker-Checker and stays `queued` until an admin approves it in the platform approval queue; nothing is routed. The agent sends no alert to an emergency channel: the caller must act on `red_flag_escalation` at once. If the proposal fails, the answer is 502 `PATIENT_TRIAGE_AGENT_WRITE_FAILED` and still carries `red_flag_escalation: true` and `red_flags_triggered`; treat the case as an emergency. ESI 1 and 2 are always proposals that wait for a checker; a proposal that does not come back queued for those levels is a 502, never a success.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | The body is not an object, or a field fails its rule. | Fix the field the message names. |
| `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` | 422 | The model's answer fails the shape, consistency or critical-vitals check (README "Checks applied to the model's answer"). | Send again. |
| `PATIENT_TRIAGE_AGENT_RED_FLAG_ESCALATION_REQUIRED` | 422 | The model chose ESI 1 without a critical vital flag or a stated life-threat. (A positive `red_flag_checklist` is not this error: it is a 200 with `red_flag_escalation: true`.) | Have a clinician triage the case. |
| `PATIENT_TRIAGE_AGENT_CLINICAL_SUMMARY_CITATION_MISSING` | 422 | ESI 1 or 2, or critical vitals flagged, with a rationale under 20 characters. | Have a clinician triage the case. |
| `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE` | 503 | The install settings could not be read or one is not valid; nothing was sent to the model. Not returned for a positive red-flag checklist. | Send again. |
| `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE` | 409 | The default model is not in the allowed models; nothing was sent to the model. | Correct the install settings. |
| `PATIENT_TRIAGE_AGENT_HISTORY_FAILED` | 502 | `prior_history_enabled` is on and the earlier records could not be read. | Send again. |
| `PATIENT_TRIAGE_AGENT_INFERENCE_FAILED` | 502 | The model call failed. | Send again. |
| `PATIENT_TRIAGE_AGENT_WRITE_FAILED` | 502 | The proposal was not made. | Check the collection and the extension's grants, then send again. |

**Example**: `snippets/illustrative/submit-a-case.sh`, `snippets/illustrative/submit-a-case.sh`.

### `GET /cases/{case_id}/classification`

Reads the latest approved record of an encounter, by `triage_at`.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_VIEWER` |
| Idempotent | yes (read only) |
| Limits | none |

**Input**

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `case_id` | string (path) | yes | | 1 to 128 characters. |

**Output** (HTTP 200). The fields depend on the latest record.

| Field | Type | Notes |
|---|---|---|
| `case_id` | string | |
| `status` | string | `classified` for a triage record, `overridden` for an override. |
| `esi_level` | integer | 1 to 5. |
| `triage_at` | ISO 8601 timestamp | When the proposal was made. |
| `red_flags_triggered` | array of string | Triage record only; present only when checklist items were true. |
| `suspected_conditions` | array of object | Triage record only. |
| `immediate_actions` | array of string | Triage record only. |
| `critical_vitals_flagged` | boolean | Triage record only. |
| `flagged_vitals` | array of string | Triage record only. |
| `confidence` | number | Triage record only. |
| `rationale` | string | Triage record only. |
| `overrides` | string | Override only: the id of the record it overrides. |
| `clinician_id` | string | Override only: the caller's identity. |
| `override_reason` | string | Override only. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | The id is empty or longer than 128 characters. | Send a valid id. |
| `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND` | 404 | No approved record exists for the encounter. | Approve the proposal, or check the id. |
| `PATIENT_TRIAGE_AGENT_READ_FAILED` | 502 | The read failed. | Call again. |

**Example**: `snippets/illustrative/read-a-classification.sh`, `snippets/illustrative/read-a-classification.sh`.

### `POST /cases/{case_id}/override`

Proposes a clinician's override of the ESI level, as a new record linked to the latest approved record.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_EDITOR`, and a verified operator identity (`sub`) |
| Idempotent | no. Each call makes a new proposal. |
| Limits | `rationale` 500 characters |

**Input**

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `case_id` | string (path) | yes | | 1 to 128 characters. |
| `esi_level` | integer | yes | | 1 to 5. |
| `rationale` | string | yes | | 1 to 500 characters, not blank. Stored as `override_reason`. Clinical free text. |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `case_id` | string | |
| `status` | string | `queued`. |
| `esi_level` | integer | The new level. |
| `overrides` | string | Id of the record this override replaces. |
| `pending_change_id` | string | Id of the proposal. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `case_id`, `esi_level` or `rationale` fails its rule, or the body is not an object. | Fix the field the message names. |
| `K9O_UNAUTHORIZED` | 401 | The call carried no verified operator identity. | Use an operator token with a `sub`. |
| `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND` | 404 | No approved record exists to override. | Approve the triage first. |
| `PATIENT_TRIAGE_AGENT_READ_FAILED` | 502 | The read of the latest record failed. | Call again. |
| `PATIENT_TRIAGE_AGENT_WRITE_FAILED` | 502 | The override was not proposed. | Call again. |

**Example**: `snippets/illustrative/override-a-classification.sh`, `snippets/illustrative/override-a-classification.sh`.

### `DELETE /cases/{case_id}/records`

Deletes every approved record of one encounter: triage records and override records.

| | |
|---|---|
| Called by | operator |
| Needs | `PROJECT_ADMIN` |
| Idempotent | yes. A second call deletes 0. |
| Limits | 100 records read and deleted per round, 50 rounds (5,000 records) per call |

**Input**

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `case_id` | string (path) | yes | | 1 to 128 characters. |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `case_id` | string | Echo. |
| `deleted` | integer | Records deleted in this call. |

Proposals that are not approved are not reached.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `case_id` is empty or too long. | Send a valid id. |
| `PATIENT_TRIAGE_AGENT_ERASE_QUEUED` | 409 | A project approval policy queued a delete. The erasure is not complete. | Approve the queued change or lift the policy, then call again. |
| `PATIENT_TRIAGE_AGENT_ERASE_FAILED` | 502 | A read or delete failed, or the encounter has more than 5,000 records. | Call again; deleted records stay deleted. |

**Example**: `snippets/illustrative/erase-a-case.sh`, `snippets/illustrative/erase-a-case.sh`.

### `POST /erasure`

The platform's subject-erasure call. Only the platform's erasure process reaches this route; an operator or any other caller gets the answer an undeclared path gets, and it takes no role.

| | |
|---|---|
| Called by | the platform's subject-erasure process |
| Needs | nothing from the caller; the platform calls it with the extension's own grant |
| Idempotent | yes: it stores nothing, so a repeat of the same `deliveryId` answers the same |
| Limits | at most 500 entries in `matches`; the answer is far below the 4 KiB the platform accepts |

**Input**

| Field | Type | Required | Notes |
|---|---|---|---|
| `deliveryId` | string | yes | 1 to 128 characters. Stable across retries. |
| `erasureId` | string | yes | 1 to 128 characters. |
| `subjectId` | string | yes | 1 to 128 characters. An opaque id; the call carries no email address or name. |
| `matches` | array | no | Per declared collection: `kind`, `name` and `count` of records the platform matched. |

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `status` | string | Always `done`. |
| `outcome.deleted` | integer | Always 0: records are keyed by an encounter id you chose, so the agent cannot match the subject to a record. |
| `outcome.not_found` | integer | The collections keyed by an encounter id that it could not match: 1 (`triage_assessments`). |

The platform accepts only the outcome keys `deleted`, `anonymised`, `not_found`, `sends_cancelled`, `sends_already_out` and the extension's own declared names, each a non-negative integer.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | An id is missing or not 1 to 128 characters, or `matches` is malformed. | The platform sends a valid call; a hand-made call needs the fields above. |

Erase an encounter's approved records with `DELETE /cases/<case-id>/records`.

## 3. Tables

### `triage_assessments`

A documents collection in the project. The extension writes to it only through approved proposals and declares no schema or index for it.

| | |
|---|---|
| Written by | the approval of a proposal (`POST /cases/submit`, `POST /cases/{case_id}/override`) |
| Read by | the extension (`documents read`); anything else you grant |
| Deleted by | `DELETE /cases/{case_id}/records` (`documents delete`) |
| Retention | none set by the extension |
| Largest read | 50 records for a prompt (the newest 5 are used); the classification route reads the encounter's records and returns the newest |

| Field | Type | Null | Default | Meaning |
|---|---|---|---|---|
| `encounter_id` | string | no | | The encounter id. |
| `esi_level` | integer | no | | 1 to 5. |
| `suspected_conditions` | array of `{ condition, likelihood }` | triage only | | 1 to 8 entries. |
| `immediate_actions` | array of string | triage only | | 1 to 10 entries. |
| `critical_vitals_flagged` | boolean | triage only | | |
| `flagged_vitals` | array of string | triage only | | |
| `triage_confidence` | number | triage only | | 0 to 1. |
| `rationale` | string | triage only | | At most 600 characters. |
| `triage_model` | string | triage only | | `phi-3-mini` or `mistral-7b`, as the install setting names it; `deterministic-red-flag` for a rule classification. |
| `overrides` | string | override only | | Id of the record this one overrides. |
| `clinician_id` | string | override only | | The caller's `sub`. |
| `override_reason` | string | override only | | 1 to 500 characters. |
| `triage_at` | ISO 8601 timestamp | no | | When the proposal was made. |

"Triage only" fields are present on triage records and absent on override records. "Override only" fields are the reverse.

## 4. Settings

Four install settings, all protected (a change needs a fresh step-up). A triage that needs the model reads them again on every request; none is taken from a request body.

| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `prior_history_enabled` | boolean | `false` | | When on, the ESI level and time of up to 5 earlier approved triage records of the same encounter are added to what the model reads. |
| `inference_models_allowlist` | list | `["phi-3-mini"]` | `phi-3-mini`, `mistral-7b`; at most 2, no repeats | The models triage may call. An empty list refuses triage. |
| `default_inference_model` | enum | `phi-3-mini` | `phi-3-mini` or `mistral-7b` | The one model every triage uses. It must be in `inference_models_allowlist`, or triage is refused. |
| `audit_inference_execution_enabled` | boolean | `false` | | When on, each model call tries to emit one audit event. |

A read that fails, or a value that is not of its declared shape (not a boolean, not a list of listed values without repeats, not one of the two models), answers 503 `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE`; a default model outside the allowed models answers 409 `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE`. In both cases nothing is sent to the model, and the agent never falls back to another model or turns history on. A case with a positive `red_flag_checklist` reads no setting: it is classified by rule, with no model call and no history read.

Model: `llm.default` is `phi-3-mini`; `llm.compatibility` is `phi-3-mini` and `mistral-7b`.

## 5. Events the extension writes

The agent sends no notifications. When `audit_inference_execution_enabled` is on, each model call tries to emit `extension.patient-triage-agent.inference_executed` (the model, the outcome `ok`, `parse_failed` or `inference_failed`, and `tokens_used`; nothing from the encounter). The platform does not accept extension audit events yet, so the emit is best effort: no event is written until it does, a refused emit never changes the triage, and the answer then carries `audit: failed`. A rule classification (positive red-flag checklist) makes no model call and emits nothing.

## 6. Errors

All errors use the envelope `{ "ok": false, "error": string, "code": string }`; `COLLECTION_MISSING` adds `collection`. `error` is a fixed message, except `K9O_VALIDATION_ERROR`, whose message names the field. No error carries a `reason`.

| Code | Status | Condition | A retry can succeed |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body or path value breaks a rule in section 2. | After you fix it. |
| `K9O_UNAUTHORIZED` | 401 | The override call carried no verified operator identity. | After you call with one. |
| `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND` | 404 | No approved record exists for the encounter. | After approval. |
| `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` | 422 | The model's answer failed a shape, consistency or critical-vitals check. | Yes, the model may answer differently. |
| `PATIENT_TRIAGE_AGENT_RED_FLAG_ESCALATION_REQUIRED` | 422 | ESI 1 without a critical vital flag or a stated life-threat. | Possibly; a clinician should triage the case. |
| `PATIENT_TRIAGE_AGENT_CLINICAL_SUMMARY_CITATION_MISSING` | 422 | High-acuity answer with a rationale under 20 characters. | Possibly; a clinician should triage the case. |
| `PATIENT_TRIAGE_AGENT_INFERENCE_FAILED` | 502 | The model call failed. | Yes. |
| `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE` | 503 | The install settings could not be read or one is not valid; nothing was sent to the model. | Yes. |
| `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE` | 409 | The default model is not in the allowed models; nothing was sent to the model. | After the setting is corrected. |
| `PATIENT_TRIAGE_AGENT_HISTORY_FAILED` | 502 | `prior_history_enabled` is on and the earlier records could not be read. | Yes. |
| `PATIENT_TRIAGE_AGENT_WRITE_FAILED` | 502 | A proposal was not made. | Yes, once the cause is fixed. |
| `PATIENT_TRIAGE_AGENT_READ_FAILED` | 502 | A collection read failed. | Yes. |
| `PATIENT_TRIAGE_AGENT_ERASE_QUEUED` | 409 | A delete was queued for approval and not applied. | After the queued change is approved or the policy is lifted. |
| `PATIENT_TRIAGE_AGENT_ERASE_FAILED` | 502 | A read or delete failed, or the encounter has more than 5,000 records. | Yes. |
| `COLLECTION_MISSING` | 409 | The `triage_assessments` collection does not exist in the project. The body also carries `collection`. Any route can return it. | After an operator creates the collection. |
