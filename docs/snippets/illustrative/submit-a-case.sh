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
