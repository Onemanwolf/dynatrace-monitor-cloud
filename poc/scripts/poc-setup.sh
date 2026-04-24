#!/usr/bin/env bash
# POC one-shot bootstrap — existing-RG aware.
# Creates: KV (with firewall + AzureServices bypass) + secrets + SSH keypair +
# UAMI with KV Secrets User on the PaaS token secret + Entra app registration
# + GitHub OIDC federated credential + role assignments.
# Does NOT create the resource group — assumes it exists.
set -euo pipefail

# ============================================================
# Configure these values for your environment
# ============================================================
SUBSCRIPTION_ID="${SUBSCRIPTION_ID:-<your-subscription-id>}"
RG_NAME="${RG_NAME:-<your-existing-rg>}"         # existing RG
LOCATION="${LOCATION:-}"                         # empty = derive from existing RG
GH_ORG="${GH_ORG:-<your-github-org>}"
GH_REPO="${GH_REPO:-<your-github-repo>}"
KV_NAME_PREFIX="${KV_NAME_PREFIX:-kv-dt-poc}"    # global unique suffix appended
DYNATRACE_PAAS_TOKEN="${DYNATRACE_PAAS_TOKEN:-<paste-your-paas-token-here>}"
SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/azure-dt-poc-key}"

for placeholder in SUBSCRIPTION_ID RG_NAME GH_ORG GH_REPO DYNATRACE_PAAS_TOKEN; do
  val="${!placeholder}"
  case "$val" in
    *"<"*">"*)
      echo "ERROR: $placeholder still has a <placeholder> value. Edit the top of this script or export it as an env var." >&2
      exit 1
      ;;
  esac
done

command -v az >/dev/null || { echo "az CLI not found" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl required for KV-name random suffix" >&2; exit 1; }

# ============================================================
# Step 1: Verify RG exists; skip az group create; derive LOCATION
# ============================================================
echo "==> Setting subscription: $SUBSCRIPTION_ID"
az account set --subscription "$SUBSCRIPTION_ID"

if az group show --name "$RG_NAME" --output none 2>/dev/null; then
  EXISTING_LOCATION=$(az group show -n "$RG_NAME" --query location -o tsv)
  if [[ -z "$LOCATION" ]]; then
    LOCATION="$EXISTING_LOCATION"
    echo "==> Using existing resource group $RG_NAME (derived LOCATION=$LOCATION)"
  elif [[ "$LOCATION" != "$EXISTING_LOCATION" ]]; then
    echo "WARN: RG '$RG_NAME' is in '$EXISTING_LOCATION' but LOCATION='$LOCATION'."
    echo "      Resources WILL be created in '$LOCATION' — this causes cross-region traffic."
    echo "      To abort, Ctrl-C now. Continuing in 5s..."
    sleep 5
  else
    echo "==> Using existing resource group $RG_NAME in $LOCATION"
  fi
else
  echo "ERROR: resource group '$RG_NAME' does not exist in subscription $SUBSCRIPTION_ID." >&2
  echo "       This POC uses an existing RG. Either create it first (az group create) or set RG_NAME to an existing RG." >&2
  exit 1
fi

# ============================================================
# Step 2: Collision checks — warn if POC resources already exist
# ============================================================
echo "==> Checking for name collisions in $RG_NAME"
for resource in vm-activegate-poc vm-workload-test-01 id-activegate-kv-reader vnet-dt-poc nsg-activegate nsg-workload; do
  if az resource list -g "$RG_NAME" --name "$resource" --query "[].id" -o tsv 2>/dev/null | grep -q .; then
    echo "WARN: '$resource' already exists in $RG_NAME — Bicep deploy will update it in place."
  fi
done

# ============================================================
# Step 3: Generate SSH keypair if absent
# ============================================================
if [[ ! -f "$SSH_KEY_PATH" ]]; then
  echo "==> Generating SSH keypair at $SSH_KEY_PATH"
  ssh-keygen -t ed25519 -C "azure-dt-poc" -f "$SSH_KEY_PATH" -N ""
else
  echo "==> Reusing existing SSH keypair at $SSH_KEY_PATH"
fi
SSH_PUBLIC_KEY=$(cat "${SSH_KEY_PATH}.pub")

# ============================================================
# Step 4: Create Key Vault (firewall + AzureServices bypass)
# ============================================================
KV_NAME="${KV_NAME_PREFIX}-$(openssl rand -hex 3)"
echo "==> Creating Key Vault $KV_NAME"
az keyvault create \
  --name "$KV_NAME" \
  --resource-group "$RG_NAME" \
  --location "$LOCATION" \
  --enabled-for-template-deployment true \
  --enable-rbac-authorization true \
  --default-action Deny \
  --bypass AzureServices \
  --output none

# Grant current user Key Vault Administrator so we can write secrets
CURRENT_USER_OID=$(az ad signed-in-user show --query id -o tsv)
az role assignment create \
  --role "Key Vault Administrator" \
  --assignee-object-id "$CURRENT_USER_OID" \
  --assignee-principal-type User \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_NAME/providers/Microsoft.KeyVault/vaults/$KV_NAME" \
  --output none

echo "==> Waiting 30s for RBAC propagation..."
sleep 30

# ============================================================
# Step 5: Store secrets
# ============================================================
echo "==> Storing PaaS token and SSH public key in Key Vault"
az keyvault secret set \
  --vault-name "$KV_NAME" \
  --name "dynatrace-paas-token" \
  --value "$DYNATRACE_PAAS_TOKEN" \
  --output none

az keyvault secret set \
  --vault-name "$KV_NAME" \
  --name "admin-ssh-public-key" \
  --value "$SSH_PUBLIC_KEY" \
  --output none

# ============================================================
# Step 6: Create UAMI + grant KV Secrets User on the PaaS token secret only
# ============================================================
echo "==> Creating User-Assigned Managed Identity"
az identity create \
  --resource-group "$RG_NAME" \
  --name "id-activegate-kv-reader" \
  --output none

UAMI_ID=$(az identity show -g "$RG_NAME" -n "id-activegate-kv-reader" --query id -o tsv)
UAMI_CLIENT_ID=$(az identity show -g "$RG_NAME" -n "id-activegate-kv-reader" --query clientId -o tsv)
UAMI_PRINCIPAL_ID=$(az identity show -g "$RG_NAME" -n "id-activegate-kv-reader" --query principalId -o tsv)

SECRET_ID=$(az keyvault secret show \
  --vault-name "$KV_NAME" \
  --name "dynatrace-paas-token" \
  --query id -o tsv)

az role assignment create \
  --role "Key Vault Secrets User" \
  --assignee-object-id "$UAMI_PRINCIPAL_ID" \
  --assignee-principal-type ServicePrincipal \
  --scope "$SECRET_ID" \
  --output none

# ============================================================
# Step 7: Entra app registration + GitHub OIDC federated credential
# ============================================================
echo "==> Creating Entra app registration for GitHub OIDC"
APP_ID=$(az ad app create --display-name "github-dt-poc-deploy" --query appId -o tsv)
az ad sp create --id "$APP_ID" --query id -o tsv >/dev/null

az ad app federated-credential create --id "$APP_ID" --parameters "{
  \"name\": \"github-poc-main\",
  \"issuer\": \"https://token.actions.githubusercontent.com\",
  \"subject\": \"repo:$GH_ORG/$GH_REPO:ref:refs/heads/main\",
  \"audiences\": [\"api://AzureADTokenExchange\"]
}" --output none

