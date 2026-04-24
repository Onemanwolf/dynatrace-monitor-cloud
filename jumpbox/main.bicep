metadata description = 'Phase 0 (optional): jump box VM in the hub VNet — doubles as GitHub Actions self-hosted runner with network line-of-sight to private subnets. Creates the hub VNet that subsequent phases reuse.'

targetScope = 'resourceGroup'

@description('Jump box VM name.')
@minLength(3)
@maxLength(64)
param vmName string = 'vm-jumpbox-hub'

@description('Azure region.')
param location string = resourceGroup().location

@description('Tag set applied to every resource.')
param tags object = {
  component: 'jumpbox'
  role: 'github-actions-runner'
  managedBy: 'bicep'
}

@description('VM size.')
param vmSize string = 'Standard_D2s_v5'

@description('Availability zone.')
@allowed([
  ''
  '1'
  '2'
  '3'
])
param availabilityZone string = ''

// ---- OS ----

param osImagePublisher string = 'Canonical'
param osImageOffer string = 'ubuntu-24_04-lts'
param osImageSku string = 'server'
param osImageVersion string = 'latest'

// ---- Auth ----

@description('Admin username.')
param adminUsername string

@description('Authentication type.')
@allowed([
  'password'
  'sshPublicKey'
])
param authenticationType string = 'sshPublicKey'

@description('Admin password or SSH public key. Source from Key Vault via .bicepparam.')
@secure()
param adminPasswordOrKey string

// ---- Networking ----

@description('Create the hub VNet (true, Phase 0 default) or attach to existing (false).')
param createVirtualNetwork bool = true

@description('Hub VNet name.')
param virtualNetworkName string = 'vnet-hub-eastus'

@description('Resource group holding the existing VNet. Ignored when createVirtualNetwork=true.')
param virtualNetworkResourceGroup string = resourceGroup().name

@description('Address space for the hub VNet.')
param virtualNetworkAddressPrefix string = '10.20.0.0/16'

@description('Jumpbox subnet name.')
param subnetName string = 'snet-jumpbox'

@description('Jumpbox subnet CIDR.')
param subnetAddressPrefix string = '10.20.0.0/27'

@description('When attaching to an existing VNet, create the subnet. Only works when the VNet is in this resource group.')
param createSubnet bool = false

@description('Create a public IP so operators can SSH in and the runner can reach github.com. Set false if using Bastion + NAT.')
param createPublicIp bool = true

@description('Public IP SKU.')
@allowed([
  'Basic'
  'Standard'
])
param publicIpSku string = 'Standard'

@description('Public IP allocation method.')
@allowed([
  'Dynamic'
  'Static'
])
param publicIpAllocationMethod string = 'Static'

@description('Create and attach an NSG to the subnet.')
param createNetworkSecurityGroup bool = true

@description('CIDR allowed to reach SSH (22). Defaults to VirtualNetwork — set to your office/VPN CIDR if createPublicIp=true.')
param allowedManagementSourceAddressPrefix string = 'VirtualNetwork'

// ---- Security ----

@description('VM security type.')
@allowed([
  'Standard'
  'TrustedLaunch'
])
param securityType string = 'TrustedLaunch'

// ---- GitHub Actions runner ----

@description('GitHub organization or user (for URL construction).')
param githubOrg string

@description('GitHub repository name.')
param githubRepo string

@description('Runner display name in the GitHub UI.')
param runnerName string = 'jumpbox-${uniqueString(resourceGroup().id)}'

@description('Comma-separated runner labels.')
param runnerLabels string = 'self-hosted,linux,azure-hub'

@description('GitHub Actions runner release version.')
param runnerVersion string = '2.321.0'

@description('Short-lived GitHub Actions runner registration token. Generate just before deploy — expires in 1 hour. Store in Key Vault and reference via az.getSecret().')
@secure()
param runnerRegistrationToken string

var githubUrl = 'https://github.com/${githubOrg}/${githubRepo}'

// ---- Network (creates or binds the hub VNet + jumpbox subnet) ----

module network '../vm/modules/network.bicep' = {
  name: 'net-${vmName}'
  params: {
    baseName: vmName
    location: location
    tags: tags
    createVirtualNetwork: createVirtualNetwork
    virtualNetworkName: virtualNetworkName
    virtualNetworkResourceGroup: virtualNetworkResourceGroup
    virtualNetworkAddressPrefix: virtualNetworkAddressPrefix
    subnetName: subnetName
    subnetAddressPrefix: subnetAddressPrefix
    createSubnet: createSubnet
    createPublicIp: createPublicIp
    publicIpSku: publicIpSku
    publicIpAllocationMethod: publicIpAllocationMethod
    publicIpZone: availabilityZone
    createNetworkSecurityGroup: createNetworkSecurityGroup
    allowedManagementSourceAddressPrefix: allowedManagementSourceAddressPrefix
    osType: 'Linux'
    extraNsgRules: []
  }
}

// ---- VM ----

module jumpboxVm '../vm/modules/virtualMachine.bicep' = {
  name: 'vm-${vmName}'
  params: {
    vmName: vmName
    location: location
    tags: tags
    vmSize: vmSize
    availabilityZone: availabilityZone
    osType: 'Linux'
    osImagePublisher: osImagePublisher
    osImageOffer: osImageOffer
    osImageSku: osImageSku
    osImageVersion: osImageVersion
    subnetId: network.outputs.subnetId
    publicIpId: network.outputs.publicIpId
    enableAcceleratedNetworking: true
    adminUsername: adminUsername
    authenticationType: authenticationType
    adminPasswordOrKey: adminPasswordOrKey
    osDiskType: 'Premium_LRS'
    osDiskSizeGB: 64
    dataDisks: []
    securityType: securityType
    enableSecureBoot: true
    enableVtpm: true
    identityType: 'SystemAssigned'
    userAssignedIdentityIds: []
    enableBootDiagnostics: true
    customData: ''
  }
}

// ---- Register GitHub Actions runner via CSE ----

module runner 'modules/runnerInstall.bicep' = {
  name: 'runner-${vmName}'
  params: {
    vmName: vmName
    location: location
    tags: tags
    githubUrl: githubUrl
    runnerRegistrationToken: runnerRegistrationToken
    runnerName: runnerName
    runnerLabels: runnerLabels
    runnerVersion: runnerVersion
  }
  dependsOn: [
    jumpboxVm
  ]
}

// ---- Outputs ----

output vmName string = jumpboxVm.outputs.vmName
output vmId string = jumpboxVm.outputs.vmId
output runnerName string = runnerName
output runnerLabels string = runnerLabels
output virtualNetworkName string = virtualNetworkName
output subnetId string = network.outputs.subnetId
