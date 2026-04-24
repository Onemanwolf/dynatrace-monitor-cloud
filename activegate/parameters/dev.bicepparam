using '../main.bicep'

// dev — single AG, burstable SKU. Attaches to the dev hub VNet.

param instanceCount = 1
param baseName = 'vm-ag-dev-eus'
param vmSize = 'Standard_B2ms'
param availabilityZones = []

param tags = {
  environment: 'dev'
  workload: 'observability'
  component: 'dynatrace-activegate'
  owner: 'platform-team'
  managedBy: 'bicep'
}

param osImagePublisher = 'Canonical'
param osImageOffer = 'ubuntu-24_04-lts'
param osImageSku = 'server'
param osImageVersion = 'latest'
param architecture = 'amd64'

param adminUsername = 'azureuser'
param authenticationType = 'sshPublicKey'
param adminPasswordOrKey = az.getSecret(
  '00000000-0000-0000-0000-000000000000',
  'rg-observability-shared',
  'kv-observability-shared',
  'vm-admin-ssh-pubkey'
)

param osDiskType = 'StandardSSD_LRS'
param osDiskSizeGB = 32

param createVirtualNetwork = false
param virtualNetworkName = 'vnet-hub-dev-eus'
param virtualNetworkResourceGroup = resourceGroup().name
param subnetName = 'snet-activegate'
param subnetAddressPrefix = '10.21.2.0/24'
param createSubnet = true

param createNetworkSecurityGroup = true
param allowedManagementSourceAddressPrefix = 'VirtualNetwork'
param allowedOneAgentSourceAddressPrefix = 'VirtualNetwork'

param securityType = 'TrustedLaunch'

param dynatraceTenantId = 'abc12345'
param dynatraceApiBaseUrl = ''
param networkZone = 'azure-dev-eus'
param group = 'azure-dev'

param keyVaultName = 'kv-observability-shared'
param keyVaultResourceGroup = 'rg-observability-shared'
param paasTokenSecretName = 'dynatrace-paas-token'

param createUserAssignedIdentity = true
param userAssignedIdentityName = 'id-vm-ag-dev-eus-kv-reader'
param grantKeyVaultAccess = true
