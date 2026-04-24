# DynatraceOneAgentBicep

Bicep IaC for deploying an Azure VM and installing the Dynatrace OneAgent on it. Designed to monitor a Dockerized application running on the VM with full-stack (code-level) visibility.

## Validation status

Validated **2026-04-22** against Microsoft Learn, Dynatrace docs, and v1.2/v1.3 peer-review reference architecture. Structurally refactored same day against best practices from Azure Landing Zones (ALZ), Azure Verified Modules (AVM), and the Bicep CI/CD Handbook.

**Fixes and alignments across validation cycles:**

| # | Scope | Issue found | Fix |
|---|---|---|---|
| 1 | OneAgent module | `--set-infra-only=0\|1` — not a documented OneAgent flag | Replaced with `--set-monitoring-mode=fullstack\|infra-only` |
| 2 | OneAgent module | `hostGroup` was concatenated into `installerArguments` | Moved to native top-level `settings.hostGroup` |
| 3 | OneAgent module | `typeHandlerVersion: '1.0'` — legacy handler; `protectedSettings.token` encryption depends on handler ≥ v2.200 | Bumped to `'2.0'` with `autoUpgradeMinorVersion: true` |
| 4 | VM module | `diskSizeGB: … ? null` tripped the `simplify-json-null` linter rule | Rewrote with `union(..., osDiskSizeGB == 0 ? {} : { diskSizeGB: osDiskSizeGB })` |
| 5 | VM module | Same null-property anti-pattern on NIC `publicIPAddress` | Same `union()` pattern |
| 6 | ActiveGate install | Token was embedded in `protectedSettings.script` (encrypted, but present in the CSE payload) | Refactored to User-Assigned Managed Identity: install script fetches the token from Key Vault at first boot via **direct IMDS + REST** (no Azure CLI install). Token never enters the Bicep template, ARM properties, or deployment history |
| 7 | ActiveGate install | RBAC propagation can take up to 5 min after the role assignment; first boot would hit `Forbidden` | Install script retries Key Vault fetch 20× at 15s intervals (5 min window) |
| 8 | ActiveGate install | Installer binary was only checked for shebang | Added `openssl cms` signature verification against `ca.dynatrace.com/dt-root.cert.pem` |
| 9 | Network module | Could not add a new subnet to an existing VNet — blocked phased model | Added `createSubnet` param so each phase can add its own subnet to a shared VNet |
| 10 | OneAgent module (v1.3) | `server` URL used deprecated `/communication` endpoint | Updated `@description` and all env parameter files to the AG-routed form `https://<ag-fqdn>:9999/e/<env-id>/api`; blank default means direct-to-SaaS |
| 11 | Repo structure | OneAgent at repo root (`./main.bicep`) broke parallel structure with the three phase folders; build artifact `modules/dynatraceOneAgent.json` committed | Moved into `oneagent/` folder; `.gitignore` added to exclude compiled Bicep output |
| 12 | Parameter files | Single `main.bicepparam` per phase with env values hardcoded (e.g. `environment: 'prod'`) | Split every phase into `parameters/{dev,nonprod,prod}.bicepparam`; workflow + `deploy.sh -e <env>` select by env |
| 13 | Workflows | Deploy logic duplicated across four YAMLs | Extracted `reusable-deploy.yml` (`workflow_call`); `deploy-vm.yml` and `deploy-oneagent.yml` call it. ActiveGate keeps self-hosted validate job; jumpbox keeps pre-deploy token mint |
| 14 | Repo hygiene | Missing `.gitignore`, `bicepconfig.json`, `CODEOWNERS`, `SECURITY.md`, `PULL_REQUEST_TEMPLATE.md`, `.editorconfig` | All added at repo root / `.github/` |

**v1.2 reference-arch alignments (already correct in our implementation):**

- `replace()` chain with sentinel tokens (`__FOO__`) — not `format()`, which misparses bash `${VAR}`
- Sizing: D2s_v5 (~800 hosts), D4s_v5 (~1800), D8s_v5 (~2500) — matches Dynatrace AWS c6i reference
- Direct IMDS + REST pattern over `az login --identity` — smaller surface, faster boot

**v1.2 items deliberately NOT adopted:**

- *Cloud-init (`customData`) for AG install* — we use Custom Script Extension instead. CSE reports `provisioningState` back to ARM, is re-runnable via `forceUpdateTag`, and maps onto the `az deployment group create` pass/fail contract. cloud-init is fire-and-forget.
- *Internal Load Balancer in front of AGs* — Dynatrace docs explicitly warn this "can disrupt memory dump transmission." OneAgents discover and fail over across AGs via network zones without an LB.

## Repository layout

```
DynatraceOneAgentBicep/
├── bicepconfig.json                    # Bicep linter rules (root-level)
├── .gitignore                          # Excludes compiled Bicep output, secrets, caches
├── .editorconfig                       # Line endings, encoding, indent rules
├── README.md
│
├── jumpbox/                            # Phase 0 (optional): jump box + self-hosted GH Actions runner
│   ├── main.bicep                      # VM + runner install (creates hub VNet by default)
│   ├── parameters/
│   │   ├── dev.bicepparam
│   │   ├── nonprod.bicepparam
│   │   └── prod.bicepparam
│   ├── modules/
│   │   └── runnerInstall.bicep         # CSE that installs Azure CLI + Bicep + registers runner
│   ├── scripts/
│   │   └── install-runner.sh           # GitHub Actions runner bootstrap as systemd service
│   └── deploy.sh                       # ./deploy.sh -e <env> -s <sub> -g <rg>
│
├── vm/                                 # Phase 1: application VM
│   ├── main.bicep
│   ├── parameters/
│   │   ├── dev.bicepparam
│   │   ├── nonprod.bicepparam
│   │   └── prod.bicepparam
│   ├── modules/
│   │   ├── network.bicep               # VNet / subnet / NSG / public IP — supports create-subnet-in-existing-VNet
│   │   └── virtualMachine.bicep        # NIC + VM + data disks
│   └── deploy.sh
│
├── activegate/                         # Phase 2 (optional): Dynatrace ActiveGate(s)
│   ├── main.bicep                      # N AGs + UAMI + KV role assignment + CSE install
│   ├── parameters/
│   │   ├── dev.bicepparam               # 1 AG, B2ms
│   │   ├── nonprod.bicepparam           # 1 AG in zone 1
│   │   └── prod.bicepparam              # 2 AGs across zones 1/2
│   ├── modules/
│   │   ├── activeGateInstall.bicep     # CSE that runs the install script on each AG VM
│   │   └── kvSecretRoleAssignment.bicep  # cross-RG role assignment (KV Secrets User, secret-scoped)
│   ├── scripts/
│   │   └── install-activegate.sh       # IMDS → KV → installer, base64 into protectedSettings.script
│   └── deploy.sh
│
├── oneagent/                           # Phase 3: Dynatrace OneAgent VM extension
│   ├── main.bicep                      # attaches the extension to an existing VM
│   ├── parameters/
│   │   ├── dev.bicepparam
│   │   ├── nonprod.bicepparam
│   │   └── prod.bicepparam              # AG-routed server URL: /e/<env-id>/api
│   ├── modules/
│   │   └── dynatraceOneAgent.bicep     # dynatrace.ruxit extension
│   ├── deploy.sh                       # bash wrapper (-e <env>)
│   └── deploy.ps1                      # PowerShell wrapper
│
├── poc/                                # Alternative: single-RG POC / learning variant (not a production phase)
│   ├── main.bicep                      # self-contained: VNet + 2 NSGs + 3 subnets + AG VM + workload VM + OneAgent extension
│   ├── main.bicepparam                 # single param file (no dev/nonprod/prod split)
│   ├── scripts/
│   │   ├── poc-setup.sh                # one-shot bootstrap — existing-RG aware; creates KV + UAMI + OIDC app
│   │   └── teardown-poc.sh             # surgical teardown — preserves the existing RG
│   └── deploy.sh                       # bash wrapper for laptop/jumpbox runs
│
└── .github/
    ├── CODEOWNERS                      # per-folder ownership (placeholders — fill in team handles)
    ├── SECURITY.md                     # vulnerability disclosure policy
    ├── PULL_REQUEST_TEMPLATE.md        # validation checklist
    ├── dependabot.yml                  # weekly action-version PRs
    ├── workflows/
    │   ├── validate-bicep.yml          # PR: build + lint all 5 templates + 13 param files
    │   ├── reusable-deploy.yml         # shared workflow_call: login → what-if → deploy → summary → artifact
    │   ├── deploy-jumpbox.yml          # Phase 0 — mint runner token → call reusable-deploy
    │   ├── deploy-vm.yml               # Phase 1 — call reusable-deploy
    │   ├── deploy-activegate.yml       # Phase 2 — call reusable-deploy + self-hosted validate
    │   ├── deploy-oneagent.yml         # Phase 3 — call reusable-deploy (push→dev, dispatch→any env)
    │   └── deploy-poc.yml               # POC — standalone (light hardening, env: poc, existing-RG)
    └── scripts/
        └── setup-oidc.sh               # one-time: Entra app + federated creds + RBAC + KV role
```

