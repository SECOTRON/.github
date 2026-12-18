#!/usr/bin/env bash
# Run once identity validation has succeeded in the portal:
#   1. creates the PublicTrust certificate profile from the validation,
#   2. records its name in infra/code-signing/profile.auto.tfvars.json and runs `tofu apply`,
#      which grants the GitHub identity "Artifact Signing Certificate Profile Signer" on it,
#   3. sets ARTIFACT_SIGNING_PROFILE in the environment of every enrolled repository.
# Idempotent. Commit profile.auto.tfvars.json afterwards (via a pull request).
#
# Usage: GH_TOKEN=... scripts/finish-setup.sh IDENTITY_VALIDATION_ID [PROFILE_NAME]
#        (the ID is on the portal's Identity validation page; PROFILE_NAME defaults to secotron-public)
#        AUTO_APPROVE=1 skips the tofu confirmation prompt.
set -euo pipefail

VALIDATION_ID="${1:?usage: finish-setup.sh IDENTITY_VALIDATION_ID [PROFILE_NAME]}"
PROFILE="${2:-secotron-public}"
UNIT="$(cd "$(dirname "$0")/../infra/code-signing" && pwd)"
export ARM_SUBSCRIPTION_ID="${ARM_SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"

[[ "$VALIDATION_ID" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "not a validation id (GUID): $VALIDATION_ID" >&2; exit 2; }
[[ "$PROFILE" =~ ^[A-Za-z][A-Za-z0-9-]{4,99}$ ]] || { echo "bad profile name: $PROFILE" >&2; exit 2; }

tofu -chdir="$UNIT" init -input=false >/dev/null
out=$(tofu -chdir="$UNIT" output -json)
val() { jq -r --arg k "$1" '.[$k].value // empty' <<<"$out"; }
ACCOUNT=$(val artifact_signing_account)
RG=$(az resource show --ids "$(val artifact_signing_account_id)" --query resourceGroup -o tsv)

az extension add --name artifact-signing --only-show-errors >/dev/null 2>&1 || true

echo "==> certificate profile $PROFILE (PublicTrust) on $ACCOUNT"
if az artifact-signing certificate-profile show -g "$RG" --account-name "$ACCOUNT" -n "$PROFILE" -o none 2>/dev/null; then
  echo "    exists"
else
  az artifact-signing certificate-profile create -g "$RG" --account-name "$ACCOUNT" -n "$PROFILE" \
    --profile-type PublicTrust --identity-validation-id "$VALIDATION_ID" -o none
fi
az artifact-signing certificate-profile show -g "$RG" --account-name "$ACCOUNT" -n "$PROFILE" \
  --query "{status:status, provisioningState:provisioningState}" -o tsv

echo "==> tofu apply (Signer role on the profile)"
jq -n --arg p "$PROFILE" '{certificate_profile_name: $p}' >"$UNIT/profile.auto.tfvars.json"
apply_args=(-input=false)
[ "${AUTO_APPROVE:-0}" = 1 ] && apply_args+=(-auto-approve)
tofu -chdir="$UNIT" apply "${apply_args[@]}"

echo "==> ARTIFACT_SIGNING_PROFILE in enrolled repositories"
while IFS=$'\t' read -r repo env; do
  gh variable set ARTIFACT_SIGNING_PROFILE --repo "$repo" --env "$env" --body "$PROFILE"
  echo "    $repo ($env)"
done < <(jq -r '.enrolled_repos | to_entries[] | "\(.key)\t\(.value.environment // "release-signing")"' \
  "$UNIT/enrolled-repos.auto.tfvars.json")

echo "Done. Commit infra/code-signing/profile.auto.tfvars.json."
