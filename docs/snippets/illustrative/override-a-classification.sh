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