## Deployment order

| Phase | What | Folder | Produces |
|-------|------|--------|----------|
| 0 *(opt)* | Jump box + self-hosted runner | `jumpbox/` | Hub VNet, jumpbox VM, GitHub Actions runner registered as systemd service |
| 1 | Application VM (+ network) | `vm/` | VM, NIC, VNet/subnet, NSG, optional public IP |
| 2 *(opt)* | Dynatrace ActiveGate(s) | `activegate/` | N AGs with `dynatracegateway` service, UAMI for KV access, tagged with a network zone |
| 3 | Dynatrace OneAgent | `./` (root) | `DynatraceOneAgent` extension on the app VM; routes through AGs via matching `networkZone` |
| 4 | Docker application | *(future)* | Containers instrumented automatically by OneAgent |

Each phase is independently re-deployable. Deploy Phase 0 first if you want a self-hosted runner to execute post-deploy checks into private subnets. Deploy Phase 2 before Phase 3 if you want OneAgents to route through ActiveGate from first check-in.

**When to skip Phase 0:** If GitHub-hosted runners can reach Azure ARM (they always can) *and* you don't need any workflow step to SSH/run-command into a private VM, you don't need a self-hosted runner. ARM deployments succeed from the GH-hosted runner.

**When to skip Phase 2:** If OneAgents on the application VM(s) have unrestricted outbound TCP 443 to `*.live.dynatrace.com`, ActiveGate is optional. Deploy it when you need restricted egress through a gateway, centralized cloud-monitoring extensions, local buffering during cluster outages, or to reduce cross-region egress cost.

### Alternative: single-RG POC variant (`poc/`)

For validation, learning, or a first end-to-end demo, `poc/` is a **parallel track** to the 4-phase production flow. Everything goes into **one existing resource group** with one VNet, one AG (no HA), and one workload VM. Self-contained `main.bicep`, single `.bicepparam`, standalone workflow, surgical teardown.

| | Production (`jumpbox` → `vm` → `activegate` → `oneagent`) | POC (`poc/`) |
|---|---|---|
| Resource groups | 2+ (hub + workload) | 1 (existing) |
| VNets | Multiple with peering | Single, 3 subnets |
| ActiveGates | ≥2 per network zone | 1 |
| Env separation | `dev` / `nonprod` / `prod` bicepparam files | 1 `main.bicepparam` |
| Workflow | 4 deploys + reusable + validate | 1 standalone (`deploy-poc.yml`) |
| GitHub Environment | `dev` / `nonprod` / `prod` with reviewers | `poc` (0 reviewers by default) |
| Reuses | N/A (source of truth) | `activegate/scripts/install-activegate.sh` via `loadTextContent()` |

**Deploy the POC:**
```bash
./poc/scripts/poc-setup.sh                         # one-shot Azure bootstrap (idempotent on existing RG)
# Edit poc/main.bicepparam with the values poc-setup.sh printed
./poc/deploy.sh -s <sub-id> -g <existing-rg>      # or push to main to trigger the workflow
```

**Tear down the POC (preserves the RG):**
```bash
./poc/scripts/teardown-poc.sh -g <existing-rg>
```

**Graduating from POC to production:** see Section 8.10 of the v1.4 reference doc — splits the RG, adds VNet peering, a second AG, custom RBAC, and GitHub Environments.

---

## Prerequisites

1. **Tooling**
   - Azure CLI 2.60+ (`az --version`)
   - Bicep CLI (`az bicep install && az bicep upgrade`)
   - Authenticated to Azure (`az login` or `az login --identity` on a managed-identity jumpbox)

2. **Azure resources in place**
   - Target resource group (the deploy scripts can create one with `-c`)
   - A Key Vault holding:
     - `dynatrace-paas-token` — the OneAgent install token (scope: `InstallerDownload`)
     - `vm-admin-ssh-pubkey` — the SSH public key (or a password) for the VM admin user
   - Key Vault must have `enabledForTemplateDeployment = true` **or** use RBAC with `Key Vault Secrets User` granted to the deploying principal
   - The deploying principal needs `Contributor` (or `Virtual Machine Contributor` + `Network Contributor`) on the target RG

3. **Dynatrace side**
   - A Dynatrace environment (SaaS or Managed)
   - Know your **environment ID** (e.g., `abc12345`) and, for Managed, your cluster URL
   - Token minted with scope `InstallerDownload` and stored in Key Vault

4. **For Phase 0 (jump box) and GitHub Actions**
   - GitHub repository with branch protection on `main`
   - Entra ID app registration with OIDC federated credentials (use `.github/scripts/setup-oidc.sh`)
   - GitHub PAT with *Administration: Read and write* on the target repo, stored as repo secret `GH_PAT_FOR_RUNNER_REG` — used only by the jumpbox workflow to mint short-lived runner registration tokens
   - For the ActiveGate UAMI pattern: the deploying principal needs `User Access Administrator` on the Key Vault's RG to grant the UAMI `Key Vault Secrets User` on the secret

5. **Parameter files per environment**
   - Every phase ships three parameter files: `<phase>/parameters/dev.bicepparam`, `nonprod.bicepparam`, `prod.bicepparam`
   - The `deploy.sh` wrapper takes `-e <env>` and selects the matching file; GitHub Actions workflows select via the `environment` input
   - Before first use: edit the three files with your actual values (KV coordinates, tenant ID, VNet CIDRs, hostnames). Search every `'00000000-0000-0000-0000-000000000000'`, `'abc12345'`, and `'your-org'` placeholder

---

## Phase 0 — Deploy the jump box + self-hosted runner *(optional)*

The jump box plays two roles:
1. **Admin bastion** — SSH entry point to private VMs (or use Azure Bastion instead)
2. **GitHub Actions self-hosted runner** — required if any workflow step needs to run commands *on* a private VM (e.g. post-deploy `az vm run-command invoke` against an AG in a private subnet)

This phase creates the hub VNet that later phases reuse.

1. Mint a fresh runner registration token and stage it in Key Vault (expires in 1 hour):
   ```bash
   TOKEN=$(gh api -X POST repos/<org>/<repo>/actions/runners/registration-token --jq .token)
   az keyvault secret set --vault-name <kv> --name github-runner-registration-token --value "$TOKEN"
   ```
2. `cd jumpbox`
3. Edit the parameter file for your target env — `parameters/dev.bicepparam` (or `nonprod` / `prod`): `githubOrg`, `githubRepo`, `runnerName`, `allowedManagementSourceAddressPrefix` (your office CIDR if `createPublicIp=true`)
4. Deploy:
   ```bash
   ./deploy.sh -s <sub-id> -g <hub-rg> -e dev -c
   ```

### Verify Phase 0

```bash
az vm show -g <hub-rg> -n vm-jumpbox-dev-hub --query publicIps -d -o tsv
ssh azureuser@<public-ip> 'systemctl status "actions.runner.*" --no-pager | head'
```

In GitHub: **Settings → Actions → Runners** — confirm the runner shows as *Idle* with the env-specific label (e.g., `self-hosted,linux,azure-hub,dev`).

---

## Phase 1 — Deploy the VM

