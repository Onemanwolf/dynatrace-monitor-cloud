using './main.bicep'

// POC single-RG deployment. One .bicepparam (no dev/nonprod/prod split).
// Run ./scripts/poc-setup.sh first — it prints the values to paste below.

// ---- Dynatrace ----
param dynatraceEnvironmentId = 'abc12345'
param dynatraceApiHost = 'live.dynatrace.com'
param paasTokenSecretName = 'dynatrace-paas-token'
param networkZone = 'azure-eastus2-poc'
param activeGateGroup = 'poc-eastus2'
param hostGroup = 'poc-workloads'
param monitoringMode = 'fullstack'

// ---- Azure (replace with values printed by poc-setup.sh) ----
param keyVaultName = 'kv-dt-poc-<random>'
param managedIdentityResourceId = '/subscriptions/<sub-id>/resourceGroups/<existing-rg>/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-activegate-kv-reader'
param managedIdentityClientId = '<UAMI_CLIENT_ID>'

// ---- Secrets resolved by ARM at deploy time (never reach the runner) ----
param paasToken = az.getSecret(
  '<sub-id>',
  '<existing-rg>',
  'kv-dt-poc-<random>',
  'dynatrace-paas-token'
)

param adminSshPublicKey = az.getSecret(
  '<sub-id>',
  '<existing-rg>',
  'kv-dt-poc-<random>',
  'admin-ssh-public-key'
)
