metadata description = 'Installs Dynatrace ActiveGate on an existing Linux VM via Azure Custom Script Extension. Token is fetched at boot from Key Vault via the VM\'s User-Assigned Managed Identity — never embedded in the extension payload.'

@description('Name of the existing VM to install ActiveGate on. The VM must already have the referenced UAMI attached.')
param vmName string

@description('Azure region. Must match the VM.')
param location string = resourceGroup().location

@description('Tags applied to the extension resource.')
param tags object = {}

@description('Dynatrace environment ID (e.g. "abc12345" for SaaS).')
param dynatraceTenantId string

@description('Base URL of the Dynatrace environment API. Defaults to SaaS "https://{tenantId}.live.dynatrace.com". Override for Managed or sovereign clouds.')
param dynatraceApiBaseUrl string = ''

@description('Name of the Key Vault holding the PaaS token.')
param keyVaultName string

@description('Secret name holding the PaaS / InstallerDownload token.')
param paasTokenSecretName string = 'dynatrace-paas-token'

@description('Client ID (not resource ID) of the User-Assigned Managed Identity attached to the VM. The UAMI must have Key Vault Secrets User on the secret.')
param userAssignedIdentityClientId string

@description('Network zone assigned to this ActiveGate. OneAgents with a matching --set-network-zone route to it.')
param networkZone string = ''

@description('ActiveGate group name. Optional grouping label in the Dynatrace UI.')
param group string = ''

@description('Installer architecture.')
@allowed([
  'amd64'
  'arm64'
])
param architecture string = 'amd64'

@description('Bump to force the Custom Script Extension to re-run (e.g. to retry after a transient install failure).')
param forceUpdateTag string = '1'

var apiBaseUrl = empty(dynatraceApiBaseUrl) ? 'https://${dynatraceTenantId}.live.dynatrace.com' : dynatraceApiBaseUrl

var scriptTemplate = loadTextContent('../scripts/install-activegate.sh')
var script = replace(
  replace(
    replace(
      replace(
        replace(
          replace(
            replace(scriptTemplate, '__API_BASE_URL__', apiBaseUrl),
            '__KEY_VAULT_NAME__', keyVaultName),
          '__PAAS_TOKEN_SECRET_NAME__', paasTokenSecretName),
        '__UAMI_CLIENT_ID__', userAssignedIdentityClientId),
      '__NETWORK_ZONE__', networkZone),
    '__GROUP__', group),
  '__ARCH__', architecture)

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' existing = {
  name: vmName
}

resource activeGateInstall 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: vm
  name: 'InstallActiveGate'
  location: location
  tags: tags
  properties: {
    publisher: 'Microsoft.Azure.Extensions'
    type: 'CustomScript'
    typeHandlerVersion: '2.1'
    autoUpgradeMinorVersion: true
    forceUpdateTag: forceUpdateTag
    protectedSettings: {
      script: base64(script)
    }
  }
}

output extensionId string = activeGateInstall.id
output provisioningState string = activeGateInstall.properties.provisioningState
