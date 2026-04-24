using '../main.bicep'

// dev — most permissive defaults, small VM, verbose host tags for debugging.

param vmName = 'vm-dockerapp-dev-eus-01'
param osType = 'Linux'
param dynatraceTenantId = 'abc12345'

// server URL shapes:
//   ''                                                       -> direct-to-SaaS (resolved from tenantId)
//   'https://<ag-fqdn>:9999/e/abc12345/api'                  -> AG-routed (v1.3 form — NOT the legacy /communication path)
param dynatraceServerUrl = ''

param hostGroup = 'docker-app-dev'
param networkZone = 'azure-dev-eus'
param infraOnly = false
param extraInstallerArguments = '--set-host-tag=env=dev --set-host-tag=app=docker'

param tags = {
  environment: 'dev'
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
