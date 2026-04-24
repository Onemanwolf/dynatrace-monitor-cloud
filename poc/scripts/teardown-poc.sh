#!/usr/bin/env bash
# Surgical POC teardown — deletes only the resources created by poc-setup.sh
# and poc/main.bicep. Does NOT delete the resource group (shared/existing).
set -euo pipefail

usage() {
  cat <<EOF
Usage: $0 -g <resource-group> [-s <subscription-id>] [-y] [-a] [-h]

  -g  Resource group name (required)
  -s  Subscription ID (optional; uses current az context if omitted)
  -y  Skip all confirmation prompts (non-interactive)
  -a  Also delete the Entra app registration (github-dt-poc-deploy)
  -h  Show help
EOF
}

RG_NAME=""
SUBSCRIPTION_ID=""
SKIP_PROMPT=0
DELETE_APP=0

while getopts "g:s:yah" opt; do
  case "$opt" in
    g) RG_NAME="$OPTARG" ;;
    s) SUBSCRIPTION_ID="$OPTARG" ;;
    y) SKIP_PROMPT=1 ;;
    a) DELETE_APP=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

[[ -z "$RG_NAME" ]] && { usage; exit 1; }

command -v az >/dev/null || { echo "az CLI not found" >&2; exit 1; }

if [[ -n "$SUBSCRIPTION_ID" ]]; then
  az account set --subscription "$SUBSCRIPTION_ID"
fi

az group show --name "$RG_NAME" --output none 2>/dev/null \
  || { echo "Resource group '$RG_NAME' not found." >&2; exit 1; }

confirm() {
  local prompt="$1"
  if [[ "$SKIP_PROMPT" -eq 1 ]]; then return 0; fi
  read -r -p "$prompt (y/N) " reply
  [[ "$reply" =~ ^[Yy]$ ]]
}

echo "==> POC teardown in $RG_NAME — will delete POC resources only, RG is preserved."
confirm "Proceed?" || { echo "Aborted."; exit 0; }

safe_delete() {
  local type="$1"; shift
  for name in "$@"; do
    if az resource show --resource-group "$RG_NAME" --name "$name" --resource-type "$type" --output none 2>/dev/null; then
      echo "==> deleting $type/$name"
      az resource delete --resource-group "$RG_NAME" --name "$name" --resource-type "$type" --output none || echo "WARN: failed to delete $type/$name"
    fi
  done
}

# --- 1. Workload VM + OneAgent extension (child resource removed with parent) ---
safe_delete "Microsoft.Compute/virtualMachines" vm-workload-test-01 vm-activegate-poc

# --- 2. NICs ---
safe_delete "Microsoft.Network/networkInterfaces" nic-vm-workload-test-01 nic-activegate-poc

# --- 3. Managed disks attached to the deleted VMs (disk names are auto-generated, grep by VM prefix) ---
DISK_NAMES=$(az disk list -g "$RG_NAME" --query "[?contains(name,'vm-activegate-poc') || contains(name,'vm-workload-test-01')].name" -o tsv)
for disk in $DISK_NAMES; do
  echo "==> deleting disk $disk"
  az disk delete -g "$RG_NAME" -n "$disk" --yes --output none || echo "WARN: failed to delete disk $disk"
done

# --- 4. VNet (includes subnets) + NSGs ---
safe_delete "Microsoft.Network/virtualNetworks" vnet-dt-poc
safe_delete "Microsoft.Network/networkSecurityGroups" nsg-activegate nsg-workload

# --- 5. UAMI ---
safe_delete "Microsoft.ManagedIdentity/userAssignedIdentities" id-activegate-kv-reader

# --- 6. Key Vault (soft-delete + purge) ---
KV_NAMES=$(az keyvault list -g "$RG_NAME" --query "[?starts_with(name,'kv-dt-poc-')].name" -o tsv)
for kv in $KV_NAMES; do
  if confirm "Delete Key Vault '$kv' (soft-delete + purge)?"; then
    echo "==> deleting KV $kv"
    az keyvault delete --name "$kv" --resource-group "$RG_NAME" --output none || true
    echo "==> purging KV $kv"
    az keyvault purge --name "$kv" --output none || echo "WARN: purge failed (check your purge-protection policy)"
  fi
done

# --- 7. Optional: Entra app registration ---
if [[ "$DELETE_APP" -eq 1 ]]; then
  APP_ID=$(az ad app list --display-name "github-dt-poc-deploy" --query "[0].appId" -o tsv)
  if [[ -n "$APP_ID" ]]; then
    if confirm "Delete Entra app 'github-dt-poc-deploy' ($APP_ID)? This removes the OIDC federation."; then
      az ad app delete --id "$APP_ID" --output none
      echo "==> deleted Entra app $APP_ID"
    fi
  fi
fi

cat <<EOF

Teardown complete. Resource group '$RG_NAME' is preserved.

Also revoke the Dynatrace PaaS token from the Dynatrace UI:
  Access tokens -> find your token -> Delete.

OneAgent and ActiveGate entries in Dynatrace Deployment Status will time
out automatically or can be removed manually.
EOF
