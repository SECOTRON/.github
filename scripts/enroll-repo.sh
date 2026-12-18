#!/usr/bin/env bash
# Enrolls a GitHub repository for release signing with SECOTRON's Artifact Signing account:
#   1. adds it to infra/code-signing/enrolled-repos.auto.tfvars.json (OIDC subject prefix from
#      the GitHub API, so the immutable repo:OWNER@ID/NAME@ID form is used when enabled),
#   2. runs `tofu apply` (creates the Entra federated credential for its environment),
#   3. creates the environment in the repo, limited to main and v* tags,
#   4. stores the signing coordinates as environment variables.
# Idempotent. Commit the changed tfvars file afterwards (via a pull request).
#
# Usage: GH_TOKEN=... scripts/enroll-repo.sh OWNER/REPO [ENVIRONMENT]
#        AUTO_APPROVE=1 skips the tofu confirmation prompt.
# Needs: az (logged in), gh, jq, tofu; ARM_SUBSCRIPTION_ID defaults to the az CLI subscription.
set -euo pipefail

REPO="${1:?usage: enroll-repo.sh OWNER/REPO [ENVIRONMENT]}"
ENV_NAME="${2:-release-signing}"
UNIT="$(cd "$(dirname "$0")/../infra/code-signing" && pwd)"
TFVARS="$UNIT/enrolled-repos.auto.tfvars.json"
export ARM_SUBSCRIPTION_ID="${ARM_SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"

[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "not OWNER/REPO: $REPO" >&2; exit 2; }
[[ "$ENV_NAME" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "bad environment name: $ENV_NAME" >&2; exit 2; }

echo "==> OIDC subject prefix of $REPO"
prefix=$(gh api "repos/$REPO/actions/oidc/customization/sub" --jq .sub_claim_prefix)
[ -n "$prefix" ] || { echo "could not read the OIDC subject prefix" >&2; exit 1; }
echo "    $prefix:environment:$ENV_NAME"

echo "==> $TFVARS"
tmp=$(mktemp)
jq --arg r "$REPO" --arg p "$prefix" --arg e "$ENV_NAME" \
  '.enrolled_repos[$r] = {subject_prefix: $p, environment: $e}' "$TFVARS" >"$tmp"
mv "$tmp" "$TFVARS"

echo "==> tofu apply (federated credential)"
tofu -chdir="$UNIT" init -input=false >/dev/null
apply_args=(-input=false)
[ "${AUTO_APPROVE:-0}" = 1 ] && apply_args+=(-auto-approve)
tofu -chdir="$UNIT" apply "${apply_args[@]}"
out=$(tofu -chdir="$UNIT" output -json)
val() { jq -r --arg k "$1" '.[$k].value // empty' <<<"$out"; }

echo "==> environment $ENV_NAME in $REPO (deployments from main and v* tags only)"
gh api -X PUT "repos/$REPO/environments/$ENV_NAME" --silent --input - <<'JSON'
{ "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true } }
JSON
existing=$(gh api "repos/$REPO/environments/$ENV_NAME/deployment-branch-policies" \
  --jq '.branch_policies[] | "\(.type // "branch"):\(.name)"')
for policy in branch:main tag:v*; do
  if ! grep -qxF "$policy" <<<"$existing"; then
    gh api -X POST "repos/$REPO/environments/$ENV_NAME/deployment-branch-policies" --silent \
      -f name="${policy#*:}" -f type="${policy%%:*}"
  fi
  echo "    allow $policy"
done

echo "==> environment variables"
setvar() {
  if [ -n "$2" ]; then
    gh variable set "$1" --repo "$REPO" --env "$ENV_NAME" --body "$2"
    echo "    $1"
  else
    echo "    $1 not set yet (run scripts/finish-setup.sh after identity validation)" >&2
  fi
}
setvar AZURE_SIGNING_CLIENT_ID "$(val azure_signing_client_id)"
setvar AZURE_TENANT_ID "$(val azure_tenant_id)"
setvar AZURE_SUBSCRIPTION_ID "$(val azure_subscription_id)"
setvar ARTIFACT_SIGNING_ENDPOINT "$(val artifact_signing_endpoint)"
setvar ARTIFACT_SIGNING_ACCOUNT "$(val artifact_signing_account)"
setvar ARTIFACT_SIGNING_PROFILE "$(val artifact_signing_profile)"

echo "Done. Commit infra/code-signing/enrolled-repos.auto.tfvars.json."
