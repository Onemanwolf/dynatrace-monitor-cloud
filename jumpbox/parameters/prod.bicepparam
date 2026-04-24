using '../main.bicep'

// prod — creates the prod hub VNet. Public IP with SSH restricted to operator CIDR.

param vmName = 'vm-jumpbox-prod-hub'
param vmSize = 'Standard_D2s_v5'
param availabilityZone = '1'

param tags = {
  environment: 'prod'
  component: 'jumpbox'
  role: 'github-actions-runner'
  owner: 'platform-team'
  managedBy: 'bicep'
  dataClassification: 'confidential'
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
param virtualNetworkName = 'vnet-hub-prod-eus'
param virtualNetworkAddressPrefix = '10.20.0.0/16'
param subnetName = 'snet-jumpbox'
param subnetAddressPrefix = '10.20.0.0/27'

param createPublicIp = true
param publicIpSku = 'Standard'
param publicIpAllocationMethod = 'Static'

param createNetworkSecurityGroup = true

// REQUIRED: set to your operator/VPN CIDR — prod SSH from VNet only is safer
// if you use Azure Bastion; change to your office CIDR if direct SSH is needed.
param allowedManagementSourceAddressPrefix = 'VirtualNetwork'

param securityType = 'TrustedLaunch'

param githubOrg = 'your-org'
param githubRepo = 'DynatraceOneAgentBicep'
param runnerName = 'jumpbox-prod-eus-01'
param runnerLabels = 'self-hosted,linux,azure-hub,prod'
param runnerVersion = '2.321.0'
param runnerRegistrationToken = az.getSecret(
  '00000000-0000-0000-0000-000000000000',
  'rg-observability-shared',
  'kv-observability-shared',
  'github-runner-registration-token'
)
