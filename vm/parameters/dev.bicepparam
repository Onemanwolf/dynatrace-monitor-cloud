using '../main.bicep'

// dev — burstable SKU, single-AZ, small disks. Attaches to the dev hub VNet
// (which jumpbox Phase 0 dev creates) by adding snet-app to it.

param vmName = 'vm-dockerapp-dev-eus-01'
param tags = {
  environment: 'dev'
  workload: 'docker-app'
  owner: 'platform-team'
  managedBy: 'bicep'
}

param vmSize = 'Standard_B2s'
param availabilityZone = ''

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

param osDiskType = 'StandardSSD_LRS'
param osDiskSizeGB = 32
param dataDisks = []

// Attach to hub VNet created by Phase 0 (jumpbox dev). Adds snet-app subnet.
param createVirtualNetwork = false
param virtualNetworkName = 'vnet-hub-dev-eus'
param virtualNetworkAddressPrefix = '10.21.0.0/16'
param subnetName = 'snet-app'
param subnetAddressPrefix = '10.21.1.0/24'

param createPublicIp = false
param enableAcceleratedNetworking = false  // B-series doesn't support it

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
