#!/usr/bin/env bash
# Jumpbox bootstrap: installs Azure CLI + Bicep + common tools and registers
# a GitHub Actions self-hosted runner as a systemd service under an
# unprivileged user.
set -euo pipefail

GITHUB_URL="__GITHUB_URL__"
RUNNER_REG_TOKEN="__RUNNER_REG_TOKEN__"
RUNNER_NAME="__RUNNER_NAME__"
RUNNER_LABELS="__RUNNER_LABELS__"
RUNNER_VERSION="__RUNNER_VERSION__"
RUNNER_USER="ghrunner"

LOG="[jumpbox-runner-install]"
echo "$LOG starting on $(hostname)"

if command -v apt-get >/dev/null 2>&1; then
  for i in $(seq 1 30); do
    if ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && ! fuser /var/lib/apt/lists/lock >/dev/null 2>&1; then
      break
    fi
    echo "$LOG waiting for dpkg/apt lock ($i/30)"
    sleep 10
  done
  DEBIAN_FRONTEND=noninteractive apt-get update -y || true
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    curl wget ca-certificates gnupg lsb-release apt-transport-https jq git openssh-client unzip
fi

if ! command -v az >/dev/null 2>&1; then
  echo "$LOG installing Azure CLI"
  curl -sL https://aka.ms/InstallAzureCLIDeb | bash
fi

az bicep install --only-show-errors || true
az bicep upgrade --only-show-errors || true

if ! id "$RUNNER_USER" >/dev/null 2>&1; then
  echo "$LOG creating runner user $RUNNER_USER"
  useradd -m -s /bin/bash "$RUNNER_USER"
fi

RUNNER_HOME="/home/$RUNNER_USER/actions-runner"
mkdir -p "$RUNNER_HOME"
chown -R "$RUNNER_USER:$RUNNER_USER" "$RUNNER_HOME"

ARCHIVE="actions-runner-linux-x64-$RUNNER_VERSION.tar.gz"
echo "$LOG downloading runner v$RUNNER_VERSION"
cd "$RUNNER_HOME"
if [ ! -f "$ARCHIVE" ]; then
  sudo -u "$RUNNER_USER" curl -sSL -o "$ARCHIVE" \
    "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/$ARCHIVE"
fi
sudo -u "$RUNNER_USER" tar xzf "$ARCHIVE" -C "$RUNNER_HOME"

echo "$LOG registering runner '$RUNNER_NAME' at $GITHUB_URL"
sudo -u "$RUNNER_USER" "$RUNNER_HOME/config.sh" \
  --url "$GITHUB_URL" \
  --token "$RUNNER_REG_TOKEN" \
  --name "$RUNNER_NAME" \
  --labels "$RUNNER_LABELS" \
  --unattended \
  --replace

unset RUNNER_REG_TOKEN

"$RUNNER_HOME/svc.sh" install "$RUNNER_USER"
"$RUNNER_HOME/svc.sh" start

echo "$LOG runner installed and started"
systemctl status 'actions.runner.*' --no-pager | head -40 || true
