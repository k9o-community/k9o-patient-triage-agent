# Patient Triage Agent: usage guide

Tasks in the order an integrator and an operator do them. The first task ends in a proposal you can see; the rest build on it. For field details see [api-reference.md](api-reference.md). For limits and stored data see [README.md](README.md).

The agent is decision support. Every result is a proposal for a clinician and an admin to review; an admin approves it in the platform approval queue.

Every snippet uses these placeholders. Fill them before you run a snippet:

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your Kilimanjaro gateway. |
| `<project-slug>` | The slug of the project the extension is installed in. |
| `K9O_OPERATOR_TOKEN` | Environment variable that holds an operator token. Never write the token into a file. |
| `<operator-id>` | The `sub` of the operator who called the override route. |
| `<record-id>` | The id of an approved record in `triage_assessments`. |
| `<pending-change-id>` | The id of a proposal. |

Operators reach this extension only through the extension forwarder, signed in with a Console or CLI session. A personal access token is refused.

## Tasks

0. [Create the collections](#create-the-collections)
1. [Triage the first case and read the proposal](#1-triage-the-first-case-and-read-the-proposal)
2. [Approve a triage](#2-approve-a-triage)
3. [Read the classification back](#3-read-the-classification-back)
4. [Record a clinician's override](#4-record-a-clinicians-override)
5. [Erase an encounter's records](#5-erase-an-encounters-records)
6. [Change what the agent is told](#6-change-what-the-agent-is-told)

## Create the collections

Reader: operator.

An operator creates the collections the agent uses; the extension does not create them. Create this one before the first call, in the Console under Data > Collections:

| Collection | Used for |
|---|---|
| `triage_assessments` | Proposals are made to it (`documents propose`), approved records are read back from it (`documents read`) and erasure deletes from it (`documents delete`). |

Until it exists, every route that reaches it answers 409 `COLLECTION_MISSING` with the collection name in `collection`. Create the collection and call again.

## 1. Triage the first case and read the proposal

Reader: integrator.

**Goal.** Send one encounter and see its ESI level, suspected conditions and immediate actions as a queued proposal.

**Before you start.**

- The extension is installed in the project.
- You hold an operator token with the `PROJECT_EDITOR` role or higher, in `K9O_OPERATOR_TOKEN`.
- An admin of the project can approve the result in the platform approval queue (task 2).

**Steps.**

1. Call `POST /cases/submit` with `Authorization: Bearer <operator-token>` and a JSON body. `encounter_id`, `patient_age_years` and `chief_complaint` are required. `source` (a label of 1 to 32 lowercase letters, digits or hyphens), `vitals`, `history_flags`, `nurse_observations`, `arrival_at` and `red_flag_checklist` are optional. If any `red_flag_checklist` item is true, the case is ESI 1 by rule, the model is not called, and the answer carries `red_flag_escalation: true`; act on it at once, the agent sends no alert. Field rules are in the [reference](api-reference.md#post-casessubmit).
2. Read the response. On HTTP 200 it carries `case_id` (your `encounter_id`), `status`, `esi_level` (1 to 5), `suspected_conditions`, `immediate_actions`, `vitals_assessment`, `confidence` and `rationale`. The content comes from the model and differs between calls.

**Check.** The response has `status: "queued"`. The `triage_assessments` collection holds nothing yet; `GET /cases/enc-2041/classification` answers 404 until the proposal is approved.

**When it goes wrong.**

- 400 `K9O_VALIDATION_ERROR`: the message names the field, for example `source must be a label of 1 to 32 characters: lowercase letters, digits and hyphens`. The message never repeats the value you sent.
- 422 `PATIENT_TRIAGE_AGENT_MODEL_OUTPUT_INVALID`, `PATIENT_TRIAGE_AGENT_RED_FLAG_ESCALATION_REQUIRED` or `PATIENT_TRIAGE_AGENT_CLINICAL_SUMMARY_CITATION_MISSING`: the model's answer failed a check (README "Checks applied to the model's answer"). Nothing was proposed. For the last two, have a clinician triage the case.
- 503 `PATIENT_TRIAGE_AGENT_SETTINGS_UNAVAILABLE`: the install settings could not be read or one is not valid; nothing was sent to the model. Send again, or correct the setting.
- 409 `PATIENT_TRIAGE_AGENT_SETTING_REFUSES_TRIAGE`: the default model is not in the allowed models; nothing was sent to the model. Correct the install settings.
- 502 `PATIENT_TRIAGE_AGENT_HISTORY_FAILED` or `PATIENT_TRIAGE_AGENT_INFERENCE_FAILED`: a read or the model call failed. Send the case again.

Every failure returns the envelope `{ "ok": false, "error", "code" }`; the [reference](api-reference.md#6-errors) lists each code.

**Next.** [Approve a triage](#2-approve-a-triage).

## 2. Approve a triage

Reader: operator, admin.

**Goal.** Turn the queued proposal into a stored triage record.

**Before you start.** A proposal from task 1. An admin of the project approves it in the platform approval queue.

**Steps.**

1. Open the project's Approvals in the Console.
2. Open the proposal for the `triage_assessments` collection. It carries `encounter_id`, `esi_level`, `suspected_conditions`, `immediate_actions`, `critical_vitals_flagged`, `flagged_vitals`, `triage_confidence`, `rationale`, `triage_model` and `triage_at`.
3. Approve it, or reject it. The approval is a person's decision; the agent never approves.

**Check.** After approval, `GET /cases/enc-2041/classification` answers 200 (task 3). After a rejection it keeps answering 404.

**When it goes wrong.**

- The proposal is not in Approvals: the submit call did not answer 200. A 502 `PATIENT_TRIAGE_AGENT_WRITE_FAILED` means no proposal was made; send the case again after checking that the `triage_assessments` collection exists and the extension holds its grants.

**Next.** [Read the classification back](#3-read-the-classification-back).

## 3. Read the classification back

Reader: integrator.

**Goal.** Read the latest approved record of an encounter.

**Before you start.** At least one approved record. An operator token with the `PROJECT_VIEWER` role or higher.

**Steps.**

1. Run `snippets/illustrative/read-a-classification.sh` (curl twin: `snippets/illustrative/read-a-classification.sh`).

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/usr/bin/env bash
# Read the latest approved classification of one case. Needs the PROJECT_VIEWER role.
set -euo pipefail
gateway_url="<gateway-url>"
project_slug="<project-slug>"
case_id="enc-2041"
: "${K9O_OPERATOR_TOKEN:?Set K9O_OPERATOR_TOKEN to an operator token.}"

curl --silent --show-error --write-out '\nHTTP %{http_code}\n' \
  --request GET \
  --header "Authorization: Bearer ${K9O_OPERATOR_TOKEN}" \
  "${gateway_url}/@${project_slug}/extensions/patient-triage-agent/api/cases/${case_id}/classification"
```

The agent answers HTTP 200 with the latest approved record, newest by `triage_at`. The fields are in the [reference](api-reference.md#get-casescase_idclassification).

**Check.** `status` is `classified` for a triage record and `overridden` when the latest approved record is a clinician override (task 4).

**When it goes wrong.**

- 404 `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND`: the encounter id is wrong, or no proposal is approved yet.

- 502 `PATIENT_TRIAGE_AGENT_READ_FAILED`: the collection read failed. Call again.

**Next.** [Record a clinician's override](#4-record-a-clinicians-override).

## 4. Record a clinician's override

Reader: integrator, for a clinician who disagrees with the ESI level.

**Goal.** Propose a different ESI level for a case, with a reason, as a new record linked to the one it replaces.

**Before you start.**

- The case has an approved record (task 3 answers 200).
- An operator token with the `PROJECT_EDITOR` role or higher that carries a verified identity. The agent records that identity as the clinician; the request body cannot name anyone.

**Steps.**

1. Run `snippets/illustrative/override-a-classification.sh` (curl twin: `snippets/illustrative/override-a-classification.sh`). `esi_level` is 1 to 5. `rationale` is 1 to 500 characters of clinical free text: keep it to the reason and leave out identifiers, because the record is patient data.

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/usr/bin/env bash
# Propose a clinician's override of a case's classification. Needs the PROJECT_EDITOR role.
set -euo pipefail
gateway_url="<gateway-url>"
project_slug="<project-slug>"
case_id="enc-2041"
: "${K9O_OPERATOR_TOKEN:?Set K9O_OPERATOR_TOKEN to an operator token.}"

curl --silent --show-error --write-out '\nHTTP %{http_code}\n' \
  --request POST \
  --header "Authorization: Bearer ${K9O_OPERATOR_TOKEN}" \
  --header "Content-Type: application/json" \
  --data '{
  "esi_level": 1,
  "rationale": "Developing hypotension on re-check; resuscitation bay."
}' \
  "${gateway_url}/@${project_slug}/extensions/patient-triage-agent/api/cases/${case_id}/override"
```

The agent answers HTTP 200 with `case_id`, `status` (`queued`), `esi_level` (the new level), `overrides` (the id of the record it replaces) and `pending_change_id` (the id of the proposal).

2. Approve the override in Approvals, as in task 2.
3. Read the classification again (task 3). The latest approved record is the override: `status` is `overridden` and it carries `overrides`, `clinician_id`, `override_reason` and `triage_at`.

An override record holds only its own fields. The conditions and actions of the record it overrides are not repeated in it.

**Check.** `status` is `overridden` and `overrides` is the id of the earlier record. The case stays `overridden` until a later triage or override is approved.

**When it goes wrong.**

- 404 `PATIENT_TRIAGE_AGENT_CLASSIFICATION_NOT_FOUND`: no approved record exists to override. Approve the triage first.
- 401 `K9O_UNAUTHORIZED`: the call carried no verified identity. Use an operator token that has a `sub`.
- 400 `K9O_VALIDATION_ERROR`: `esi_level must be an integer from 1 to 5`, or `rationale must be a string of 1 to 500 characters`.
- 502 `PATIENT_TRIAGE_AGENT_READ_FAILED` or `PATIENT_TRIAGE_AGENT_WRITE_FAILED`: the read or the proposal failed. Nothing was proposed. Call again.

**Next.** [Erase an encounter's records](#5-erase-an-encounters-records), when a request to erase arrives.

## 5. Erase an encounter's records

Reader: operator.

**Goal.** Delete every approved triage and override record that holds an encounter id, to answer an erasure request.

**Before you start.** An operator token with the `PROJECT_ADMIN` role. You know the encounter id you sent.

**Steps.**

1. Run `snippets/illustrative/erase-a-case.sh` (curl twin: `snippets/illustrative/erase-a-case.sh`).

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/usr/bin/env bash
# Delete every approved triage record of one case. Needs the PROJECT_ADMIN role.
set -euo pipefail
gateway_url="<gateway-url>"
project_slug="<project-slug>"
case_id="enc-2041"
: "${K9O_OPERATOR_TOKEN:?Set K9O_OPERATOR_TOKEN to an operator token.}"

curl --silent --show-error --write-out '\nHTTP %{http_code}\n' \
  --request DELETE \
  --header "Authorization: Bearer ${K9O_OPERATOR_TOKEN}" \
  "${gateway_url}/@${project_slug}/extensions/patient-triage-agent/api/cases/${case_id}/records"
```

The agent answers HTTP 200 with `case_id` and `deleted`, the number of records it deleted. It counts an encounter's triage records and override records together.

2. Reject any proposal for this encounter that is still waiting in Approvals. The erase route does not reach a proposal that is not approved.
3. Remove the encounter's data from the source system and from any copy you made of the agent's answers. The agent stored none of the inputs.

**Check.** `GET /cases/enc-2041/classification` answers 404. A second erase call answers `deleted: 0`.

**When the platform erases a person.** The platform calls `POST /erasure`. The agent keys its records by the encounter id you chose, so it cannot match the person to a record and answers `deleted: 0` and `not_found: 1`: the receipt shows nothing was matched, not that the data is gone. Run this task for each encounter of that person.

**When it goes wrong.**

- 409 `PATIENT_TRIAGE_AGENT_ERASE_QUEUED`: a project approval policy queued the delete instead of applying it. The erasure is not complete. Approve the queued change in Approvals, or lift the policy, and call again.
- 502 `PATIENT_TRIAGE_AGENT_ERASE_FAILED`: a delete failed. Call again; records already deleted stay deleted. One call removes at most 5,000 records.

**Next.** [Triage the first case and read the proposal](#1-triage-the-first-case-and-read-the-proposal) for the next encounter.

## 6. Change what the agent is told

Reader: integrator.

**Goal.** Decide what the model sees about an encounter.

**Before you start.** Task 1 works.

**Steps.**

1. Know what the model reads: `encounter_id`, `source` when sent, `patient_age_years`, `arrival_at`, the first 800 characters of `chief_complaint`, `history_flags`, the vitals, the first 600 characters of `nurse_observations`, and, only when the `prior_history_enabled` install setting is on (off by default), the ESI level and time of up to 5 earlier approved triage records of the same encounter. A vital you leave out is shown as not recorded.
2. To change what the agent weighs, change what you send. Put the facts that matter first in `chief_complaint` and `nurse_observations`, inside the first 800 and 600 characters.
3. To keep a detail away from the model, leave it out. Send the vitals you have: the agent checks a critical vital you send against the model's `critical_vitals_flagged`, and it cannot check one you leave out.

The agent has no setting for the instructions it gives the model and no way to name a model in the request. The model is the one the `default_inference_model` install setting names (`phi-3-mini` unless changed), and only if `inference_models_allowlist` lists it.

**Check.** Triage the same encounter with and without the change and compare `rationale`.

**When it goes wrong.**

- The answer ignores a detail after the first 800 characters of the complaint: move the detail earlier.

**Next.** [Read the classification back](#3-read-the-classification-back).
