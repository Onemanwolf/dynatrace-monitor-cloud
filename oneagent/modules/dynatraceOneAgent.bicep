metadata description = 'Installs the Dynatrace OneAgent VM extension on an existing Azure VM.'

@description('Name of the existing VM to attach the OneAgent extension to.')
param vmName string

@description('OS of the target VM. Selects the OneAgent extension type.')
@allowed([
  'Linux'
  'Windows'
])
param osType string

@description('Azure region. Must match the target VM.')
param location string = resourceGroup().location

@description('Dynatrace environment ID (e.g. "abc12345" for SaaS, full URL segment for Managed).')
param dynatraceTenantId string

@description('OneAgent server URL. Two valid shapes: (a) leave blank to let OneAgent resolve direct-to-SaaS from tenantId; (b) route through an ActiveGate via https://<activegate-fqdn>:9999/e/<env-id>/api (v1.3 corrected form — the legacy /communication path is deprecated).')
param dynatraceServerUrl string = ''

@description('Dynatrace PaaS / InstallerDownload-scoped token. Source from Key Vault via .bicepparam getSecret().')
@secure()
param dynatracePaasToken string

@description('Host group to assign. Drives management zones, maintenance windows, and update scheduling in Dynatrace.')
param hostGroup string = ''

@description('Network zone for routing to the nearest ActiveGate. Leave empty if not using network zones.')
param networkZone string = ''

@description('Install OneAgent in infrastructure-only mode (no code-level / PurePath). Set false for full-stack Docker monitoring.')
param infraOnly bool = false

@description('Extra OneAgent installer arguments, space-separated. Merged with monitoring-mode/networkZone flags. Example: "--set-host-tag=tier-web --set-host-property=team=payments".')
param extraInstallerArguments string = ''

@description('Tags to apply to the extension resource.')
param tags object = {}

var extensionTypeByOs = {
  Linux: 'oneAgentLinux'
  Windows: 'oneAgentWindows'
}

var monitoringModeArg = infraOnly ? '--set-monitoring-mode=infra-only' : '--set-monitoring-mode=fullstack'
var networkZoneArg = empty(networkZone) ? '' : '--set-network-zone=${networkZone}'
var installerArguments = trim('${monitoringModeArg} ${networkZoneArg} ${extraInstallerArguments}')

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' existing = {
  name: vmName
}

resource oneAgent 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: vm
  name: 'DynatraceOneAgent'
  location: location
  tags: tags
  properties: {
    publisher: 'dynatrace.ruxit'
    type: extensionTypeByOs[osType]
    typeHandlerVersion: '2.0'
    autoUpgradeMinorVersion: true
    settings: {
      tenantId: dynatraceTenantId
      server: empty(dynatraceServerUrl) ? null : dynatraceServerUrl
      hostGroup: empty(hostGroup) ? null : hostGroup
      installerArguments: installerArguments
    }
    protectedSettings: {
      token: dynatracePaasToken
    }
  }
}

output extensionId string = oneAgent.id
output extensionName string = oneAgent.name
output provisioningState string = oneAgent.properties.provisioningState
