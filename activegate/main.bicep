metadata description = 'Deploys N Dynatrace ActiveGate VMs on Azure. PaaS token is fetched at boot from Key Vault via a User-Assigned Managed Identity — never embedded in the deployment payload. No load balancer — OneAgents discover and fail over across AGs via network zone.'

targetScope = 'resourceGroup'

// ---- Sizing / count ----

@description('Number of ActiveGate VMs. Dynatrace recommends ≥2 per network zone for HA.')
@minValue(1)
@maxValue(10)
param instanceCount int = 2

@description('Base name for the AG VMs. Instances get -01, -02, … suffixes.')
@minLength(3)
@maxLength(60)
param baseName string

@description('Azure region.')
param location string = resourceGroup().location

@description('Tag set applied to every AG resource.')
param tags object = {
  workload: 'observability'
  component: 'dynatrace-activegate'
  managedBy: 'bicep'
}

@description('VM SKU: Standard_D2s_v5 (~800 hosts), Standard_D4s_v5 (~1800), Standard_D8s_v5 (~2500).')
param vmSize string = 'Standard_D2s_v5'

@description('Availability zones to spread instances across. Pass [] to skip zone pinning.')
param availabilityZones string[] = [
  '1'
  '2'
  '3'
]

// ---- OS ----

@description('Image publisher.')
param osImagePublisher string = 'Canonical'

@description('Image offer.')
param osImageOffer string = 'ubuntu-24_04-lts'

@description('Image SKU.')
param osImageSku string = 'server'

@description('Image version.')
param osImageVersion string = 'latest'

@description('Installer architecture. Use arm64 for Ampere SKUs.')
@allowed([
  'amd64'
  'arm64'
])
param architecture string = 'amd64'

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

// ---- Disks ----

@description('OS disk storage type.')
@allowed([
  'Standard_LRS'
  'StandardSSD_LRS'
  'Premium_LRS'
  'Premium_ZRS'
  'StandardSSD_ZRS'
])
param osDiskType string = 'Premium_LRS'

@description('OS disk size in GB.')
param osDiskSizeGB int = 64

// ---- Networking ----

@description('Create a new VNet (true) or attach to an existing one (false).')
param createVirtualNetwork bool = false

@description('VNet name to create or reference.')
param virtualNetworkName string

@description('Resource group holding the existing VNet.')
param virtualNetworkResourceGroup string = resourceGroup().name

@description('Address space for new VNet.')
param virtualNetworkAddressPrefix string = '10.20.0.0/16'

@description('Subnet name for the ActiveGates.')
param subnetName string = 'snet-activegate'

@description('Subnet CIDR.')
param subnetAddressPrefix string = '10.20.2.0/24'

@description('When attaching to an existing VNet, create the subnet (true) or reference it (false). Only works when the existing VNet is in this resource group.')
param createSubnet bool = true

@description('Create and attach an NSG to the subnet.')
param createNetworkSecurityGroup bool = true

@description('Source prefix allowed to reach SSH. Default VirtualNetwork — no public access.')
param allowedManagementSourceAddressPrefix string = 'VirtualNetwork'

@description('Source prefix allowed to reach ActiveGate on TCP 9999.')
param allowedOneAgentSourceAddressPrefix string = 'VirtualNetwork'

// ---- Security ----

@description('VM security type.')
@allowed([
  'Standard'
  'TrustedLaunch'
])
param securityType string = 'TrustedLaunch'

// ---- Dynatrace ----

@description('Dynatrace environment ID.')
param dynatraceTenantId string

@description('Dynatrace environment API base URL. Leave blank for SaaS.')
param dynatraceApiBaseUrl string = ''

@description('Network zone for these AGs. OneAgents installed with the same --set-network-zone discover and route to them.')
param networkZone string = ''

@description('ActiveGate group name.')
param group string = ''

// ---- Key Vault / UAMI ----

@description('Key Vault name holding the PaaS token secret.')
param keyVaultName string

@description('Resource group holding the Key Vault.')
param keyVaultResourceGroup string = resourceGroup().name

@description('Secret name inside the Key Vault.')
param paasTokenSecretName string = 'dynatrace-paas-token'

@description('Create a new User-Assigned Managed Identity for the AGs (true) or attach an existing one (false).')
param createUserAssignedIdentity bool = true

@description('Name of the User-Assigned Managed Identity to create or reference.')
param userAssignedIdentityName string = 'id-${baseName}-kv-reader'

@description('Resource group of the existing UAMI. Ignored when createUserAssignedIdentity=true.')
param userAssignedIdentityResourceGroup string = resourceGroup().name

@description('Grant the UAMI Key Vault Secrets User on the PaaS token secret. Set false if you granted it out-of-band.')
param grantKeyVaultAccess bool = true

