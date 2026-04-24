using '../main.bicep'

// nonprod — production-sized for pre-prod validation.

param vmName = 'vm-dockerapp-np-eus-01'
param tags = {
  environment: 'nonprod'
  workload: 'docker-app'
  owner: 'platform-team'
  managedBy: 'bicep'
}

param vmSize = 'Standard_D2s_v5'
param availabilityZone = '1'

param osType = 'Linux'
param osImagePublisher = 'Canonical'
param osImageOffer = 'ubuntu-24_04-lts'
param osImageSku = 'server'
param osImageVersion = 'latest'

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
param dataDisks = [
  {
    name: 'data01'
    sizeGB: 64
    storageAccountType: 'Premium_LRS'
    caching: 'ReadWrite'
    lun: 0
  }
]

param createVirtualNetwork = false
param virtualNetworkName = 'vnet-hub-np-eus'
param virtualNetworkAddressPrefix = '10.22.0.0/16'
param subnetName = 'snet-app'
param subnetAddressPrefix = '10.22.1.0/24'

param createPublicIp = false
param enableAcceleratedNetworking = true

param createNetworkSecurityGroup = true
param allowedManagementSourceAddressPrefix = 'VirtualNetwork'
param extraNsgRules = []

param securityType = 'TrustedLaunch'
param enableSecureBoot = true
param enableVtpm = true

param identityType = 'SystemAssigned'
param userAssignedIdentityIds = []

param enableBootDiagnostics = true
param customData = ''
