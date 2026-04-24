using '../main.bicep'

// nonprod — pre-production mirror. Same sizing/shape as prod but relaxed guardrails.

param vmName = 'vm-dockerapp-np-eus-01'
param osType = 'Linux'
param dynatraceTenantId = 'abc12345'

// Point at the nonprod ActiveGate (v1.3 URL form — /e/<env-id>/api, not /communication):
//   'https://ag-np-eus.dynatrace.internal:9999/e/abc12345/api'
// Leave blank for direct-to-SaaS when ActiveGates aren't deployed yet.
param dynatraceServerUrl = ''

param hostGroup = 'docker-app-np'
param networkZone = 'azure-np-eus'
param infraOnly = false
param extraInstallerArguments = '--set-host-tag=env=nonprod --set-host-tag=app=docker'

param tags = {
  environment: 'nonprod'
  workload: 'observability'
  owner: 'platform-team'
  managedBy: 'bicep'
}

param dynatracePaasToken = az.getSecret(
  '00000000-0000-0000-0000-000000000000',
  'rg-observability-shared',
  'kv-observability-shared',
  'dynatrace-paas-token'
)
