metadata description = 'NIC + Virtual Machine + optional data disks. OS-agnostic — driven by osType and image reference.'

@description('VM name. Drives the NIC name and computer name.')
param vmName string

@description('Azure region.')
param location string = resourceGroup().location

@description('Tags applied to all resources.')
param tags object = {}

@description('VM size / SKU (e.g. Standard_B2s, Standard_D2s_v5, Standard_D4as_v5, Standard_E8s_v5).')
param vmSize string

@description('Availability zone. Leave empty for no zone pinning.')
@allowed([
  ''
  '1'
  '2'
  '3'
])
param availabilityZone string = ''

@description('OS type.')
@allowed([
  'Linux'
  'Windows'
])
param osType string

@description('Marketplace image publisher (e.g. Canonical, RedHat, MicrosoftWindowsServer).')
param osImagePublisher string

@description('Marketplace image offer (e.g. 0001-com-ubuntu-server-jammy, RHEL, WindowsServer).')
param osImageOffer string

@description('Marketplace image SKU (e.g. 22_04-lts-gen2, 9_4, 2022-datacenter-azure-edition).')
param osImageSku string

@description('Marketplace image version. "latest" pins to the newest published version.')
param osImageVersion string = 'latest'

@description('Resource ID of the subnet to attach the NIC to.')
param subnetId string

@description('Resource ID of a public IP to attach to the NIC. Leave empty for a private VM.')
param publicIpId string = ''

@description('Enable Accelerated Networking. VM size must support it.')
param enableAcceleratedNetworking bool = true

@description('Admin username.')
param adminUsername string

@description('Authentication type for Linux. Windows ignores this and always uses password.')
@allowed([
  'password'
  'sshPublicKey'
])
param authenticationType string = 'sshPublicKey'

@description('Admin password (Windows or Linux-password) or SSH public key (Linux-sshPublicKey).')
@secure()
param adminPasswordOrKey string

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

@description('OS disk size in GB. 0 uses the image default.')
param osDiskSizeGB int = 0

type dataDiskType = {
  name: string
  sizeGB: int
  storageAccountType: 'Standard_LRS' | 'StandardSSD_LRS' | 'Premium_LRS' | 'PremiumV2_LRS' | 'Premium_ZRS' | 'StandardSSD_ZRS' | 'UltraSSD_LRS'
  caching: 'None' | 'ReadOnly' | 'ReadWrite'
  lun: int
}

@description('Data disks to attach. Empty array for none.')
param dataDisks dataDiskType[] = []

@description('VM security type.')
@allowed([
  'Standard'
  'TrustedLaunch'
  'ConfidentialVM'
])
param securityType string = 'TrustedLaunch'

@description('Enable Secure Boot (TrustedLaunch/ConfidentialVM only).')
param enableSecureBoot bool = true

@description('Enable vTPM (TrustedLaunch/ConfidentialVM only).')
param enableVtpm bool = true

@description('Managed identity type.')
@allowed([
  'None'
  'SystemAssigned'
  'UserAssigned'
  'SystemAssigned, UserAssigned'
])
param identityType string = 'SystemAssigned'

@description('Resource IDs of user-assigned identities to attach. Required if identityType includes UserAssigned.')
param userAssignedIdentityIds string[] = []

@description('Enable boot diagnostics with a managed storage account.')
param enableBootDiagnostics bool = true

@description('Cloud-init (Linux) or unattended setup data (Windows). Base64-encoded. Leave empty for none.')
@secure()
param customData string = ''

var linuxSshConfig = {
  disablePasswordAuthentication: true
  ssh: {
    publicKeys: [
      {
        path: '/home/${adminUsername}/.ssh/authorized_keys'
        keyData: adminPasswordOrKey
      }
    ]
  }
}

var linuxConfiguration = authenticationType == 'sshPublicKey' ? linuxSshConfig : null

var identity = identityType == 'None' ? null : {
  type: identityType
  userAssignedIdentities: contains(identityType, 'UserAssigned')
    ? toObject(userAssignedIdentityIds, id => id, id => {})
    : null
}

resource nic 'Microsoft.Network/networkInterfaces@2024-03-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    enableAcceleratedNetworking: enableAcceleratedNetworking
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: union({
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: subnetId
          }
        }, empty(publicIpId) ? {} : { publicIPAddress: { id: publicIpId } })
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: vmName
  location: location
  tags: tags
  zones: empty(availabilityZone) ? null : [ availabilityZone ]
  identity: identity
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    storageProfile: {
      imageReference: {
        publisher: osImagePublisher
        offer: osImageOffer
        sku: osImageSku
        version: osImageVersion
      }
      osDisk: union({
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: osDiskType
        }
      }, osDiskSizeGB == 0 ? {} : { diskSizeGB: osDiskSizeGB })
      dataDisks: [
        for disk in dataDisks: {
          name: '${vmName}-${disk.name}'
          diskSizeGB: disk.sizeGB
          lun: disk.lun
          caching: disk.caching
          createOption: 'Empty'
          managedDisk: {
            storageAccountType: disk.storageAccountType
          }
        }
      ]
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      adminPassword: authenticationType == 'password' || osType == 'Windows' ? adminPasswordOrKey : null
      linuxConfiguration: osType == 'Linux' ? linuxConfiguration : null
      customData: empty(customData) ? null : customData
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
    securityProfile: securityType == 'Standard' ? null : {
      securityType: securityType
      uefiSettings: {
        secureBootEnabled: enableSecureBoot
        vTpmEnabled: enableVtpm
      }
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: enableBootDiagnostics
      }
    }
  }
}

output vmId string = vm.id
output vmName string = vm.name
output nicId string = nic.id
output principalId string = contains(identityType, 'SystemAssigned') ? vm.identity.principalId : ''
