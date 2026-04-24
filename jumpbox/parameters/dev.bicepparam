using '../main.bicep'

// dev — creates the dev hub VNet that later dev-phase deploys attach to.

param vmName = 'vm-jumpbox-dev-hub'
param vmSize = 'Standard_B2s'
param availabilityZone = ''

param tags = {
  environment: 'dev'
  component: 'jumpbox'
  role: 'github-actions-runner'
  owner: 'platform-team'
  managedBy: 'bicep'
}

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

param createVirtualNetwork = true
param virtualNetworkName = 'vnet-hub-dev-eus'
param virtualNetworkAddressPrefix = '10.21.0.0/16'
param subnetName = 'snet-jumpbox'
param subnetAddressPrefix = '10.21.0.0/27'

param createPublicIp = true
param publicIpSku = 'Standard'
param publicIpAllocationMethod = 'Static'

param createNetworkSecurityGroup = true
param allowedManagementSourceAddressPrefix = 'VirtualNetwork'

param securityType = 'TrustedLaunch'

param githubOrg = 'your-org'
param githubRepo = 'DynatraceOneAgentBicep'
param runnerName = 'jumpbox-dev-eus-01'
param runnerLabels = 'self-hosted,linux,azure-hub,dev'
param runnerVersion = '2.321.0'
param runnerRegistrationToken = az.getSecret(
  '00000000-0000-0000-0000-000000000000',
  'rg-observability-shared',
  'kv-observability-shared',
  'github-runner-registration-token'
)
