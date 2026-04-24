metadata description = 'Phase 3: deploys Dynatrace OneAgent to an existing VM in the target resource group.'

targetScope = 'resourceGroup'

@description('Name of the existing VM in this resource group to instrument.')
param vmName string

@description('OS of the target VM.')
@allowed([
  'Linux'
  'Windows'
])
param osType string = 'Linux'

@description('Azure region for the extension resource. Defaults to the resource group location.')
param location string = resourceGroup().location

@description('Dynatrace environment ID.')
param dynatraceTenantId string

@description('Dynatrace server URL. Blank = direct-to-SaaS (resolved from tenantId). For ActiveGate routing use https://<ag-fqdn>:9999/e/<env-id>/api.')
param dynatraceServerUrl string = ''

@description('Dynatrace PaaS / InstallerDownload token. Must be sourced from Key Vault via .bicepparam getSecret().')
@secure()
param dynatracePaasToken string

@description('Host group assignment.')
param hostGroup string = ''

@description('Network zone for ActiveGate routing.')
param networkZone string = ''

@description('Install in infrastructure-only mode. Keep false for full-stack Docker monitoring.')
param infraOnly bool = false

@description('Extra OneAgent installer arguments.')
param extraInstallerArguments string = ''

@description('Standard tag set applied to all deployed resources.')
param tags object = {
  workload: 'observability'
  managedBy: 'bicep'
}

module oneAgent 'modules/dynatraceOneAgent.bicep' = {
  name: 'deploy-dynatrace-oneagent-${vmName}'
  params: {
    vmName: vmName
    osType: osType
    location: location
    dynatraceTenantId: dynatraceTenantId
    dynatraceServerUrl: dynatraceServerUrl
    dynatracePaasToken: dynatracePaasToken
    hostGroup: hostGroup
    networkZone: networkZone
    infraOnly: infraOnly
    extraInstallerArguments: extraInstallerArguments
    tags: tags
  }
}

output oneAgentExtensionId string = oneAgent.outputs.extensionId
output oneAgentProvisioningState string = oneAgent.outputs.provisioningState