// ---- Derived ----

var vmNames = [for i in range(0, instanceCount): '${baseName}-${padLeft(string(i + 1), 2, '0')}']
var zonesProvided = length(availabilityZones) > 0

var extraNsgRules = [
  {
    name: 'Allow-ActiveGate-9999'
    priority: 1100
    direction: 'Inbound'
    access: 'Allow'
    protocol: 'Tcp'
    sourceAddressPrefix: allowedOneAgentSourceAddressPrefix
    sourcePortRange: '*'
    destinationAddressPrefix: '*'
    destinationPortRange: '9999'
  }
]

// ---- UAMI ----

resource uamiNew 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = if (createUserAssignedIdentity) {
  name: userAssignedIdentityName
  location: location
  tags: tags
}

resource uamiExisting 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = if (!createUserAssignedIdentity) {
  name: userAssignedIdentityName
  scope: resourceGroup(userAssignedIdentityResourceGroup)
}

var uamiId = createUserAssignedIdentity ? uamiNew.id : uamiExisting.id
var uamiPrincipalId = createUserAssignedIdentity ? uamiNew.properties.principalId : uamiExisting.properties.principalId
var uamiClientId = createUserAssignedIdentity ? uamiNew.properties.clientId : uamiExisting.properties.clientId

// ---- Grant UAMI access to the KV secret (cross-RG module) ----

module kvRoleAssignment 'modules/kvSecretRoleAssignment.bicep' = if (grantKeyVaultAccess) {
  name: 'grant-kv-${baseName}'
  scope: resourceGroup(keyVaultResourceGroup)
  params: {
    keyVaultName: keyVaultName
    secretName: paasTokenSecretName
    principalId: uamiPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// ---- Shared network ----

module network '../vm/modules/network.bicep' = {
  name: 'net-${baseName}'
  params: {
    baseName: baseName
    location: location
    tags: tags
    createVirtualNetwork: createVirtualNetwork
    virtualNetworkName: virtualNetworkName
    virtualNetworkResourceGroup: virtualNetworkResourceGroup
    virtualNetworkAddressPrefix: virtualNetworkAddressPrefix
    subnetName: subnetName
    subnetAddressPrefix: subnetAddressPrefix
    createSubnet: createSubnet
    createPublicIp: false
    createNetworkSecurityGroup: createNetworkSecurityGroup
    allowedManagementSourceAddressPrefix: allowedManagementSourceAddressPrefix
    osType: 'Linux'
    extraNsgRules: extraNsgRules
  }
}

// ---- AG VMs ----

module activeGateVm '../vm/modules/virtualMachine.bicep' = [for i in range(0, instanceCount): {
  name: 'ag-vm-${i}'
  params: {
    vmName: vmNames[i]
    location: location
    tags: tags
    vmSize: vmSize
    availabilityZone: zonesProvided ? availabilityZones[i % length(availabilityZones)] : ''
    osType: 'Linux'
    osImagePublisher: osImagePublisher
    osImageOffer: osImageOffer
    osImageSku: osImageSku
    osImageVersion: osImageVersion
    subnetId: network.outputs.subnetId
    publicIpId: ''
    enableAcceleratedNetworking: true
    adminUsername: adminUsername
    authenticationType: authenticationType
    adminPasswordOrKey: adminPasswordOrKey
    osDiskType: osDiskType
    osDiskSizeGB: osDiskSizeGB
    dataDisks: []
    securityType: securityType
    enableSecureBoot: true
    enableVtpm: true
    identityType: 'UserAssigned'
    userAssignedIdentityIds: [
      uamiId
    ]
    enableBootDiagnostics: true
    customData: ''
  }
}]

// ---- Install ActiveGate ----

module activeGateInstall 'modules/activeGateInstall.bicep' = [for i in range(0, instanceCount): {
  name: 'ag-install-${i}'
  params: {
    vmName: vmNames[i]
    location: location
    tags: tags
    dynatraceTenantId: dynatraceTenantId
    dynatraceApiBaseUrl: dynatraceApiBaseUrl
    keyVaultName: keyVaultName
    paasTokenSecretName: paasTokenSecretName
    userAssignedIdentityClientId: uamiClientId
    networkZone: networkZone
    group: group
    architecture: architecture
  }
  dependsOn: [
    activeGateVm[i]
    kvRoleAssignment
  ]
}]

// ---- Outputs ----

output activeGateVmNames array = [for i in range(0, instanceCount): activeGateVm[i].outputs.vmName]
output activeGateNicIds array = [for i in range(0, instanceCount): activeGateVm[i].outputs.nicId]
output subnetId string = network.outputs.subnetId
output userAssignedIdentityId string = uamiId
output userAssignedIdentityClientId string = uamiClientId
output networkZone string = networkZone
