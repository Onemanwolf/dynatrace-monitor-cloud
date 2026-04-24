metadata description = 'VNet + subnet + NSG + optional public IP. Can create a new VNet or bind to an existing one.'

@description('Base name used to derive network resource names (vnet/subnet/nsg/pip).')
param baseName string

@description('Azure region.')
param location string = resourceGroup().location

@description('Tags applied to all network resources.')
param tags object = {}

@description('Create a new VNet (true) or bind to an existing one (false).')
param createVirtualNetwork bool = true

@description('Name of the VNet to create or reference.')
param virtualNetworkName string

@description('Resource group holding the existing VNet. Ignored when createVirtualNetwork = true.')
param virtualNetworkResourceGroup string = resourceGroup().name

@description('Address space when creating a new VNet. Ignored for existing VNets.')
param virtualNetworkAddressPrefix string = '10.20.0.0/16'

@description('Subnet name to create or reference.')
param subnetName string

@description('Subnet CIDR when creating a new subnet. Ignored for existing subnets.')
param subnetAddressPrefix string = '10.20.1.0/24'

@description('When createVirtualNetwork=false, create the subnet inside the existing VNet. Requires the existing VNet to live in the same resource group as this deployment.')
param createSubnet bool = false

@description('Create a public IP for the NIC (true) or keep the VM private (false).')
param createPublicIp bool = false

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

@description('Availability zone for the public IP. Leave empty for zone-redundant/no-zone.')
@allowed([
  ''
  '1'
  '2'
  '3'
])
param publicIpZone string = ''

@description('Create and attach an NSG to the subnet.')
param createNetworkSecurityGroup bool = true

@description('CIDR or Azure service tag allowed to reach the VM management port (22/3389). Defaults to VirtualNetwork — no public access.')
param allowedManagementSourceAddressPrefix string = 'VirtualNetwork'

@description('OS type — decides whether NSG opens 22 (Linux) or 3389 (Windows).')
@allowed([
  'Linux'
  'Windows'
])
param osType string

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

@description('Additional NSG rules appended to the default management-port rule.')
param extraNsgRules nsgRuleType[] = []

var managementPort = osType == 'Linux' ? '22' : '3389'
var managementRuleName = osType == 'Linux' ? 'Allow-SSH' : 'Allow-RDP'

var defaultRules = [
  {
    name: managementRuleName
    priority: 1000
    direction: 'Inbound'
    access: 'Allow'
    protocol: 'Tcp'
    sourceAddressPrefix: allowedManagementSourceAddressPrefix
    sourcePortRange: '*'
    destinationAddressPrefix: '*'
    destinationPortRange: managementPort
  }
]

var allRules = concat(defaultRules, extraNsgRules)

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-03-01' = if (createNetworkSecurityGroup) {
  name: 'nsg-${baseName}'
  location: location
  tags: tags
  properties: {
    securityRules: [
      for rule in allRules: {
        name: rule.name
        properties: {
          priority: rule.priority
          direction: rule.direction
          access: rule.access
          protocol: rule.protocol
          sourceAddressPrefix: rule.sourceAddressPrefix
          sourcePortRange: rule.sourcePortRange
          destinationAddressPrefix: rule.destinationAddressPrefix
          destinationPortRange: rule.destinationPortRange
        }
      }
    ]
  }
}

resource newVnet 'Microsoft.Network/virtualNetworks@2024-03-01' = if (createVirtualNetwork) {
  name: virtualNetworkName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        virtualNetworkAddressPrefix
      ]
    }
    subnets: [
      {
        name: subnetName
        properties: {
          addressPrefix: subnetAddressPrefix
          networkSecurityGroup: createNetworkSecurityGroup ? { id: nsg.id } : null
        }
      }
    ]
  }
}

resource existingVnet 'Microsoft.Network/virtualNetworks@2024-03-01' existing = if (!createVirtualNetwork) {
  name: virtualNetworkName
  scope: resourceGroup(virtualNetworkResourceGroup)
}

resource newSubnetInExistingVnet 'Microsoft.Network/virtualNetworks/subnets@2024-03-01' = if (!createVirtualNetwork && createSubnet) {
  name: subnetName
  parent: existingVnet
  properties: {
    addressPrefix: subnetAddressPrefix
    networkSecurityGroup: createNetworkSecurityGroup ? { id: nsg.id } : null
  }
}

resource existingSubnet 'Microsoft.Network/virtualNetworks/subnets@2024-03-01' existing = if (!createVirtualNetwork && !createSubnet) {
  name: subnetName
  parent: existingVnet
}

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-03-01' = if (createPublicIp) {
  name: 'pip-${baseName}'
  location: location
  tags: tags
  sku: {
    name: publicIpSku
  }
  zones: empty(publicIpZone) ? null : [ publicIpZone ]
  properties: {
    publicIPAllocationMethod: publicIpAllocationMethod
  }
}

output subnetId string = createVirtualNetwork
  ? '${newVnet.id}/subnets/${subnetName}'
  : (createSubnet ? newSubnetInExistingVnet.id : existingSubnet.id)

output publicIpId string = createPublicIp ? publicIp.id : ''
output nsgId string = createNetworkSecurityGroup ? nsg.id : ''
