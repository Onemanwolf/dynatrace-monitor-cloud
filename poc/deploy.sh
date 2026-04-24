#!/usr/bin/env bash
# POC local deploy wrapper — works from laptop or jumpbox.
# Single .bicepparam (no env flag). Requires an EXISTING resource group.
set -euo pipefail

usage() {
  cat <<EOF
Usage: $0 -s <subscription-id> -g <existing-rg> [-t <template>] [-p <params>] [-y]

  -s  Azure subscription ID                 (required)
  -g  Existing target resource group name   (required)
  -t  Template file                         (default: ./main.bicep)
  -p  Parameter file                        (default: ./main.bicepparam)
  -y  Skip what-if confirmation prompt
  -h  Show help
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBSCRIPTION_ID=""
RESOURCE_GROUP=""
TEMPLATE_FILE="${SCRIPT_DIR}/main.bicep"
PARAMETER_FILE="${SCRIPT_DIR}/main.bicepparam"
SKIP_PROMPT=0

while getopts "s:g:t:p:yh" opt; do
  case "$opt" in
    s) SUBSCRIPTION_ID="$OPTARG" ;;
    g) RESOURCE_GROUP="$OPTARG" ;;
    t) TEMPLATE_FILE="$OPTARG" ;;
    p) PARAMETER_FILE="$OPTARG" ;;
    y) SKIP_PROMPT=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

[[ -z "$SUBSCRIPTION_ID" || -z "$RESOURCE_GROUP" ]] && { usage; exit 1; }

command -v az >/dev/null || { echo "az CLI not found" >&2; exit 1; }

echo "==> Setting subscription: $SUBSCRIPTION_ID"
az account set --subscription "$SUBSCRIPTION_ID"

# POC requires an existing RG — do NOT create one here.
az group show --name "$RESOURCE_GROUP" --output none 2>/dev/null \
  || { echo "Resource group '$RESOURCE_GROUP' does not exist. POC uses an existing RG — create it with 'az group create' first, or run poc-setup.sh." >&2; exit 1; }

DEPLOYMENT_NAME="dt-poc-$(date +%Y%m%d%H%M%S)"

echo "==> Running what-if preview"
az deployment group what-if \
  --resource-group "$RESOURCE_GROUP" \
  --template-file "$TEMPLATE_FILE" \
  --parameters "$PARAMETER_FILE"

if [[ "$SKIP_PROMPT" -ne 1 ]]; then
  read -r -p "Proceed with deployment? (y/N) " reply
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

POC deployment complete.

Verify in Dynatrace UI:
  1. Deployment Status -> ActiveGates : 'vm-activegate-poc' should appear with its private IP.
  2. Hosts                            : 'vm-workload-test-01' with host group 'poc-workloads'.
  3. Settings -> Network zones         : your configured network zone should be listed.

Confirm OneAgent routes through the AG (via jumpbox SSH):
  sudo /opt/dynatrace/oneagent/agent/tools/oneagentctl --get-server
  -> should return https://10.10.10.X:9999/e/<env-id>/api
EOF
