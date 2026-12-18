#!/usr/bin/env bash
# Creates the SECOTRON OpenTofu state store once: resource group rg-secotron-tfstate with a
# storage account (Entra ID auth only, no shared keys, blob versioning + soft delete) and a
# "tfstate" container. Idempotent. Every SECOTRON-wide OpenTofu unit keeps its state here,
# under its own key (this repo: secotron/code-signing.tfstate).
#
# Usage: scripts/bootstrap-state.sh            (az CLI logged in, subscription selected)
# Env:   LOCATION (westeurope), STATE_RG (rg-secotron-tfstate), STATE_ACCOUNT (stsecotrontfstate)
set -euo pipefail

LOCATION="${LOCATION:-westeurope}"
STATE_RG="${STATE_RG:-rg-secotron-tfstate}"
STATE_ACCOUNT="${STATE_ACCOUNT:-stsecotrontfstate}"
TAGS=(owner=SECOTRON purpose=tfstate managed-by=script)

echo "==> resource group $STATE_RG ($LOCATION)"
az group create -n "$STATE_RG" -l "$LOCATION" --tags "${TAGS[@]}" -o none

echo "==> storage account $STATE_ACCOUNT"
if ! az storage account show -n "$STATE_ACCOUNT" -g "$STATE_RG" -o none 2>/dev/null; then
  az storage account create -n "$STATE_ACCOUNT" -g "$STATE_RG" -l "$LOCATION" \
    --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 \
    --allow-blob-public-access false --allow-shared-key-access false \
    --tags "${TAGS[@]}" -o none
fi
az storage account blob-service-properties update -n "$STATE_ACCOUNT" -g "$STATE_RG" \
  --enable-versioning true --enable-delete-retention true --delete-retention-days 30 \
  --enable-container-delete-retention true --container-delete-retention-days 30 -o none

echo "==> Storage Blob Data Contributor for the signed-in user"
scope=$(az storage account show -n "$STATE_ACCOUNT" -g "$STATE_RG" --query id -o tsv)
me=$(az ad signed-in-user show --query id -o tsv)
az role assignment create --assignee-object-id "$me" --assignee-principal-type User \
  --role "Storage Blob Data Contributor" --scope "$scope" -o none 2>/dev/null || true

echo "==> container tfstate"
for _ in 1 2 3 4 5 6; do
  # Data-plane RBAC takes a minute or two to propagate after the role assignment.
  if az storage container create -n tfstate --account-name "$STATE_ACCOUNT" --auth-mode login -o none 2>/dev/null; then
    echo "done: $STATE_ACCOUNT/tfstate"
    exit 0
  fi
  sleep 20
done
echo "container creation failed (RBAC still propagating?): run this script again" >&2
exit 1
