#!/usr/bin/env bash
# One-time setup: creates an Entra app registration federated with this
# GitHub repo, grants it Contributor on the two target RGs, and Key Vault
# Secrets User on the PaaS token secret. Outputs values to store as GitHub
# repository variables.
#
# Prereqs: az CLI logged in as a user with User Access Administrator or
# Owner on the target RGs, and Application Administrator (or Global Admin)
# in Entra ID.
set -euo pipefail

usage() {
  cat <<EOF
Usage: $0 -o <github-org> -r <github-repo> [-a <app-name>] [-s <subscription-id>] [-h <hub-rg>] [-w <workload-rg>] [-k <keyvault-name>]

  -o  GitHub organization or user              (required)
  -r  GitHub repository name                   (required)
  -a  Entra app display name                   (default: sp-gha-<repo>)
  -s  Azure subscription ID                    (default: current)
  -h  Hub resource group                       (default: rg-hub-observability-eastus)
  -w  Workload resource group                  (default: rg-workload-prod-eastus)
  -k  Key Vault holding the PaaS token         (default: kv-observability-shared)
EOF
}

APP_NAME=""
SUBSCRIPTION_ID=""
GH_ORG=""
GH_REPO=""
RG_HUB="rg-hub-observability-eastus"
RG_WORKLOAD="rg-workload-prod-eastus"
KV_NAME="kv-observability-shared"

while getopts "o:r:a:s:h:w:k:" opt; do
  case "$opt" in
    o) GH_ORG="$OPTARG" ;;
    r) GH_REPO="$OPTARG" ;;
    a) APP_NAME="$OPTARG" ;;
    s) SUBSCRIPTION_ID="$OPTARG" ;;
    h) RG_HUB="$OPTARG" ;;
    w) RG_WORKLOAD="$OPTARG" ;;
    k) KV_NAME="$OPTARG" ;;
    *) usage; exit 1 ;;
  esac
done

[[ -z "$GH_ORG" || -z "$GH_REPO" ]] && { usage; exit 1; }
[[ -z "$APP_NAME" ]] && APP_NAME="sp-gha-$GH_REPO"
[[ -z "$SUBSCRIPTION_ID" ]] && SUBSCRIPTION_ID=$(az account show --query id -o tsv)

echo "==> Creating app registration '$APP_NAME'"
APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
az ad sp create --id "$APP_ID" --only-show-errors || true
SP_OBJECT_ID=$(az ad sp show --id "$APP_ID" --query id -o tsv)

echo "==> Federating with GitHub — main branch"
az ad app federated-credential create --id "$APP_ID" --parameters @- <<EOF
{
  "name": "github-main-branch",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:$GH_ORG/$GH_REPO:ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF

for env in dev nonprod prod; do
  echo "==> Federating with GitHub — environment:$env"
  az ad app federated-credential create --id "$APP_ID" --parameters @- <<EOF
{
  "name": "github-env-$env",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:$GH_ORG/$GH_REPO:environment:$env",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF
done

echo "==> Federating with GitHub — pull_request (for validation workflow)"
az ad app federated-credential create --id "$APP_ID" --parameters @- <<EOF
{
  "name": "github-pull-request",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:$GH_ORG/$GH_REPO:pull_request",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF

echo "==> Granting Contributor on resource groups"
az role assignment create --role Contributor --assignee "$APP_ID" \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_HUB" --only-show-errors
az role assignment create --role Contributor --assignee "$APP_ID" \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_WORKLOAD" --only-show-errors

echo "==> Granting User Access Administrator on hub RG (for KV role assignment on the secret)"
az role assignment create --role "User Access Administrator" --assignee "$APP_ID" \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_HUB" --only-show-errors

echo "==> Granting Key Vault Secrets User on the entire KV"
KV_ID=$(az keyvault show -n "$KV_NAME" --query id -o tsv)
az role assignment create --role "Key Vault Secrets User" --assignee "$APP_ID" \
  --scope "$KV_ID" --only-show-errors

TENANT_ID=$(az account show --query tenantId -o tsv)

cat <<EOF

================================================================
Setup complete. Configure these in GitHub as REPOSITORY VARIABLES
(Settings -> Secrets and variables -> Actions -> Variables tab):

  AZURE_CLIENT_ID           = $APP_ID
  AZURE_TENANT_ID           = $TENANT_ID
  AZURE_SUBSCRIPTION_ID     = $SUBSCRIPTION_ID
  HUB_RESOURCE_GROUP        = $RG_HUB
  WORKLOAD_RESOURCE_GROUP   = $RG_WORKLOAD
  KEY_VAULT_NAME            = $KV_NAME

(These are identifiers, not secrets — variables, not secrets.)

For deploy-jumpbox.yml you also need a GitHub PAT with permission to mint
runner registration tokens. Create it at:
  https://github.com/settings/tokens?type=beta
Scopes: "Administration: Read and write" on the target repo.
Store as a GitHub REPOSITORY SECRET named GH_PAT_FOR_RUNNER_REG.
================================================================
EOF
