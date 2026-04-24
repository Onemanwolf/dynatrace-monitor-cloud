using '../main.bicep'

// prod — gated by environment reviewers in GitHub. AG-routed by default.

param vmName = 'vm-dockerapp-prod-eus-01'
param osType = 'Linux'
param dynatraceTenantId = 'abc12345'

// Prod MUST route through ActiveGate for single-egress control.
// v1.3 URL form: /e/<env-id>/api (NOT /communication — that path is deprecated).
param dynatraceServerUrl = 'https://ag-prod-eus.dynatrace.internal:9999/e/abc12345/api'

param hostGroup = 'docker-app-prod'
param networkZone = 'azure-prod-eus'
param infraOnly = false
param extraInstallerArguments = '--set-host-tag=env=prod --set-host-tag=app=docker'

param tags = {
  environment: 'prod'
  workload: 'observability'
  owner: 'platform-team'
  managedBy: 'bicep'
  dataClassification: 'confidential'
}

param dynatracePaasToken = az.getSecret(
  '00000000-0000-0000-0000-000000000000',
  'rg-observability-shared',
  'kv-observability-shared',
  'dynatrace-paas-token'
)