1. `cd vm`
2. Edit the parameter file for your target env — `parameters/dev.bicepparam` (or `nonprod` / `prod`):
   - `vmName` (CAF-style, e.g., `vm-dockerapp-dev-eus-01`)
   - `vmSize` (defaults: B2s in dev, D2s_v5 in nonprod/prod)
   - `osType` / image reference (defaults to Ubuntu 24.04 LTS)
   - `adminUsername`
   - Key Vault coords in the `az.getSecret(...)` call for `adminPasswordOrKey`
   - `virtualNetworkName` — matches the hub VNet created in Phase 0 (`vnet-hub-<env>-eus`)
   - `allowedManagementSourceAddressPrefix` — **leave as `VirtualNetwork`** unless you need public SSH/RDP
3. Preview + deploy:
   ```bash
   ./deploy.sh -s <subscription-id> -g <resource-group> -e dev -c
   ```
   The `-c` flag creates the RG if it doesn't exist. Drop it if the RG is already there.
4. Confirm at the prompt after reviewing the what-if output.

### Verify Phase 1

```bash
az vm show -g <rg> -n <vmName> --query "{power:powerState,size:hardwareProfile.vmSize}" -d -o table
az vm run-command invoke -g <rg> -n <vmName> --command-id RunShellScript --scripts 'uname -a'
```

---

## Phase 2 — Deploy Dynatrace ActiveGate(s) *(optional)*

Deploys N ActiveGate VMs into a dedicated `snet-activegate` subnet of the hub VNet. OneAgents with a matching `networkZone` discover and fail over across AGs automatically — **no Azure load balancer is placed between OneAgent and ActiveGate**, per Dynatrace's explicit guidance (an LB there "can disrupt memory dump transmission").

**Token handling — User-Assigned Managed Identity pattern:**

The PaaS token is **never** embedded in the Bicep template, ARM properties, or the Custom Script Extension payload. Instead:

1. `activegate/main.bicep` creates (or references) a User-Assigned Managed Identity
2. A cross-RG sub-module grants the UAMI `Key Vault Secrets User` **scoped to the single secret** (not the whole vault)
3. The AG VM is deployed with the UAMI attached
4. At first boot, `install-activegate.sh` hits **IMDS directly** (`http://169.254.169.254/metadata/identity/oauth2/token`) to obtain an Entra access token for `https://vault.azure.net`, then calls the Key Vault REST API with `Authorization: Bearer <token>` to retrieve the PaaS token
5. Token is held only in shell memory for the installer download, then `unset`
6. The script retries the KV fetch for up to 5 min to cover Azure RBAC propagation lag
7. The downloaded installer is verified with `openssl cms` against `ca.dynatrace.com/dt-root.cert.pem` before execution

No Azure CLI is installed on the AG VM — just `curl` and `openssl`, which are already on the Ubuntu cloud image.

Installation uses the Linux **Custom Script Extension v2.1** (publisher `Microsoft.Azure.Extensions`, type `CustomScript`). Sentinels (`__API_BASE_URL__`, `__KEY_VAULT_NAME__`, …) in the shell script are substituted via a Bicep `replace()` chain — **not `format()`**, which misparses bash `${VAR}` syntax.

1. `cd activegate`
2. Edit the parameter file for your target env — `parameters/dev.bicepparam`, `nonprod.bicepparam`, or `prod.bicepparam`. Env defaults:
   | Env | instanceCount | vmSize | zones |
   |---|---|---|---|
   | dev | 1 | Standard_B2ms | [] |
   | nonprod | 1 | Standard_D2s_v5 | ['1'] |
   | prod | 2 | Standard_D2s_v5 | ['1','2'] |

   Values you'll always edit in each file:
   - `dynatraceTenantId`, `networkZone`, `group`
   - `keyVaultName`, `keyVaultResourceGroup`, `paasTokenSecretName` — **no token param anywhere**
   - `virtualNetworkName` — matches the hub VNet for that env (created by Phase 0)
   - `createUserAssignedIdentity = true` and `grantKeyVaultAccess = true` unless you provisioned the UAMI and role assignment out-of-band
3. Deploy:
   ```bash
   ./deploy.sh -s <sub-id> -g <hub-rg> -e dev
   ```

### Verify Phase 2

On each AG VM:
```bash
sudo systemctl is-active dynatracegateway
sudo tail -n 50 /var/log/dynatrace/gateway/current/gateway.log
sudo tail -n 50 /var/log/azure/custom-script/handler.log       # CSE output
```

In the Dynatrace UI: **Deployment Status → ActiveGates** — both instances should appear with the configured network zone and group.

### How OneAgents route through these ActiveGates

Network zones are the preferred mechanism. Set the **same `networkZone` value** on the OneAgent `.bicepparam` (Phase 3) that you set here. OneAgents receive the list of AGs in that zone from the Dynatrace cluster at install/update time and handle failover themselves. Priority if no AG in the zone is reachable: same zone → alternative zone → default zone → any AG (configurable per zone in the Dynatrace UI).

---

## Phase 3 — Install Dynatrace OneAgent

1. `cd oneagent` (from repo root)
2. Edit the parameter file for your target env — `parameters/dev.bicepparam`, `nonprod.bicepparam`, or `prod.bicepparam`:
   - `vmName` — **must match the VM from Phase 1**
   - `osType` — same as Phase 1
   - `dynatraceTenantId` (e.g., `abc12345`)
   - `dynatraceServerUrl` — two shapes:
     - **Blank** → direct-to-SaaS (OneAgent resolves from `tenantId`). Use when ActiveGate is skipped.
     - **AG-routed** → `https://<activegate-fqdn>:9999/e/<env-id>/api` (v1.3 corrected form; the legacy `/communication` endpoint is deprecated). Use when Phase 2 is deployed.
   - `hostGroup`, optional `networkZone` — **set this to match the ActiveGates from Phase 2** to route through them via network-zone discovery
   - Key Vault coords in `az.getSecret(...)` for `dynatracePaasToken`
3. Deploy:
   ```bash
   ./deploy.sh -s <subscription-id> -g <resource-group> -e dev
   ```

### Verify Phase 3

On the VM:
```bash
# Linux
sudo /opt/dynatrace/oneagent/agent/tools/oneagentctl --get-deployment-id
sudo /opt/dynatrace/oneagent/agent/tools/oneagentctl --version
systemctl status oneagent

# Windows
& 'C:\Program Files (x86)\dynatrace\oneagent\agent\tools\oneagentctl.exe' --get-deployment-id
```

In the Dynatrace UI: **Deployment Status → OneAgents** (host should appear as *Running*) and **Infrastructure → Hosts** (confirm `hostGroup`, tags, and Docker container count once the app is running). If you deployed ActiveGates, open the host details → **Connectivity** to confirm it's routing through an AG in your network zone.

---

## POC — single-RG quick-start

