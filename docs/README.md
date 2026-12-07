# Patient Triage Agent

The Patient Triage Agent reads one patient encounter that you send in a request (age, chief complaint, vitals, history flags, nurse observations) and asks a language model for an Emergency Severity Index (ESI) level from 1 to 5, suspected conditions, immediate actions and a vitals assessment. It queues the result as a proposal that an admin approves in the platform approval queue. It is decision support for a clinician; it is not a clinical decision.

This page is for evaluators and integrators. Operators also need [api-reference.md](api-reference.md) and section [5. Troubleshooting](#5-troubleshooting).

## Contents

1. [Quick start](#1-quick-start)
2. [What it does and does not do](#2-what-it-does-and-does-not-do)
3. [Requirements](#3-requirements)
4. [Install and configure](#4-install-and-configure)
5. [Troubleshooting](#5-troubleshooting)
6. [What it stores and where it sends data](#6-what-it-stores-and-where-it-sends-data)
7. [Limits](#7-limits)
8. [Placeholders](#8-placeholders)
9. [Where to go next](#9-where-to-go-next)

## 1. Quick start

You need these in place before you call a route:

- The extension is installed and enabled in the project (section 4).
- You hold an operator token with the `PROJECT_EDITOR` role or higher for the project. For the override route the token also carries a verified identity (`sub`).
- An admin of the project is available to approve proposals in the platform approval queue. Nothing is stored until one approves.
- The documents collection `triage_assessments` exists in the project and the extension holds its grants (section 3).
- You have filled the placeholders in section 8: `<gateway-url>`, `<project-slug>` and the operator token.

The first route you call is `POST /cases/submit`. It needs `encounter_id` (1 to 128 characters), `patient_age_years` (integer, 0 to 130) and `chief_complaint` (1 to 2,000 characters). `source` (a label of 1 to 32 lowercase letters, digits or hyphens), `vitals`, `history_flags`, `nurse_observations`, `arrival_at` and `red_flag_checklist` are optional. The response carries `status: "queued"` and the model's classification, or, when a `red_flag_checklist` item is true, ESI 1 assigned by rule without the model and `red_flag_escalation: true`; `GET /cases/{case_id}/classification` answers 404 until an admin approves the proposal in the platform approval queue. Fields, limits and errors are in [api-reference.md](api-reference.md#post-casessubmit). The first task in [usage-guide.md](usage-guide.md#1-triage-the-first-case-and-read-the-proposal) walks through it.

Set `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN` ([Placeholders](#8-placeholders)), then make the first call:

Illustrative: shows the shape of the call. Replace the placeholders for your project.

```sh
#!/usr/bin/env bash
# Triage one encounter and queue the result for clinician approval. Needs the PROJECT_EDITOR role.
set -euo pipefail
gateway_url="<gateway-url>"
project_slug="<project-slug>"
: "${K9O_OPERATOR_TOKEN:?Set K9O_OPERATOR_TOKEN to an operator token.}"

curl --silent --show-error --write-out '\nHTTP %{http_code}\n' \
  --request POST \
  --header "Authorization: Bearer ${K9O_OPERATOR_TOKEN}" \
  --header "Content-Type: application/json" \
  --data '{
  "encounter_id": "enc-2041",
  "source": "intake-1",
  "patient_age_years": 58,
  "chief_complaint": "Chest tightness since this morning, spreading to the left arm.",
  "vitals": {
    "heart_rate_bpm": 112,
    "systolic_bp_mmhg": 148,
    "diastolic_bp_mmhg": 92,
    "respiratory_rate": 20,
    "spo2_percent": 96,
    "temperature_celsius": 36.8,
    "glasgow_coma_scale": 15
  },
  "history_flags": [
    "chest_pain_history",
    "anticoagulant_use"
  ],
  "nurse_observations": "Pale, sweating, anxious."
}' \
  "${gateway_url}/@${project_slug}/extensions/patient-triage-agent/api/cases/submit"
```

Next: the [usage guide](usage-guide.md) and the [snippets](snippets/).

## 2. What it does and does not do

It does:

- Triage one encounter per call and return: `esi_level` (1 resuscitation, 2 emergent, 3 urgent, 4 less urgent, 5 non-urgent), 1 to 8 suspected conditions with a likelihood from 0 to 1, 1 to 10 immediate actions, a vitals assessment, a confidence from 0 to 1 and a rationale of at most 600 characters.
- Queue every triage as a proposal in the project's `triage_assessments` collection. Nothing is written to the collection until an admin approves the proposal in the platform approval queue.
- When the `prior_history_enabled` install setting is on (off by default), read the encounter's earlier approved triage records (up to the 5 newest, ESI level and time only) into the prompt, so a re-triage sees what was decided before.
- Refuse a model answer that breaks the checks in ["Checks applied to the model's answer"](#checks-applied-to-the-models-answer).
- Read the latest approved record of an encounter back.
- Accept a clinician's override of the ESI level as a new proposal, linked to the record it overrides and stamped with the caller's verified identity.
- Delete every approved record of one encounter, for an erasure request.
- Use the model the `default_inference_model` install setting names (`phi-3-mini` unless you change it), and only if `inference_models_allowlist` lists it. The model is not read from the request.

It does not:

- Take encounters from another system. The encounter is the request body. `source` is an optional label (a label of 1 to 32 lowercase letters, digits or hyphens); the agent does not connect to any system and does not receive events.
- Replace a clinician. The model's ESI level and conditions are a proposal; an admin approves or rejects them in the platform approval queue.
- Approve anything itself, or act on a triage: it does not route a patient, page anyone, open an order or draft a clinical summary.
- Use the P1 to P4 acuity scale, a symptom questionnaire or a patient portal. It has no Console page.
- Check that the caller is a clinician. An override records the caller's identity; the project's roles and approvals decide who may call and approve.
- Apply pediatric thresholds. The critical-vitals thresholds in ["Checks applied to the model's answer"](#checks-applied-to-the-models-answer) are the same for every age.
- Store the chief complaint, nurse observations, age, source, vitals or history flags. The stored record holds the model's classification and the encounter id.
- Send notifications of its own, run on a schedule, or accept webhooks. When `audit_inference_execution_enabled` is on it tries to emit one audit event per model call; no event is written until the platform accepts extension audit events.
- Show a proposal before approval. The classification route returns approved records only.
- Match a person to a record by itself. Records carry the encounter id you chose, not an email address or a platform user id. When the platform runs a subject erasure it calls `POST /erasure` (platform only); the agent answers `done` with `deleted` 0 and `not_found` 1, so the receipt shows nothing was matched. Erase each of that person's encounters with the erase route.
- Delete a proposal that is still waiting. The erase route removes approved records; a waiting proposal goes away when a checker rejects it.

### Checks applied to the model's answer

The agent refuses an answer, proposes nothing and answers 422 when:

| Check | Answer |
|---|---|
| The answer is not a JSON object with `esi_level` 1 to 5, 1 to 8 conditions (each a non-empty `condition` and a `likelihood` from 0 to 1), 1 to 10 non-empty actions, a `vitals_assessment`, a `confidence` from 0 to 1 and a non-empty `rationale`. | `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` |
| `critical_vitals_flagged` is true with no flagged vitals, or false with some. | `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` |
| A vital you sent is critical and the model says `critical_vitals_flagged` is false. | `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` |
| `esi_level` is 1, `critical_vitals_flagged` is false and the rationale does not contain `life-threat`, `lifethreat`, `resuscitation` or `immediate` (in any letter case). | `PATIENT_TRIAGE_AGENT_RED_FLAG_ESCALATION_REQUIRED` |
| `esi_level` is 1 or 2, or `critical_vitals_flagged` is true, and the rationale is shorter than 20 characters. | `PATIENT_TRIAGE_AGENT_CLINICAL_SUMMARY_CITATION_MISSING` |

A positive red-flag checklist is not one of these refusals. When any `red_flag_checklist` item (`chest_pain`, `shortness_of_breath`, `sudden_neurological_deficit`, `severe_trauma`) is true, the agent assigns ESI 1 by rule, does not call the model, and answers 200 with `red_flag_escalation: true`. The case is still proposed and waits for an admin to approve it in the platform approval queue; the agent sends no emergency alert itself, so the caller must act on the flag. ESI 1 and 2 are always proposals that wait for a checker.

A vital is critical when: heart rate below 40 or above 140 bpm; systolic pressure below 90 or above 180 mmHg; diastolic pressure above 110 mmHg; respiratory rate below 8 or above 30; SpO2 below 92 %; temperature below 35.0 or above 39.5 degrees C; Glasgow Coma Scale below 13. A vital you leave out or send as null is never critical.

### Approving a triage

The proposal is one document for the `triage_assessments` collection. An admin opens the project's Approvals in the Console and approves or rejects it. On approval the document is written and the classification route returns it. On rejection nothing is written. An override is proposed and approved the same way.

### Routes at a glance

Every route is under `<gateway-url>/@<project-slug>/extensions/patient-triage-agent/api`.

| Route | Role | Does |
|---|---|---|
| `POST /cases/submit` | `PROJECT_EDITOR` | Triage one encounter and queue the proposal. |
| `GET /cases/{case_id}/classification` | `PROJECT_VIEWER` | Read the latest approved record of the encounter. |
| `POST /cases/{case_id}/override` | `PROJECT_EDITOR` | Propose a clinician's override of the ESI level. |
| `DELETE /cases/{case_id}/records` | `PROJECT_ADMIN` | Delete the encounter's approved records. |

## 3. Requirements

| Need | Detail |
|---|---|
| Project | A Kilimanjaro project with the extension installed. |
| Operator token | A token for an operator of the project. The role each route needs is in ["Routes at a glance"](#routes-at-a-glance). The token must carry a verified identity (`sub`) for the override route. |
| Approver | An admin of the project, who approves proposals in the platform approval queue. |
| Collection | The documents collection `triage_assessments` (see [section 6](#6-what-it-stores-and-where-it-sends-data)). |
| Model | The manifest lists `phi-3-mini` (default) and `mistral-7b`. The agent asks for the model the `default_inference_model` install setting names, `phi-3-mini` unless changed. |
| Business associate agreement | The manifest description states that the project needs one in place for protected health information. The agent does not check for it. |
| Vault secrets | None. The agent holds no credentials. |
| Permissions it holds | `documents propose`, `documents read` and `documents delete` on `triage_assessments`; `ai generate`, used with `phi-3-mini` and `mistral-7b`. |
| To run the snippets | `curl`. |

## 4. Install and configure

Install the extension from the project's extension catalogue. It has four install settings, all protected (a change needs a fresh step-up). A triage that needs the model reads them again on the request, and none is ever taken from a request body:

| Setting | Type | Default | Meaning |
|---|---|---|---|
| `prior_history_enabled` | boolean | off | When on, the ESI level and time of up to 5 earlier approved triage records of the same encounter go into what the model reads. Nothing else from those records, and no other encounter, is read. |
| `inference_models_allowlist` | list of models | `phi-3-mini` | The models triage may call: `phi-3-mini` and `mistral-7b`. |
| `default_inference_model` | one of `phi-3-mini`, `mistral-7b` | `phi-3-mini` | The one model every triage uses. It must be in the allowed models. |
| `audit_inference_execution_enabled` | boolean | off | When on, each model call tries to emit one audit event with the model, the outcome and the tokens used, and nothing from the encounter. |

A triage is refused, and nothing is sent to the model, when a setting cannot be read or is not valid (503 `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE`) or when the default model is not in the allowed models (409 `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE`). The agent never falls back to another model or turns history on. A case with a positive `red_flag_checklist` is classified by rule without the model or any history read, so no setting governs it and an unreadable setting does not delay it. The audit is best effort: a refused emit never changes the triage, and the answer then carries `audit: failed`.

The instructions the agent sends to the model are fixed in the extension. No setting changes them.

## 5. Troubleshooting

| You see | Cause | Fix |
|---|---|---|
| 400 `K9O_VALIDATION_ERROR` | A field is missing, too long or the wrong type; the message names the field and never repeats the value. | Fix the field. |
| 404 `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND` right after a submit | The proposal is not approved yet. | Have an admin approve it in the platform approval queue, then read again. |
| 422 `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID` | The model's answer failed a check in "Checks applied to the model's answer". | Send again. If it repeats with critical vitals, have a clinician triage the case. |
| 422 `PATIENT_TRIAGE_AGENT_RED_FLAG_ESCALATION_REQUIRED` | The model chose ESI 1 without a critical vital or a stated life-threat. | Have a clinician triage the case. |
| 422 `PATIENT_TRIAGE_AGENT_CLINICAL_SUMMARY_CITATION_MISSING` | A high-acuity answer came with a rationale under 20 characters. | Have a clinician triage the case. |
| 503 `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE` | The install settings could not be read, or one is not valid. Nothing was sent to the model. | Send again; if it stays, correct the setting in the Console. |
| 409 `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE` | The default model is not in the allowed models. Nothing was sent to the model. | Correct the install settings. |
| 502 `PATIENT_TRIAGE_AGENT_HISTORY_FAILED` | `prior_history_enabled` is on and the earlier records could not be read. Nothing was proposed. | Send again. |
| 502 `PATIENT_TRIAGE_AGENT_INFERENCE_FAILED` | The model call failed. | Send again. |
| 502 `PATIENT_TRIAGE_AGENT_WRITE_FAILED` | The proposal was not made: the gateway answered anything but `pending`, or the call failed. | Check that the `triage_assessments` collection exists and the extension holds its grants, then send again. |
| 401 `K9O_UNAUTHORIZED` on an override | The call carried no verified operator identity. | Call with an operator token that carries a `sub`. |
| 409 `PATIENT_TRIAGE_AGENT_ERASE_QUEUED` | A project approval policy queued the delete. The erasure is not complete. | Approve the queued change, or remove the policy, then call again. |
| 502 `PATIENT_TRIAGE_AGENT_ERASE_FAILED` | A delete failed part-way. | Call again. Records already deleted stay deleted. |

## 6. What it stores and where it sends data

**Stored.** One document per triage or override in the project's `triage_assessments` collection, written only after approval. The extension declares no table, schema or index for it. A triage record holds:

| Field | Type | Meaning |
|---|---|---|
| `encounter_id` | string | Your `encounter_id`, returned as `case_id`. |
| `esi_level` | integer | 1 to 5. |
| `suspected_conditions` | array of `{ condition, likelihood }` | 1 to 8 entries. |
| `immediate_actions` | array of string | 1 to 10 entries. |
| `critical_vitals_flagged` | boolean | |
| `flagged_vitals` | array of string | |
| `triage_confidence` | number | 0 to 1. |
| `rationale` | string | At most 600 characters. |
| `red_flags_triggered` | array of string | The checklist keys that were true; empty when none. |
| `triage_model` | string | `phi-3-mini` or `mistral-7b` (the model that classified), or `deterministic-red-flag` when a checklist item was true and the model was not called. |
| `triage_at` | ISO 8601 timestamp | When the proposal was made. |

An override record holds `encounter_id`, `esi_level`, `overrides` (the id of the record it overrides), `clinician_id`, `override_reason` (1 to 500 characters of clinical free text) and `triage_at`.

The conditions, actions and rationale are written by the model from the encounter and can repeat details of it. Treat the records as patient data. The extension sets no retention period; records stay until you delete them with the erase route or by other means.

**Sent.** The agent calls no host of its own. It sends one prompt per submit to the gateway's AI route, which runs the model. When a `red_flag_checklist` item is true no prompt is sent. The prompt holds `encounter_id`, `source` when sent, `patient_age_years`, `arrival_at`, the first 800 characters of `chief_complaint`, `history_flags`, the vitals, the first 600 characters of `nurse_observations`, and, only when `prior_history_enabled` is on, the ESI level and time of up to 5 earlier approved triage records of the encounter. With the setting off (the default) no earlier record is read.

## 7. Limits

| Limit | Value |
|---|---|
| `encounter_id`, `case_id` | 1 to 128 characters |
| `patient_age_years` | integer, 0 to 130 |
| `chief_complaint` | 1 to 2,000 characters; the first 800 reach the model |
| `nurse_observations` | at most 2,000 characters; the first 600 reach the model |
| `history_flags` | at most 50 entries of 1 to 64 characters |
| `red_flag_checklist` | only `chest_pain`, `shortness_of_breath`, `sudden_neurological_deficit`, `severe_trauma`, each a boolean |
| `vitals` | seven numbers or nulls; no range check on input |
| Earlier records read for a prompt | up to 50 read, the newest 5 used |
| Override `rationale` | 1 to 500 characters |
| Records one erase call removes | up to 5,000 (50 rounds of 100) |
| Model output | `maxTokens` 1,024, temperature 0.1 |

The extension sets no rate limit and no request body cap of its own.

## 8. Placeholders

Placeholders used in these pages:

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your Kilimanjaro gateway. |
| `<project-slug>` | The slug of the project the extension is installed in. |
| `<operator-token>` | An operator token. The snippets read it from the environment variable `K9O_OPERATOR_TOKEN`. It is the access token from a Console sign-in or from CLI device login. A personal access token is refused. |
| `<operator-id>` | The `sub` of the operator who called the override route. |
| `<record-id>` | The id of an approved record in `triage_assessments`. |
| `<pending-change-id>` | The id of a proposal. |

The snippets read these environment variables:

| Variable | Value |
|---|---|
| `K9O_GATEWAY_URL` | The value of `<gateway-url>`. |
| `K9O_PROJECT_SLUG` | The value of `<project-slug>`. |
| `K9O_OPERATOR_TOKEN` | An operator token for the project. |

## 9. Where to go next

- [usage-guide.md](usage-guide.md): triage a case, approve it, read it back, override it, erase an encounter's records.
- [api-reference.md](api-reference.md): every route, collection, setting and error.
