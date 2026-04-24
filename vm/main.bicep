metadata description = 'Deploys a Linux or Windows VM with configurable size, image, disks, networking, identity, and security.'

targetScope = 'resourceGroup'

@description('Base name used across resources (VM name, NIC, NSG, PIP). Follow CAF: e.g. "vm-dockerapp-dev-eus-01".')
@minLength(3)
@maxLength(64)
param vmName string

@description('Azure region. Defaults to the resource group location.')
param location string = resourceGroup().location

@description('Standard tag set applied to every resource.')
param tags object = {
  managedBy: 'bicep'
}

// ---- Size / tier ----

@description('VM SKU. Common picks: Standard_B2s (burst/dev), Standard_D2s_v5 (general), Standard_D4as_v5 (AMD general), Standard_E8s_v5 (memory), Standard_F4s_v2 (compute).')
param vmSize string = 'Standard_D2s_v5'

@description('Availability zone (1/2/3) or empty for none.')
@allowed([
  ''
  '1'
  '2'
  '3'
])
param availabilityZone string = ''

// ---- OS / image ----

@description('OS type.')
@allowed([
  'Linux'
  'Windows'
])
param osType string = 'Linux'

@description('Image publisher.')
param osImagePublisher string = 'Canonical'

@description('Image offer.')
param osImageOffer string = 'ubuntu-24_04-lts'

@description('Image SKU.')
param osImageSku string = 'server'

@description('Image version.')
param osImageVersion string = 'latest'

// ---- Auth ----

@description('Admin username.')
param adminUsername string

@description('Auth type. Linux supports both; Windows always uses password.')
@allowed([
  'password'
  'sshPublicKey'
])
param authenticationType string = 'sshPublicKey'

@description('Password or SSH public key. Source from Key Vault via .bicepparam getSecret().')
@secure()
param adminPasswordOrKey string

// ---- Disks ----

@description('OS disk storage type.')
@allowed([
  'Standard_LRS'
  'StandardSSD_LRS'
  'Premium_LRS'
  'PremiumV2_LRS'
  'Premium_ZRS'
  'StandardSSD_ZRS'
])
param osDiskType string = 'Premium_LRS'

@description('OS disk size in GB. 0 = image default.')
param osDiskSizeGB int = 0

type dataDiskType = {
  name: string
  sizeGB: int
  storageAccountType: 'Standard_LRS' | 'StandardSSD_LRS' | 'Premium_LRS' | 'PremiumV2_LRS' | 'Premium_ZRS' | 'StandardSSD_ZRS' | 'UltraSSD_LRS'
  caching: 'None' | 'ReadOnly' | 'ReadWrite'
  lun: int
}

@description('Data disks to attach.')
param dataDisks dataDiskType[] = []

// ---- Networking ----

@description('Create a new VNet (true) or attach to an existing one (false).')
param createVirtualNetwork bool = true

@description('VNet name to create or reference.')
param virtualNetworkName string

@description('Resource group holding the existing VNet. Ignored when creating new.')
param virtualNetworkResourceGroup string = resourceGroup().name

@description('Address space for new VNet.')
param virtualNetworkAddressPrefix string = '10.20.0.0/16'

@description('Subnet name.')
param subnetName string = 'default'

@description('Subnet CIDR for new subnet.')
param subnetAddressPrefix string = '10.20.1.0/24'

@description('Attach a public IP to the VM.')
param createPublicIp bool = false

@description('Public IP SKU.')
@allowed([
  'Basic'
  'Standard'
])
param publicIpSku string = 'Standard'

@description('Public IP allocation.')
@allowed([
  'Dynamic'
  'Static'
])
param publicIpAllocationMethod string = 'Static'

@description('Enable accelerated networking (requires supported VM size).')
param enableAcceleratedNetworking bool = true

@description('Create an NSG and attach it to the subnet (only when creating a new VNet).')
param createNetworkSecurityGroup bool = true

@description('CIDR or service tag allowed to reach SSH/RDP. Default "VirtualNetwork" blocks public management access.')
param allowedManagementSourceAddressPrefix string = 'VirtualNetwork'

type nsgRuleType = {
  name: string
  priority: int
  direction: 'Inbound' | 'Outbound'
  access: 'Allow' | 'Deny'
  protocol: 'Tcp' | 'Udp' | 'Icmp' | '*'
  sourceAddressPrefix: string
  sourcePortRange: string
  destinationAddressPrefix: string
  destinationPortRange: string
}

@description('Additional NSG rules appended to the default management rule.')
param extraNsgRules nsgRuleType[] = []

// ---- Security ----

@description('VM security type.')
@allowed([
  'Standard'
  'TrustedLaunch'
  'ConfidentialVM'
])
param securityType string = 'TrustedLaunch'

@description('Enable Secure Boot.')
param enableSecureBoot bool = true

@description('Enable vTPM.')
param enableVtpm bool = true

// ---- Identity ----

@description('Managed identity type.')
@allowed([
  'None'
  'SystemAssigned'
  'UserAssigned'
  'SystemAssigned, UserAssigned'
])
param identityType string = 'SystemAssigned'

@description('User-assigned identity resource IDs (required if identityType includes UserAssigned).')
param userAssignedIdentityIds string[] = []

// ---- Misc ----

@description('Enable boot diagnostics.')
param enableBootDiagnostics bool = true

@description('Cloud-init (Linux) or unattended setup script (Windows), base64-encoded. Empty for none.')
@secure()
param customData string = ''

// ---- Modules ----

module network 'modules/network.bicep' = {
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
    createPublicIp: createPublicIp
    publicIpSku: publicIpSku
    publicIpAllocationMethod: publicIpAllocationMethod
    publicIpZone: availabilityZone
    createNetworkSecurityGroup: createNetworkSecurityGroup && createVirtualNetwork
    allowedManagementSourceAddressPrefix: allowedManagementSourceAddressPrefix
    osType: osType
    extraNsgRules: extraNsgRules
  }
}

module virtualMachine 'modules/virtualMachine.bicep' = {
  name: 'vm-${vmName}'
  params: {
    vmName: vmName
    location: location
    tags: tags
    vmSize: vmSize
    availabilityZone: availabilityZone
    osType: osType
    osImagePublisher: osImagePublisher
    osImageOffer: osImageOffer
    osImageSku: osImageSku
    osImageVersion: osImageVersion
    subnetId: network.outputs.subnetId
    publicIpId: network.outputs.publicIpId
    enableAcceleratedNetworking: enableAcceleratedNetworking
    adminUsername: adminUsername
    authenticationType: authenticationType
    adminPasswordOrKey: adminPasswordOrKey
    osDiskType: osDiskType
    osDiskSizeGB: osDiskSizeGB
    dataDisks: dataDisks
    securityType: securityType
    enableSecureBoot: enableSecureBoot
    enableVtpm: enableVtpm
    identityType: identityType
    userAssignedIdentityIds: userAssignedIdentityIds
    enableBootDiagnostics: enableBootDiagnostics
    customData: customData
  }
}

output vmId string = virtualMachine.outputs.vmId
output vmName string = virtualMachine.outputs.vmName
output nicId string = virtualMachine.outputs.nicId
output subnetId string = network.outputs.subnetId
output principalId string = virtualMachine.outputs.principalId