This section is the **detailed operator walkthrough** for the POC variant. For a 30-second overview + comparison to production, see [Alternative: single-RG POC variant](#alternative-single-rg-poc-variant-poc) above.

**Time estimate:** ~15 min end-to-end. `poc-setup.sh` is ~90 seconds; Bicep deploy is ~8–10 minutes (VM provisioning + cloud-init + OneAgent extension).

**Cost estimate:** ~$0.20/hour for the two VMs (D2s_v5 + B2s) + Premium_LRS disk. Tear down when not actively testing.

### POC prerequisites

Much shorter than the production prereqs (which cover the 4-phase hub-spoke topology). For the POC you need:

- [ ] An **existing Azure resource group** (any region). The POC will deploy into it; it won't create the RG.
- [ ] Azure subscription access with **Owner or User Access Administrator** on that RG (needed to create the Entra app registration's role assignments).
- [ ] Azure CLI 2.60+ logged in (`az login`).
- [ ] Dynatrace SaaS environment — free trial works. Know your **environment ID** (the `abc12345` in `https://abc12345.live.dynatrace.com`).
- [ ] A Dynatrace **PaaS token** with only the `InstallerDownload` scope. Mint one at **Access tokens → Generate new token**.
- [ ] A GitHub repository with Actions enabled (only required if you want to deploy via CI; `poc/deploy.sh` works fine without GitHub).
- [ ] `openssl` available locally (for the random KV name suffix generated by the setup script).

### Step 1 — Configure `poc-setup.sh`

Open `poc/scripts/poc-setup.sh` and edit the config block at the top. You can also set these as environment variables before running the script — the script picks up either.

```bash
SUBSCRIPTION_ID="<your-subscription-id>"
RG_NAME="<your-existing-rg>"              # existing RG — script will NOT create it
LOCATION=""                                # empty = derive from the existing RG
GH_ORG="<your-github-org>"
GH_REPO="<your-github-repo>"
KV_NAME_PREFIX="kv-dt-poc"                 # random suffix appended for global uniqueness
DYNATRACE_PAAS_TOKEN="<paste-your-paas-token-here>"
SSH_KEY_PATH="$HOME/.ssh/azure-dt-poc-key"
```

The script fails fast if any `<placeholder>` value is left in place.

### Step 2 — Run `poc-setup.sh`

```bash
chmod +x poc/scripts/poc-setup.sh
./poc/scripts/poc-setup.sh
```

What it does (all idempotent against an existing RG):

1. Verifies the RG exists; derives `LOCATION` from it if you left `LOCATION=""`.
2. Warns if any POC resource name already exists in the RG (safe — subsequent Bicep deploy will update in place).
3. Generates an SSH keypair at `$SSH_KEY_PATH` if one doesn't exist.
4. Creates a Key Vault named `kv-dt-poc-<random>` with firewall enabled + **AzureServices bypass** (required for ARM's `az.getSecret()` to work).
5. Stores two secrets in the vault: `dynatrace-paas-token` and `admin-ssh-public-key`.
6. Creates a User-Assigned Managed Identity named `id-activegate-kv-reader` and grants it `Key Vault Secrets User` scoped to **just the PaaS token secret** (least privilege).
7. Creates an Entra app registration `github-dt-poc-deploy` with two federated credentials:
   - `repo:<org>/<repo>:ref:refs/heads/main` — covers push-to-main trigger
   - `repo:<org>/<repo>:environment:poc` — covers `environment: poc` binding used by the workflow
8. Grants the Entra app `Contributor` on the RG and `Key Vault Secrets User` on the vault.
9. Prints the values to paste into GitHub Variables and `poc/main.bicepparam`.

**Save the printed output — you'll paste it in steps 3 and 4.**

### Step 3 — Configure GitHub

Skip this step if you plan to deploy only locally via `poc/deploy.sh`.

1. **Repository variables** at Settings → Secrets and variables → Actions → **Variables** tab (not the Secrets tab — these are identifiers, not secrets):

   | Name | Value |
   |---|---|
   | `AZURE_TENANT_ID` | (from setup output) |
   | `AZURE_SUBSCRIPTION_ID` | (from setup output) |
   | `AZURE_CLIENT_ID` | (from setup output — Entra app's appId) |
   | `RG_POC` | your existing RG name |

2. **GitHub Environment** at Settings → Environments → **New environment** → name: `poc`. Leave required reviewers at 0, no branch rule. Declaring the environment enables per-env deployment history in the UI and lets you add reviewers later without touching the workflow.

### Step 4 — Update `poc/main.bicepparam`

Replace the placeholders with the values `poc-setup.sh` printed:

```bicep
param keyVaultName = 'kv-dt-poc-<random>'           // <- paste printed value
param managedIdentityResourceId = '/subscriptions/...'  // <- paste printed value
param managedIdentityClientId = '<UAMI_CLIENT_ID>'      // <- paste printed value
```

Also replace the three placeholders inside both `az.getSecret()` calls:
- `<sub-id>` → your subscription ID
- `<existing-rg>` → your RG name
- `kv-dt-poc-<random>` → the actual KV name

Then edit the Dynatrace settings if they don't match your environment:
- `dynatraceEnvironmentId` — your environment ID (e.g., `abc12345`)
- `networkZone` — defaults to `azure-eastus2-poc`; change region if different
- `activeGateGroup` / `hostGroup` — optional labels shown in the Dynatrace UI

### Step 5 — Deploy

**Option A — via GitHub Actions (push or manual):**

Commit the edited `poc/main.bicepparam` and push to `main`. The `deploy-poc.yml` workflow triggers automatically on any change under `poc/**`. You can also dispatch it manually from the Actions tab. The workflow runs three jobs: `lint` → `validate` (what-if) → `deploy`. The step summary at the top of the run shows the deployment name and verification pointers.

**Option B — local (laptop or jumpbox):**

```bash
chmod +x poc/deploy.sh
./poc/deploy.sh -s <subscription-id> -g <existing-rg>
```

The script runs `what-if`, prompts you to confirm, then runs `az deployment group create`. Add `-y` to skip the prompt for unattended runs.

### Step 6 — Verify

**Azure side:**
```bash
az resource list -g <existing-rg> \
  --query "[?starts_with(name,'vm-') || starts_with(name,'nic-') || starts_with(name,'vnet-dt-poc') || starts_with(name,'nsg-')].{name:name,type:type}" \
  -o table

az vm boot-diagnostics get-boot-log -g <existing-rg> -n vm-activegate-poc | tail -60
```

Boot diagnostics should show cloud-init: IMDS token retrieved → PaaS token fetched from KV → installer downloaded → `dynatracegateway` service active.

**Dynatrace UI:**
- **Deployment Status → ActiveGates** — `vm-activegate-poc` with its private IP and group `poc-<region>`.
- **Hosts** — `vm-workload-test-01` with host group `poc-workloads`, monitoring mode *fullstack*.
- **Settings → Preferences → Network zones** — `azure-<region>-poc` listed with both the AG and OneAgent registered.

**End-to-end traffic flow** — confirm OneAgent routes through the AG, not direct to SaaS. SSH to the workload VM (via Azure Bastion, a jumpbox, or a temporary public IP) and run:

```bash
ssh -i ~/.ssh/azure-dt-poc-key azureuser@<workload-vm-private-ip>
sudo /opt/dynatrace/oneagent/agent/tools/oneagentctl --get-server
```

Expected output: `https://10.10.10.X:9999/e/<env-id>/api` — the AG's private IP. If it shows `*.live.dynatrace.com` instead, OneAgent bypassed the AG (check the `server` setting in the extension's ARM properties).

### Step 7 — Teardown

When you're done testing, run the surgical teardown — it removes only POC resources, **preserving the RG and anything else in it**:

```bash
chmod +x poc/scripts/teardown-poc.sh
./poc/scripts/teardown-poc.sh -g <existing-rg>
```

Add `-y` for unattended teardown (skips all prompts). Add `-a` to also delete the Entra app registration at the end.

The script deletes: both VMs → NICs → managed disks left behind → VNet → NSGs → UAMI → Key Vault (soft-delete + purge). You'll be prompted per Key Vault since purge is irreversible.

Also revoke the Dynatrace PaaS token from the Dynatrace UI: **Access tokens → find your token → Delete**. The AG and OneAgent entries in Dynatrace Deployment Status time out automatically, or you can delete them manually.

### POC-specific things that bite

- **KV firewall + ARM's `getSecret()`** — the setup script enables `--bypass AzureServices` on the Key Vault. Without it, ARM's request to KV fails with *"Access denied to first party service"* even with correct RBAC, because ARM's IP isn't in the default data-plane allow-list.
- **Existing RG location mismatch** — if you set `LOCATION` manually and it differs from the RG's actual location, the VMs/VNet get created in `LOCATION` but the RG itself is elsewhere. Cross-region traffic. The script warns and waits 5s before proceeding.
- **RBAC propagation** — the UAMI gets `Key Vault Secrets User` ~30s before the AG VM boots. The install script on the VM retries the KV fetch for 5 min to cover propagation lag, so first-boot isn't fragile.
- **Collision with real workloads** — if your existing RG has other VMs in the `10.10.0.0/16` range, the POC VNet CIDR will conflict. Either clear those subnets or edit `poc/main.bicep` CIDRs before deploying.
- **SSH key not stored locally** — `poc-setup.sh` stores the SSH public key in Key Vault but keeps the private key at `$SSH_KEY_PATH`. If you lose the private key, regenerate with a new keypair and re-run `poc-setup.sh` (it'll overwrite the KV secret).
- **Teardown and shared RG** — never run `az group delete` on the POC RG if it has non-POC resources. Always use `teardown-poc.sh`.
- **Federated credential subject strings** — the setup script creates creds for both `refs/heads/main` AND `environment:poc`. Workflow runs that don't match either fail with `AADSTS700213`. If you rename your default branch or change the environment name, update federated creds.
- **Workflow fails with "environment poc not found"** — you didn't create the GitHub Environment (Step 3.2). Workflows reference `environment: poc` and block if it doesn't exist.

---

## CI/CD — deploying via GitHub Actions

Six workflow files in `.github/workflows/` — one reusable + five phase-specific, all driven by OIDC federated credentials (no long-lived SPN secret in GitHub).

| Workflow | Kind | Trigger | Target env | Runner |
|---|---|---|---|---|
| `validate-bicep.yml` | Standalone | PR on `*.bicep` / `*.bicepparam` | — | GH-hosted |
| `reusable-deploy.yml` | **`workflow_call`** (called by others) | Internal | — | GH-hosted |
| `deploy-jumpbox.yml` | Standalone (mints runner token) + calls reusable | Manual dispatch | Selected (default `dev`) | GH-hosted |
| `deploy-vm.yml` | Calls reusable | Manual dispatch | Selected (default `dev`) | GH-hosted |
| `deploy-activegate.yml` | Calls reusable + self-hosted validate | Manual dispatch | Selected (default `dev`) | Deploy on GH-hosted; validation job on self-hosted (jumpbox) |
| `deploy-oneagent.yml` | Calls reusable | Push to `main` on `oneagent/**` paths **or** manual dispatch | Push → `dev` always; dispatch → selected | GH-hosted |
| `deploy-poc.yml` | **Standalone** (does NOT call reusable) | Push to `main` on `poc/**` paths **or** manual dispatch | `poc` (0 reviewers) | GH-hosted |

**`reusable-deploy.yml`** encapsulates the common deploy path: OIDC login → `az deployment group what-if` with output captured to an artifact → `azure/arm-deploy@v2` → markdown step summary. Each caller supplies `phase`, `template`, `parameters`, `resource-group`, `environment`, and optional `timeout-minutes`. ActiveGate and Jumpbox keep their own top-level jobs because they have unique pre/post steps (self-hosted validate; pre-deploy token minting) — they still `uses:` the reusable for the deploy itself.

### CI/CD promotion flow

```
  git push origin main      -->  auto-deploy to DEV  (Phase 3 only)
                  │
                  ▼
  Actions → Run workflow
  Deploy Phase 3 → nonprod  -->  requires environment reviewers
                  │
                  ▼
  Deploy Phase 3 → prod     -->  requires environment reviewers
```

**Push to `main` NEVER deploys to `prod` or `nonprod`.** The `environment:` key is computed as `${{ github.event_name == 'push' && 'dev' || inputs.environment }}`, so push-triggered runs are hard-pinned to `dev`. Prod promotion is always an explicit manual dispatch gated by the `prod` environment's required reviewers.

### Workflow hardening applied

Every deploy workflow:

- **`lint` job runs before `deploy`** — every deploy re-validates the Bicep even on manual dispatch (path-filtered PR validation is no substitute)
- **`concurrency:` group per phase per environment** — e.g., `deploy-oneagent-prod`; prevents two runs clobbering the same RG. `cancel-in-progress: false` so an in-flight deploy finishes rather than being killed mid-ARM-transaction
- **`timeout-minutes:`** — 10 for lint, 30 for deploy, 45 for AG (includes IMDS/KV wait), 15 for validation
- **`permissions:` minimized** — only `id-token: write` + `contents: read`
- **What-if output captured as artifact** — `what-if-<phase>-<env>-<run-id>`, 30-day retention, reviewable from the workflow run page
- **`$GITHUB_STEP_SUMMARY`** — each run renders a markdown summary with deployment name, RG, env, status, and a link to the run — visible in the Actions UI without digging into step logs

### One-time OIDC setup

Run locally as a user with `User Access Administrator` on the target RGs and `Application Administrator` in Entra ID:

```bash
./.github/scripts/setup-oidc.sh \
  -o <github-org> \
  -r DynatraceOneAgentBicep \
  -s <subscription-id> \
  -h rg-hub-observability-eastus \
  -w rg-workload-prod-eastus \
  -k kv-observability-shared
```

The script:
- Creates an Entra app registration and service principal
- Federates it with GitHub for `main` branch pushes, each environment (`dev`/`nonprod`/`prod`), and pull requests
- Grants `Contributor` on hub + workload RGs
- Grants `User Access Administrator` on hub RG (needed for the UAMI → KV Secrets User role assignment during Phase 2)
- Grants `Key Vault Secrets User` on the Key Vault (needed for `az.getSecret()` resolution during Phase 3)
- Prints the values to store as GitHub **repository variables** (not secrets — these are identifiers)

### GitHub environments — required

Create three environments at **Settings → Environments**:

| Environment | Required reviewers | Deployment branch rule |
|---|---|---|
| `dev` | 0 (or 1 optional) | `main` |
| `nonprod` | ≥1 | `main` |
| `prod` | ≥2, separate team | `main` only (protected) |

Without these, push-to-main still deploys to `dev` (correct behavior), but manual dispatch to `prod` has no gate.

### GitHub repository variables required

```
AZURE_CLIENT_ID           (from setup-oidc.sh output)
AZURE_TENANT_ID
AZURE_SUBSCRIPTION_ID
HUB_RESOURCE_GROUP
WORKLOAD_RESOURCE_GROUP
KEY_VAULT_NAME
```

Plus one repository **secret**:

```
GH_PAT_FOR_RUNNER_REG    (fine-grained PAT with Administration: Read and write on this repo)
```

Used only by `deploy-jumpbox.yml` to mint short-lived runner registration tokens before Phase 0 deployment.

### One-time OIDC setup

Run locally as a user with `User Access Administrator` on the target RGs and `Application Administrator` in Entra ID:

```bash
./.github/scripts/setup-oidc.sh \
  -o <github-org> \
  -r DynatraceOneAgentBicep \
  -s <subscription-id> \
  -h rg-hub-observability-eastus \
  -w rg-workload-prod-eastus \
  -k kv-observability-shared
```

The script:
- Creates an Entra app registration and service principal
- Federates it with GitHub for `main` branch pushes, each environment (`dev`/`nonprod`/`prod`), and pull requests
- Grants `Contributor` on hub + workload RGs
- Grants `User Access Administrator` on hub RG (needed for the UAMI → KV Secrets User role assignment during Phase 2)
- Grants `Key Vault Secrets User` on the Key Vault (needed for `az.getSecret()` resolution during Phase 3)
- Prints the values to store as GitHub **repository variables** (not secrets — these are identifiers)

### GitHub repository variables required

```
AZURE_CLIENT_ID           (from setup-oidc.sh output)
AZURE_TENANT_ID
AZURE_SUBSCRIPTION_ID
HUB_RESOURCE_GROUP
WORKLOAD_RESOURCE_GROUP
KEY_VAULT_NAME
```

Plus one repository **secret**:

```
GH_PAT_FOR_RUNNER_REG    (fine-grained PAT with Administration: Read and write)
```

Used only by `deploy-jumpbox.yml` to mint short-lived runner registration tokens before Phase 0 deployment.

### Why ARM-resolved secrets (`az.getSecret()`) beat runner-fetched secrets

- The PaaS token value **never enters the runner's process memory, environment, step outputs, or logs**
- Masked step outputs are still vulnerable to timing/length attacks and debug logs; `getSecret()` eliminates that attack surface entirely
- The same `.bicepparam` works from a local workstation for disaster-recovery runs — `getSecret()` resolves via the interactive `az` session
- GitHub audit logs show which workflow ran, not the token value

**Requires:** Key Vault with `enabledForTemplateDeployment: true` (or RBAC), plus `Microsoft.KeyVault/vaults/deploy/action` on the deploying principal (included in `Key Vault Secrets User`).

### Action version management (Dependabot)

`.github/dependabot.yml` opens weekly PRs under the `github-actions` ecosystem. Two recommended operator flows from here:

1. **Tag-based + Dependabot (current)** — workflows reference `azure/login@v2`, `actions/checkout@v4`. Dependabot proposes bumps when a new major lands. Simpler, but tags are mutable until you pin.
2. **SHA-pinned + Dependabot** — replace every `@vN` with the current SHA (`uses: azure/login@abc123...`). Dependabot then proposes SHA-pin updates with release notes. Strictest supply-chain posture; recommended for prod. Example of pinning one action at a time:
   ```bash
   # get the current SHA for azure/login@v2
   gh api repos/Azure/login/git/refs/tags/v2 --jq .object.sha
   ```
   Paste the SHA with a comment giving the human-readable version, e.g. `uses: azure/login@<sha>  # v2.x.y`.

---

## Deploying from a Linux jumpbox

The deploy flow is identical from Windows, Mac, Cloud Shell, or a Linux jumpbox — only authentication differs.

```bash
ssh azureuser@<jumpbox>
az login --identity          # or: az login --use-device-code
az account set --subscription <sub-id>

git clone <repo-url> DynatraceOneAgentBicep
cd DynatraceOneAgentBicep/vm
vim parameters/dev.bicepparam
./deploy.sh -s <sub-id> -g <rg-name> -e dev -c

cd ../oneagent
vim parameters/dev.bicepparam
./deploy.sh -s <sub-id> -g <rg-name> -e dev
```

**Jumpbox identity requirements** (managed-identity path, recommended):
- `Contributor` (or `VM Contributor` + `Network Contributor`) on the target RG
- `Key Vault Secrets User` on the Key Vault

---

## Common things that bite

### Phase 0 (Jump box + self-hosted runner)

- **Runner registration token expires in 1 hour** — mint it just before deploy via `gh api -X POST repos/<org>/<repo>/actions/runners/registration-token --jq .token`. Store in Key Vault so `az.getSecret()` resolves it at deploy time. If the CSE fails with `Invalid configuration provided for the runner`, your token already expired — refresh and re-run.
- **`--replace` on `config.sh`** — without it, re-running the extension fails because the runner name is already registered. The install script sets `--replace` so re-deploys cleanly re-register.
- **Public IP exposes SSH** — if `createPublicIp = true`, the NSG opens port 22. Set `allowedManagementSourceAddressPrefix` to your office CIDR, not `*`. Alternatively use Azure Bastion and set `createPublicIp = false`.
- **Runner needs outbound 443 to github.com** — if the jumpbox subnet is force-tunneled through Azure Firewall, add an application rule for `*.actions.githubusercontent.com`, `github.com`, `api.github.com`, `*.pkg.github.com`.
- **Self-hosted runner runs as `ghrunner`, not root** — `az vm run-command invoke` from a workflow uses the VM's root context, but anything the runner executes directly runs as `ghrunner`. Grant that user whatever local permissions your workflow needs.
- **PAT scope for registration token minting** — fine-grained PAT with *Administration: Read and write* on the target repo. Classic PATs work with `repo` + `admin:org` but are coarser.

### Phase 1 (VM)

- **Key Vault access denied** — the deploying principal lacks `Key Vault Secrets User`, or the KV has RBAC authorization off without `enabledForTemplateDeployment = true`. Fix in KV **Access configuration**.
- **CRLF line endings on `deploy.sh`** — if edited on Windows, strip them: `sed -i 's/\r$//' deploy.sh`.
- **VM size not available in region/zone** — `Standard_D2s_v5` isn't in every region/zone. Check: `az vm list-skus -l <region> --zone --size Standard_D2s_v5 -o table`.
- **Accelerated networking unsupported** — smaller SKUs (e.g., `Standard_B2s`) reject it. Set `enableAcceleratedNetworking = false` or pick a D/E/F-series size.
- **TrustedLaunch incompatibility** — older Gen1-only images fail. The Ubuntu 24.04 and WS2022 `azure-edition` SKUs are Gen2/TrustedLaunch-ready. If you bring a custom image, either mark it Gen2 or set `securityType = 'Standard'`.
- **PremiumV2_LRS / UltraSSD_LRS on the OS disk** — not allowed for OS disks. Use `Premium_LRS` or `StandardSSD_LRS` for OS; those faster types are data-disk-only.
- **Subnet already has an NSG** — if `createVirtualNetwork = false` and the existing subnet is already bound, attaching another NSG will conflict. Leave `createNetworkSecurityGroup = false` for BYO-VNet scenarios.
- **SSH key format** — `adminPasswordOrKey` must be the **public** key in OpenSSH format (starts with `ssh-rsa` / `ssh-ed25519`), not the private key and not a `.ppk`.
- **Public SSH/RDP** — the default `allowedManagementSourceAddressPrefix = 'VirtualNetwork'` blocks access from the internet. Expect to reach the VM via the jumpbox, Bastion, or a VPN. Don't change this to `*`.

### Phase 2 (ActiveGate)

- **`commandToExecute` vs `script`** — always use `protectedSettings.script` (base64, encrypted). Putting the installer command in `settings.commandToExecute` trips the `protect-commandtoexecute-secrets` Bicep linter rule *and* writes the token in plaintext into ARM deployment history. This module uses `protectedSettings.script`.
- **CSE handler log location** — install failures show up at `/var/log/azure/custom-script/handler.log` on the VM. The downloaded script and stdout/stderr are under `/var/lib/waagent/custom-script/download/0/`. `journalctl -u walinuxagent` also helps when the handler itself misbehaves.
- **No load balancer between OneAgent and ActiveGate** — Dynatrace documents this causes memory-dump transmission failures. Deploy ≥2 AGs and let OneAgent handle discovery via `networkZone`. This module intentionally has no `loadBalancers` resource.
- **`--set-server` / `--set-tenant-token` are NOT ActiveGate flags** — those belong to OneAgent. The AG installer embeds the tenant URL and token into the binary it hands back, which is why the installer download requires auth. Don't try to pass them.
- **Service name is `dynatracegateway`** (one word, no hyphen). `systemctl status dynatrace-gateway` returns "Unit not found" — a common typo.
- **Installer download returns the installer binary, not JSON** — the install script checks the first bytes for a shebang (`#!/`). If the request returns HTML or JSON, it means the token is wrong or expired. 401/403 responses fail the download check.
- **Outbound 443 to Dynatrace SaaS** — `*.live.dynatrace.com` and the cluster region host must be reachable. **No Azure service tag for Dynatrace exists** as of 2026 — a force-tunneled egress via Azure Firewall requires explicit FQDN application rules on the gateway FQDNs.
- **Inbound 9999 from VNet** — this module opens TCP 9999 from `VirtualNetwork` (covers the same VNet + peered VNets + connected on-prem). If your app VMs live in a peered VNet, make sure the peering allows traffic.
- **AG ARM64 SKUs** — if you set `vmSize` to an Ampere SKU (e.g. `Standard_D4ps_v5`), also set `architecture = 'arm64'` so the installer API returns the ARM64 binary.
- **Re-running the extension** — bump the `forceUpdateTag` param (default `'1'`) to force a CSE re-run. The script is idempotent for downloads but the installer itself is not — if AG is already installed, the install command will exit non-zero. Uninstall first (`sudo /opt/dynatrace/gateway/uninstall.sh`) if you genuinely need a reinstall.
- **Disk fill during cluster outages** — AG queues data locally under `/var/log/dynatrace/gateway`. Default OS disk size in `parameters/nonprod.bicepparam` / `prod.bicepparam` is 64 GB; size up if your environment has long-tail cluster availability issues.
- **UAMI — RBAC propagation lag** — after `grantKeyVaultAccess: true` creates the role assignment on the secret, Azure RBAC takes up to 5 minutes to propagate. The install script retries 20× at 15s intervals to cover this. If the first boot log still shows `403 Forbidden` from Key Vault after that window, the role assignment didn't land — check `az role assignment list --assignee <uami-principal-id> --scope <secret-id>`.
- **UAMI — wrong client ID passed** — `userAssignedIdentityClientId` must be the **client ID** (GUID starting with the Entra app), not the resource ID. The Bicep module reads `uami.properties.clientId`. If you pass `uami.id` by mistake, IMDS returns `invalid_request`.
- **IMDS unreachable** — a malformed NSG egress rule can block `169.254.169.254`. The install script fails fast with *"failed to obtain Entra access token from IMDS"*. From the VM: `curl -H Metadata:true "http://169.254.169.254/metadata/instance?api-version=2021-02-01"` should return JSON.
- **User Access Administrator required on KV RG** — `grantKeyVaultAccess: true` creates an `Microsoft.Authorization/roleAssignments` resource scoped to the secret. `Contributor` is not sufficient — the deploying principal also needs `User Access Administrator` (or `Owner`) on the Key Vault's RG. `setup-oidc.sh` grants this.
- **`dynatraceautoupdater` service** — AG runs a second systemd unit that keeps it updated from the cluster. `systemctl status dynatraceautoupdater` should also be active. If it isn't, auto-update fails silently — updates won't land until someone notices.
- **Installer signature verification** — the script verifies the installer with `openssl cms` against the Dynatrace root CA pulled from `ca.dynatrace.com/dt-root.cert.pem`. If `ca.dynatrace.com` is unreachable, verification is skipped with a warning — install proceeds but integrity isn't confirmed. Whitelist `ca.dynatrace.com` on any FQDN firewall rule.

### Phase 3 (OneAgent)

- **VM must be running** — the Azure Guest Agent on the VM pulls down and executes the extension. Deallocated VMs fail with a provisioning timeout. `az vm start -g <rg> -n <vmName>` first.
- **Wrong token scope** — Ingest tokens and API tokens without `InstallerDownload` are rejected. Check in Dynatrace: **Access Tokens → your token → scopes → InstallerDownload**.
- **Managed vs SaaS URL confusion** — for Dynatrace Managed, `dynatraceServerUrl` is required and looks like `https://<your-cluster>/e/<env-id>/api`. For SaaS, leaving it blank lets OneAgent resolve from `tenantId`.
- **Token logged in `settings`** — never put the token in `settings` (plaintext in ARM history). Always `protectedSettings`. The module already does this; just confirm if you edit it.
- **Host appears but shows no Docker containers** — OneAgent is running but Docker isn't, or the app hasn't started yet. Check `systemctl status docker` and `docker ps` on the VM. Docker auto-detection happens on container start, not continuously.
- **"Host limit reached"** — your Dynatrace license cap is hit. The extension installs but the host reports in *disabled* state.
- **What-if noise** — extension resources sometimes show as `Modify` on re-run even without real changes (properties like `provisioningState` flip). Safe to ignore.
- **Re-deploying does not re-install** — if you change `dynatracePaasToken` or `settings`, the extension re-runs. If OneAgent itself is wedged, uninstall the extension first: `az vm extension delete -g <rg> --vm-name <vm> -n DynatraceOneAgent` then redeploy.
- **Corporate egress** — the VM must reach `*.live.dynatrace.com` (SaaS) or your Managed cluster over 443. A restrictive NSG/firewall will make OneAgent install succeed but reporting fail.
- **Wrong installer flag name** — the monitoring-mode flag is `--set-monitoring-mode=fullstack|infra-only`. `--set-infra-only=0|1` (seen in older blog posts) is **not** a documented flag and is silently ignored. This module uses the documented form.
- **`hostGroup` placement** — the Dynatrace-documented shape is a top-level `settings.hostGroup` key, not `--set-host-group=` in `installerArguments`. Both technically work, but mixing the two causes confusing host-group behavior when the values diverge.
- **Stale `typeHandlerVersion`** — handler families before v2.200 do not honor `protectedSettings.token` the same way, meaning the token can end up less protected than you expect. Pin `'2.0'` (or newer) and set `autoUpgradeMinorVersion: true`.
- **Old Dynatrace doc shortlinks 404** — `docs.dynatrace.com/docs/shortlink/oneagent-azure*` and the `ingest-from/technology-support/cloud-platforms/microsoft-azure/deployment/*` paths have been retired. The current canonical doc lives at `ingest-from/microsoft-azure-services/azure-integrations/azure-vm`.

### GitHub Actions / CI-CD

- **`typeHandlerVersion` must be 2-digit** — `'2.0'` works, `'2.0.1'` fails with `InvalidParameter`. Azure VM extensions follow `major.minor` only.
- **`az.getSecret()` returns `Forbidden` after granting RBAC** — Azure RBAC propagation can take up to 5 min. Re-run the workflow after the wait. Also verify `enabledForTemplateDeployment: true` on the vault — without it, `getSecret()` fails even with correct RBAC.
- **OIDC subject string must exactly match the federated credential** — `repo:<org>/<repo>:environment:prod` vs `repo:<org>/<repo>:ref:refs/heads/main`. If the workflow's `environment:` or trigger doesn't match any federated cred, `azure/login@v2` fails with `AADSTS700213`. `setup-oidc.sh` creates credentials for main, PR, and all three environments.
- **`id-token: write` permission missing** — without `permissions: id-token: write` at the workflow or job level, `azure/login@v2` can't request an OIDC token. Every deploy workflow has this.
- **Repo variables vs secrets confusion** — `AZURE_CLIENT_ID` etc. are identifiers, not secrets. Store as repository **variables** (`vars.AZURE_CLIENT_ID`), not secrets. Masking identifiers makes troubleshooting logs harder without meaningful security gain.
- **Self-hosted runner shows as Offline** — the `actions.runner.*` systemd service died. SSH to the jumpbox: `systemctl status 'actions.runner.*'` and `journalctl -u 'actions.runner.*' -n 100`. Most common cause: revoked registration (someone removed the runner from GitHub UI). Bump `forceUpdateTag` on the `runnerInstall` module with a fresh registration token to re-register.
- **Infra-only mode for Phase 0 + Phase 2 VMs** — the jumpbox and ActiveGate VMs are infrastructure, not app hosts. Set `infraOnly = true` in their OneAgent bicepparam (if you later add OneAgent to them) to save Host Units. Full-stack mode inflates your Dynatrace license consumption.
- **If you later add a Load Balancer in front of AGs** — a custom `DenyAllInbound` at priority 4096 overrides Azure's default `AllowAzureLoadBalancerInBound` (priority 65001). Add an explicit `AllowAzureLoadBalancerInBound` rule at a priority below your deny rule (e.g., 120) with source `AzureLoadBalancer` service tag. Without it the LB marks backends unhealthy within 5 seconds. This module doesn't deploy an LB — Dynatrace explicitly warns against LB between OneAgent and AG — but if you add one for other reasons, remember the NSG rule.

### General

- **Bicep version drift** — run `az bicep upgrade` periodically; user-defined types and `.bicepparam` features evolve.
- **Deployment name collisions** — the scripts timestamp deployment names, so repeated runs are safe. If you hand-craft deployment names, reuse fails with stale state.
- **Wrong subscription active** — `az account show` before deploying. The scripts set it explicitly via `-s`, but interactive shells drift.

---

## References

All URLs below were fetched during validation on 2026-04-21 and returned HTTP 200 unless noted.

### Microsoft Learn — Bicep language & best practices

- Bicep best practices — https://learn.microsoft.com/azure/azure-resource-manager/bicep/best-practices
- Bicep linter rules — https://learn.microsoft.com/azure/azure-resource-manager/bicep/linter
- Parameter files (`.bicepparam`) — https://learn.microsoft.com/azure/azure-resource-manager/bicep/parameter-files
- Key Vault parameter (`az.getSecret`) — https://learn.microsoft.com/azure/azure-resource-manager/bicep/key-vault-parameter
- User-defined data types — https://learn.microsoft.com/azure/azure-resource-manager/bicep/user-defined-data-types
- Conditional resource deployment (`existing = if`) — https://learn.microsoft.com/azure/azure-resource-manager/bicep/conditional-resource-deployment
- File structure / `metadata description` — https://learn.microsoft.com/azure/azure-resource-manager/bicep/file
- Lambda functions (`toObject`) — https://learn.microsoft.com/azure/azure-resource-manager/bicep/bicep-functions-lambda
- `outputs-should-not-contain-secrets` rule — https://learn.microsoft.com/azure/azure-resource-manager/bicep/linter-rule-outputs-should-not-contain-secrets

### Microsoft Learn — ARM template resource schemas

- `Microsoft.Compute/virtualMachines` — https://learn.microsoft.com/azure/templates/microsoft.compute/virtualmachines
- `Microsoft.Compute/virtualMachines/extensions` — https://learn.microsoft.com/azure/templates/microsoft.compute/virtualmachines/extensions
- `Microsoft.Network/virtualNetworks` — https://learn.microsoft.com/azure/templates/microsoft.network/virtualnetworks
- `Microsoft.Network/virtualNetworks/subnets` — https://learn.microsoft.com/azure/templates/microsoft.network/virtualnetworks/subnets
- `Microsoft.Network/networkSecurityGroups` — https://learn.microsoft.com/azure/templates/microsoft.network/networksecuritygroups
- `Microsoft.Network/publicIPAddresses` — https://learn.microsoft.com/azure/templates/microsoft.network/publicipaddresses
- `Microsoft.Network/networkInterfaces` — https://learn.microsoft.com/azure/templates/microsoft.network/networkinterfaces

### Microsoft Learn — Azure features referenced by the VM module

- Trusted Launch — https://learn.microsoft.com/azure/virtual-machines/trusted-launch
- Managed disks overview — https://learn.microsoft.com/azure/virtual-machines/managed-disks-overview
- Azure Native Dynatrace Service (partner overview) — https://learn.microsoft.com/en-us/azure/partner-solutions/dynatrace/overview

### Microsoft Learn — Custom Script Extension & related (ActiveGate)

- Custom Script Extension v2 (Linux) — https://learn.microsoft.com/azure/virtual-machines/extensions/custom-script-linux
- cloud-init on Azure Linux — https://learn.microsoft.com/azure/virtual-machines/linux/using-cloud-init
- Virtual Network service tags — https://learn.microsoft.com/azure/virtual-network/service-tags-overview
- Azure Firewall FQDN tags — https://learn.microsoft.com/azure/firewall/fqdn-tags
- Azure Load Balancer overview — https://learn.microsoft.com/azure/load-balancer/load-balancer-overview
- Bicep linter: `protect-commandtoexecute-secrets` — https://learn.microsoft.com/azure/azure-resource-manager/bicep/linter-rule-protect-commandtoexecute-secrets

### Microsoft Learn — Managed identities, Key Vault, GitHub OIDC

- User-assigned managed identities — https://learn.microsoft.com/entra/identity/managed-identities-azure-resources/overview
- Azure Instance Metadata Service (IMDS) — https://learn.microsoft.com/azure/virtual-machines/instance-metadata-service
- IMDS token endpoint for managed identities — https://learn.microsoft.com/entra/identity/managed-identities-azure-resources/how-to-use-vm-token
- Key Vault REST: Get Secret — https://learn.microsoft.com/rest/api/keyvault/secrets/get-secret/get-secret
- Key Vault RBAC roles — https://learn.microsoft.com/azure/key-vault/general/rbac-guide
- GitHub Actions → Azure via OIDC — https://learn.microsoft.com/azure/azure-resource-manager/bicep/deploy-github-actions
- Entra federated credentials for GitHub — https://learn.microsoft.com/entra/workload-id/workload-identity-federation-create-trust?pivots=identity-wif-apps-methods-azp#github-actions

### GitHub docs

- Self-hosted runners — https://docs.github.com/actions/hosting-your-own-runners/managing-self-hosted-runners/adding-self-hosted-runners
- Runner registration token API — https://docs.github.com/rest/actions/self-hosted-runners#create-a-registration-token-for-a-repository
- `azure/login@v2` — https://github.com/Azure/login
- `azure/arm-deploy@v2` — https://github.com/Azure/arm-deploy
- Fine-grained personal access tokens — https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens

### Dynatrace — canonical 2026 documentation

**OneAgent**
- **Azure VM extension (authoritative)** — https://docs.dynatrace.com/docs/ingest-from/microsoft-azure-services/azure-integrations/azure-vm
- Access tokens + `InstallerDownload` scope — https://docs.dynatrace.com/docs/manage/identity-access-management/access-tokens-and-oauth-clients/access-tokens
- OneAgent monitoring modes (`--set-monitoring-mode=...`) — https://docs.dynatrace.com/docs/platform/oneagent/monitoring-modes/enable-monitoring-modes
- `oneagentctl` reference — https://docs.dynatrace.com/docs/shortlink/oneagentctl
- OneAgent CLI install flags — https://docs.dynatrace.com/docs/setup-and-configuration/dynatrace-oneagent/oneagent-configuration-via-command-line-interface
- OneAgent platform & capability support matrix (OS, ARM64) — https://docs.dynatrace.com/docs/ingest-from/technology-support/oneagent-platform-and-capability-support-matrix
- Container platform limitations & security (Docker socket, root mode) — https://docs.dynatrace.com/docs/observe/infrastructure-observability/container-platform-monitoring/container-platform-limitations-and-security
- Azure Native Dynatrace Service (complementary, not a replacement) — https://docs.dynatrace.com/docs/ingest-from/microsoft-azure-services/azure-platform/azure-native-integration

**ActiveGate**
- ActiveGate overview — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate
- Install Environment ActiveGate on Linux — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/installation/linux/linux-install-an-environment-activegate
- Customize installation (install flags: `--set-network-zone`, `--set-group`, `--ca-certificate-file`, etc.) — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/installation/linux/linux-customize-installation-for-activegate
- Default paths, service names, users — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/installation/linux/linux-default-settings
- Hardware / OS / sizing requirements — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/installation/linux/linux-activegate-hardware-and-system-requirements
- Supported connectivity schemes (ports 9999 inbound / 443 outbound) — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/supported-connectivity-schemes-for-activegates
- `custom.properties` configuration — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/configuration/configure-activegate
- Reverse proxy & LB guidance (why NOT to put an LB between OneAgent and AG) — https://docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/configuration/set-up-reverse-proxy-for-activegate
- Deployment API: download ActiveGate installer — https://docs.dynatrace.com/docs/discover-dynatrace/references/dynatrace-api/environment-api/deployment/activegate/download-activegate-latest
- Auto-update configuration API — https://docs.dynatrace.com/docs/discover-dynatrace/references/dynatrace-api/environment-api/activegates/auto-update-config
- Uninstall ActiveGate — https://docs.dynatrace.com/docs/setup-and-configuration/dynatrace-activegate/operation/uninstall-activegate

**Network zones (OneAgent ↔ ActiveGate routing)**
- OneAgent connectivity via network zones — https://docs.dynatrace.com/docs/manage/network-zones/oneagent-connectivity

### Retired Dynatrace URLs (return HTTP 404 as of 2026-04-22 — do not use)

- `docs.dynatrace.com/docs/shortlink/oneagent-azure`
- `docs.dynatrace.com/docs/shortlink/oneagent-azure-vm-extension`
- `docs.dynatrace.com/docs/shortlink/supported-operating-systems`
- `docs.dynatrace.com/docs/shortlink/docker-monitoring`
- `docs.dynatrace.com/docs/shortlink/linux-set-host-group`
- `docs.dynatrace.com/docs/ingest-from/technology-support/cloud-platforms/microsoft-azure/deployment/*`
- `docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/get-started/activegate-overview` — 404; content inlined on the ActiveGate landing page
- `docs.dynatrace.com/docs/ingest-from/dynatrace-activegate/get-started/system-requirements` — 404; use the Linux hardware-requirements page instead
- `docs.dynatrace.com/docs/setup-and-configuration/dynatrace-activegate/planning/hardware-and-os-requirements` — 404; path moved under `ingest-from/`

Content from the retired URLs has been consolidated under `microsoft-azure-services/azure-integrations/azure-vm` (OneAgent) and `ingest-from/dynatrace-activegate/*` (ActiveGate).
