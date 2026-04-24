using '../main.bicep'

// nonprod — single AG in a single AZ, production-sized.

param instanceCount = 1
param baseName = 'vm-ag-np-eus'
param vmSize = 'Standard_D2s_v5'
param availabilityZones = [ '1' ]

param tags = {
  environment: 'nonprod'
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

param osDiskType = 'Premium_LRS'
param osDiskSizeGB = 64

param createVirtualNetwork = false
param virtualNetworkName = 'vnet-hub-np-eus'
param virtualNetworkResourceGroup = resourceGroup().name
param subnetName = 'snet-activegate'
param subnetAddressPrefix = '10.22.2.0/24'
param createSubnet = true

param createNetworkSecurityGroup = true
param allowedManagementSourceAddressPrefix = 'VirtualNetwork'
param allowedOneAgentSourceAddressPrefix = 'VirtualNetwork'

param securityType = 'TrustedLaunch'

param dynatraceTenantId = 'abc12345'
param dynatraceApiBaseUrl = ''
param networkZone = 'azure-np-eus'
param group = 'azure-np'

param keyVaultName = 'kv-observability-shared'
param keyVaultResourceGroup = 'rg-observability-shared'
param paasTokenSecretName = 'dynatrace-paas-token'

param createUserAssignedIdentity = true
param userAssignedIdentityName = 'id-vm-ag-np-eus-kv-reader'
param grantKeyVaultAccess = true
