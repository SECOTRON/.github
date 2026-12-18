#!/usr/bin/env bash
# Applies this repository's settings, security features and rulesets. Idempotent.
# Usage: GH_TOKEN=... scripts/apply-repo-settings.sh   (REPO defaults to SECOTRON/.github)
# ok() always succeeds, so "cmd && ok || warn" is a safe if/else here.
# shellcheck disable=SC2015
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="${REPO:-SECOTRON/.github}"
ok() { printf '  ✓ %s\n' "$1"; }
warn() { printf '  ! %s\n' "$1" >&2; }

echo "==> repository settings"
gh api -X PATCH "repos/$REPO" --silent \
  -F has_issues=true -F has_projects=false -F has_wiki=false \
  -F allow_squash_merge=true -F allow_rebase_merge=true -F allow_merge_commit=false \
  -F delete_branch_on_merge=true -F allow_update_branch=true \
  -f description="SECOTRON organisation defaults and shared workflows (Azure Artifact Signing for releases)" \
  -f homepage="https://www.secotron.eu" && ok "merge options, description"

echo "==> security features"
gh api -X PATCH "repos/$REPO" --silent --input - <<'JSON' && ok "secret scanning + push protection" || warn "secret scanning"
{ "security_and_analysis": {
    "secret_scanning": { "status": "enabled" },
    "secret_scanning_push_protection": { "status": "enabled" },
    "secret_scanning_non_provider_patterns": { "status": "enabled" },
    "secret_scanning_validity_checks": { "status": "enabled" } } }
JSON
gh api -X PUT "repos/$REPO/private-vulnerability-reporting" --silent && ok "private vulnerability reporting" || warn "private vulnerability reporting"
gh api -X PUT "repos/$REPO/vulnerability-alerts" --silent && ok "Dependabot alerts" || warn "Dependabot alerts"
gh api -X PUT "repos/$REPO/automated-security-fixes" --silent && ok "Dependabot security updates" || warn "Dependabot security updates"
gh api -X PUT "repos/$REPO/actions/permissions/workflow" --silent \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false && ok "GITHUB_TOKEN read-only by default"
gh api -X PUT "repos/$REPO/actions/permissions" --silent -F enabled=true -f allowed_actions=all \
  -F sha_pinning_required=true 2>/dev/null && ok "actions must be SHA-pinned" || warn "SHA pinning policy"
# Let other SECOTRON repos call the reusable workflows (public repo: always allowed; kept explicit).
gh api -X PUT "repos/$REPO/actions/permissions/access" --silent -f access_level=organization 2>/dev/null \
  && ok "workflow access: organization" || true

echo "==> rulesets"
existing=$(gh api "repos/$REPO/rulesets" --jq '.[] | "\(.id)\t\(.name)"')
for f in .github/rulesets/*.json; do
  name=$(jq -r .name "$f")
  id=$(awk -F'\t' -v n="$name" '$2 == n { print $1 }' <<<"$existing")
  if [ -n "$id" ]; then
    gh api -X PUT "repos/$REPO/rulesets/$id" --input "$f" --silent && ok "ruleset '$name' updated" || warn "ruleset '$name'"
  else
    gh api -X POST "repos/$REPO/rulesets" --input "$f" --silent && ok "ruleset '$name' created" || warn "ruleset '$name'"
  fi
done

echo "==> labels"
for l in "dependencies:0366d6" "github-actions:000000" "infra:5319e7"; do
  gh label create "${l%%:*}" --repo "$REPO" --color "${l##*:}" --force >/dev/null && ok "label ${l%%:*}"
done