# Federate for the poc environment (for workflow_dispatch with environment: poc)
az ad app federated-credential create --id "$APP_ID" --parameters "{
  \"name\": \"github-poc-env\",
  \"issuer\": \"https://token.actions.githubusercontent.com\",
  \"subject\": \"repo:$GH_ORG/$GH_REPO:environment:poc\",
  \"audiences\": [\"api://AzureADTokenExchange\"]
}" --output none

# Contributor on the RG — includes Microsoft.KeyVault/vaults/deploy/action for az.getSecret()
az role assignment create \
  --role "Contributor" \
  --assignee "$APP_ID" \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_NAME" \
  --output none

# Key Vault Secrets User on the vault for data-plane access during deployment
az role assignment create \
  --role "Key Vault Secrets User" \
  --assignee "$APP_ID" \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RG_NAME/providers/Microsoft.KeyVault/vaults/$KV_NAME" \
  --output none

# ============================================================
# Step 8: Print the values to set in GitHub + bicepparam
# ============================================================
TENANT_ID=$(az account show --query tenantId -o tsv)

cat <<EOF

========================================================================
SETUP COMPLETE. Next steps:
========================================================================

1. In GitHub: Settings -> Secrets and variables -> Actions -> Variables tab.
   Create these REPOSITORY VARIABLES (not secrets — these are identifiers):

   AZURE_TENANT_ID         = $TENANT_ID
   AZURE_SUBSCRIPTION_ID   = $SUBSCRIPTION_ID
   AZURE_CLIENT_ID         = $APP_ID
   RG_POC                  = $RG_NAME

2. In GitHub: Settings -> Environments -> New environment -> name it 'poc'.
   No required reviewers. No branch rule.

3. Edit poc/main.bicepparam with these values (replace placeholders):

   keyVaultName            = '$KV_NAME'
   managedIdentityResourceId = '$UAMI_ID'
   managedIdentityClientId = '$UAMI_CLIENT_ID'

   In the two az.getSecret() calls replace:
     '<sub-id>'     -> '$SUBSCRIPTION_ID'
     '<existing-rg>' -> '$RG_NAME'
     'kv-dt-poc-<random>' -> '$KV_NAME'

4. Commit and push to main, or run the workflow manually at:
   https://github.com/$GH_ORG/$GH_REPO/actions/workflows/deploy-poc.yml

SSH key written to: $SSH_KEY_PATH
SSH public key also stored in KV secret 'admin-ssh-public-key'.
========================================================================

EOF
