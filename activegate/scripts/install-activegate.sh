#!/usr/bin/env bash
# Dynatrace ActiveGate installer, invoked by Azure Custom Script Extension.
# PaaS token is fetched from Key Vault at boot via direct IMDS + UAMI — no
# Azure CLI dependency, no token in Bicep template or ARM properties.
set -euo pipefail

# Placeholders replaced by Bicep replace() before base64 encoding:
API_BASE_URL="__API_BASE_URL__"
KEY_VAULT_NAME="__KEY_VAULT_NAME__"
PAAS_TOKEN_SECRET_NAME="__PAAS_TOKEN_SECRET_NAME__"
UAMI_CLIENT_ID="__UAMI_CLIENT_ID__"
NETWORK_ZONE="__NETWORK_ZONE__"
GROUP="__GROUP__"
ARCH="__ARCH__"

LOG="[activegate-install]"
INSTALLER="/tmp/Dynatrace-ActiveGate-Linux.sh"
DT_ROOT_CERT="/tmp/dt-root.cert.pem"

echo "$LOG starting on $(hostname)"

# --- Wait for cloud-init / dpkg lock on fresh Ubuntu VMs ---
if command -v apt-get >/dev/null 2>&1; then
  for i in $(seq 1 30); do
    if ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && ! fuser /var/lib/apt/lists/lock >/dev/null 2>&1; then
      break
    fi
    echo "$LOG waiting for dpkg/apt lock ($i/30)"
    sleep 10
  done
  DEBIAN_FRONTEND=noninteractive apt-get update -y || true
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends curl wget ca-certificates openssl
fi

# --- Step 1: Fetch Entra access token from IMDS using the attached UAMI ---
IMDS_ENDPOINT="http://169.254.169.254/metadata/identity/oauth2/token"
VAULT_RESOURCE="https://vault.azure.net"

echo "$LOG requesting access token from IMDS for UAMI $UAMI_CLIENT_ID"
IMDS_RESPONSE=$(curl -sS --fail \
  --max-time 10 \
  "$IMDS_ENDPOINT?api-version=2018-02-01&resource=$VAULT_RESOURCE&client_id=$UAMI_CLIENT_ID" \
  -H "Metadata: true")

ACCESS_TOKEN=$(echo "$IMDS_RESPONSE" | grep -o '"access_token":"[^"]*"' | sed 's/"access_token":"\(.*\)"/\1/')

if [ -z "$ACCESS_TOKEN" ]; then
  echo "$LOG FATAL: failed to obtain Entra access token from IMDS" >&2
  echo "$LOG Check UAMI attachment (az vm identity show -g <rg> -n <vm>), client ID, and IMDS reachability." >&2
  exit 1
fi
unset IMDS_RESPONSE

# --- Step 2: Fetch PaaS token from Key Vault, retry for up to 5 min for RBAC propagation ---
echo "$LOG fetching PaaS token from $KEY_VAULT_NAME/$PAAS_TOKEN_SECRET_NAME"
PAAS_TOKEN=""
for attempt in $(seq 1 20); do
  KV_RESPONSE=$(curl -sS --fail \
    --max-time 15 \
    "https://$KEY_VAULT_NAME.vault.azure.net/secrets/$PAAS_TOKEN_SECRET_NAME?api-version=7.4" \
    -H "Authorization: Bearer $ACCESS_TOKEN" 2>/dev/null) || KV_RESPONSE=""
  PAAS_TOKEN=$(echo "$KV_RESPONSE" | grep -o '"value":"[^"]*"' | sed 's/"value":"\(.*\)"/\1/')
  if [ -n "$PAAS_TOKEN" ]; then
    break
  fi
  echo "$LOG KV fetch attempt $attempt/20 failed (RBAC propagation can take up to 5 min); retry in 15s"
  sleep 15
done

unset ACCESS_TOKEN
unset KV_RESPONSE

if [ -z "$PAAS_TOKEN" ]; then
  echo "$LOG FATAL: unable to retrieve PaaS token from Key Vault after 5 min" >&2
  echo "$LOG Check UAMI role assignment on the secret, Key Vault firewall (Private Endpoint / selected networks), and secret name." >&2
  exit 1
fi

# --- Step 3: Download installer ---
echo "$LOG downloading installer (arch=$ARCH)"
HTTP_CODE=$(wget -q -S -O "$INSTALLER" \
  --header="Authorization: Api-Token $PAAS_TOKEN" \
  "$API_BASE_URL/api/v1/deployment/installer/gateway/unix/latest?arch=$ARCH" 2>&1 \
  | awk '/HTTP\// {code=$2} END {print code}')

unset PAAS_TOKEN

if [ ! -s "$INSTALLER" ] || [ "${HTTP_CODE:-0}" != "200" ]; then
  echo "$LOG installer download failed (http=$HTTP_CODE)" >&2
  exit 1
fi

if ! head -c 4 "$INSTALLER" | grep -q '^#!/'; then
  echo "$LOG downloaded payload is not a shell script" >&2
  exit 1
fi

# --- Step 4: Verify installer signature against Dynatrace root CA ---
echo "$LOG verifying installer signature"
if wget -q -O "$DT_ROOT_CERT" "https://ca.dynatrace.com/dt-root.cert.pem"; then
  if ( echo 'Content-Type: multipart/signed; protocol="application/x-pkcs7-signature"; micalg="sha-256"; boundary="--SIGNED-INSTALLER"'; echo; echo; echo '----SIGNED-INSTALLER'; cat "$INSTALLER" ) \
      | openssl cms -verify -CAfile "$DT_ROOT_CERT" > /dev/null 2>&1; then
    echo "$LOG installer signature OK"
  else
    echo "$LOG FATAL: installer signature verification failed" >&2
    rm -f "$INSTALLER" "$DT_ROOT_CERT"
    exit 1
  fi
else
  echo "$LOG WARN: could not download Dynatrace root CA; skipping signature verification"
fi
rm -f "$DT_ROOT_CERT"

chmod +x "$INSTALLER"

# --- Step 5: Install ---
ARGS=()
[ -n "$NETWORK_ZONE" ] && ARGS+=("--set-network-zone=$NETWORK_ZONE")
[ -n "$GROUP" ]        && ARGS+=("--set-group=$GROUP")

echo "$LOG installing ActiveGate (${ARGS[*]:-<no flags>})"
/bin/bash "$INSTALLER" "${ARGS[@]}"

systemctl enable --now dynatracegateway || true

for i in $(seq 1 30); do
  if systemctl is-active --quiet dynatracegateway; then break; fi
  echo "$LOG waiting for dynatracegateway ($i/30)"
  sleep 5
done

if ! systemctl is-active --quiet dynatracegateway; then
  echo "$LOG dynatracegateway failed to become active" >&2
  journalctl -u dynatracegateway --no-pager -n 200 >&2 || true
  exit 1
fi

rm -f "$INSTALLER"
echo "$LOG complete — dynatracegateway running"
