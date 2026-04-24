#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<EOF
Usage: $0 -s <subscription-id> -g <resource-group> -e <env> [-l <location>] [-t <template>] [-p <params>] [-y] [-c]

  -s  Azure subscription ID                 (required)
  -g  Target resource group name            (required)
  -e  Environment: dev|nonprod|prod         (required — selects parameters/<env>.bicepparam)
  -l  Region for RG if -c is set            (default: eastus)
  -t  Template file                         (default: ./main.bicep)
  -p  Parameter file override               (default: ./parameters/<env>.bicepparam)
  -y  Skip what-if confirmation prompt
  -c  Create resource group if missing
  -h  Show help

Before running: generate a fresh GitHub Actions runner registration token
(expires in 1 hour) and store it in Key Vault under
github-runner-registration-token:

  TOKEN=\$(gh api -X POST repos/<org>/<repo>/actions/runners/registration-token --jq .token)
  az keyvault secret set --vault-name <kv> --name github-runner-registration-token --value "\$TOKEN"
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBSCRIPTION_ID=""
RESOURCE_GROUP=""
ENVIRONMENT=""
LOCATION="eastus"
TEMPLATE_FILE="${SCRIPT_DIR}/main.bicep"
PARAMETER_FILE=""
SKIP_PROMPT=0
CREATE_RG=0

while getopts "s:g:e:l:t:p:ych" opt; do
  case "$opt" in
    s) SUBSCRIPTION_ID="$OPTARG" ;;
    g) RESOURCE_GROUP="$OPTARG" ;;
    e) ENVIRONMENT="$OPTARG" ;;
    l) LOCATION="$OPTARG" ;;
    t) TEMPLATE_FILE="$OPTARG" ;;
    p) PARAMETER_FILE="$OPTARG" ;;
    y) SKIP_PROMPT=1 ;;
    c) CREATE_RG=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

[[ -z "$SUBSCRIPTION_ID" || -z "$RESOURCE_GROUP" || -z "$ENVIRONMENT" ]] && { usage; exit 1; }

case "$ENVIRONMENT" in
  dev|nonprod|prod) ;;
  *) echo "Error: -e must be one of dev, nonprod, prod" >&2; exit 1 ;;
esac

[[ -z "$PARAMETER_FILE" ]] && PARAMETER_FILE="${SCRIPT_DIR}/parameters/${ENVIRONMENT}.bicepparam"
[[ ! -f "$PARAMETER_FILE" ]] && { echo "Parameter file not found: $PARAMETER_FILE" >&2; exit 1; }

command -v az >/dev/null || { echo "az CLI not found" >&2; exit 1; }

echo "==> Setting subscription: $SUBSCRIPTION_ID"
az account set --subscription "$SUBSCRIPTION_ID"

if [[ "$CREATE_RG" -eq 1 ]]; then
  echo "==> Ensuring resource group '$RESOURCE_GROUP' in '$LOCATION'"
  az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --output none
else
  az group show --name "$RESOURCE_GROUP" --output none 2>/dev/null \
    || { echo "Resource group '$RESOURCE_GROUP' not found. Re-run with -c to create." >&2; exit 1; }
fi

DEPLOYMENT_NAME="jumpbox-${ENVIRONMENT}-$(date +%Y%m%d%H%M%S)"

echo "==> Running what-if preview (env=$ENVIRONMENT)"
az deployment group what-if \
  --resource-group "$RESOURCE_GROUP" \
  --template-file "$TEMPLATE_FILE" \
  --parameters "$PARAMETER_FILE"

if [[ "$SKIP_PROMPT" -ne 1 ]]; then
  read -r -p "Proceed with deployment to '$ENVIRONMENT'? (y/N) " reply
  [[ "$reply" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi

echo "==> Deploying: $DEPLOYMENT_NAME"
az deployment group create \
  --name "$DEPLOYMENT_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --template-file "$TEMPLATE_FILE" \
  --parameters "$PARAMETER_FILE" \
  --output none

echo "==> Outputs"
az deployment group show \
  --name "$DEPLOYMENT_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --query properties.outputs \
  --output json

cat <<EOF

Jumpbox deployment complete.

Validate:
  ssh azureuser@<public-ip>                 # operator SSH
  systemctl status 'actions.runner.*'       # runner service
  sudo tail -n 50 /var/log/azure/custom-script/handler.log
In GitHub: Settings -> Actions -> Runners — confirm the runner shows as Idle.
EOF
