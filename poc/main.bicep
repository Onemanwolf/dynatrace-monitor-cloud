metadata description = 'POC single-RG deployment: VNet + 2 NSGs + 3 subnets + ActiveGate VM (UAMI + cloud-init) + workload VM + OneAgent extension. Deploys into an existing resource group.'

targetScope = 'resourceGroup'

@description('Azure region. Defaults to the RG location.')
param location string = resourceGroup().location

@description('Dynatrace environment ID, e.g. abc12345.')
param dynatraceEnvironmentId string

@description('Dynatrace API host. Default works for SaaS classic and Grail.')
param dynatraceApiHost string = 'live.dynatrace.com'

@description('Key Vault name (already exists, holds the PaaS token secret).')
param keyVaultName string

@description('Secret name in Key Vault for the PaaS token.')
param paasTokenSecretName string = 'dynatrace-paas-token'

@description('UAMI resource ID (already exists, has Key Vault Secrets User on the secret).')
param managedIdentityResourceId string

@description('UAMI client ID (for IMDS query in cloud-init).')
param managedIdentityClientId string

@description('PaaS token value, fetched at deploy time via az.getSecret() in .bicepparam.')
@secure()
param paasToken string

@description('SSH public key for VM admin, fetched via az.getSecret() in .bicepparam.')
@secure()
param adminSshPublicKey string

@description('Name of the test workload VM.')
param workloadVmName string = 'vm-workload-test-01'

@description('Network zone label. Set identically on OneAgent install for routing.')
param networkZone string = 'azure-${location}-poc'

@description('ActiveGate group label.')
param activeGateGroup string = 'poc-${location}'

@description('Host group label for workload VMs.')
param hostGroup string = 'poc-workloads'

@description('OneAgent extension monitoring mode.')
@allowed([
  'fullstack'
  'infra-only'
])
param monitoringMode string = 'fullstack'

@description('OneAgent VM extension typeHandlerVersion (2-digit only).')
param oneAgentExtensionVersion string = '2.0'

// ============================================================
// Network: one VNet, three subnets, two NSGs
// ============================================================

resource nsgActiveGate 'Microsoft.Network/networkSecurityGroups@2024-03-01' = {
  name: 'nsg-activegate'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowOneAgentInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '10.10.30.0/24'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '9999'
        }
      }
      {
        name: 'AllowSshFromJumpbox'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '10.10.1.0/28'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '22'
        }
      }
      {
        name: 'DenyAllInbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

resource nsgWorkload 'Microsoft.Network/networkSecurityGroups@2024-03-01' = {
  name: 'nsg-workload'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowSshFromJumpbox'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '10.10.1.0/28'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '22'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-03-01' = {
  name: 'vnet-dt-poc'
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.10.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-jumpbox'
        properties: {
          addressPrefix: '10.10.1.0/28'
        }
      }
      {
        name: 'snet-activegate'
        properties: {
          addressPrefix: '10.10.10.0/27'
          networkSecurityGroup: {
            id: nsgActiveGate.id
          }
          serviceEndpoints: [
            {
              service: 'Microsoft.KeyVault'
            }
          ]
        }
      }
      {
        name: 'snet-workload'
        properties: {
          addressPrefix: '10.10.30.0/24'
          networkSecurityGroup: {
            id: nsgWorkload.id
          }
        }
      }
    ]
  }
}

// ============================================================
// ActiveGate VM — single instance, UAMI attached, cloud-init from activegate/scripts/
// The install script fetches the PaaS token from Key Vault via IMDS at boot.
// ============================================================

var rawAgScript = loadTextContent('../activegate/scripts/install-activegate.sh')

// The activegate install script uses different sentinel tokens than the spec's
// hypothetical scripts/install-activegate.sh. Map POC variables onto those sentinels:
//   __API_BASE_URL__         <-  https://<env-id>.<api-host>
//   __KEY_VAULT_NAME__       <-  keyVaultName
//   __PAAS_TOKEN_SECRET_NAME__ <- paasTokenSecretName
//   __UAMI_CLIENT_ID__       <-  managedIdentityClientId
//   __NETWORK_ZONE__         <-  networkZone
//   __GROUP__                <-  activeGateGroup
//   __ARCH__                 <-  amd64
var agApiBaseUrl = 'https://${dynatraceEnvironmentId}.${dynatraceApiHost}'

var agScript = replace(
  replace(
    replace(
      replace(
        replace(
          replace(
            replace(rawAgScript, '__API_BASE_URL__', agApiBaseUrl),
            '__KEY_VAULT_NAME__', keyVaultName),
          '__PAAS_TOKEN_SECRET_NAME__', paasTokenSecretName),
        '__UAMI_CLIENT_ID__', managedIdentityClientId),
      '__NETWORK_ZONE__', networkZone),
    '__GROUP__', activeGateGroup),
  '__ARCH__', 'amd64')

resource agNic 'Microsoft.Network/networkInterfaces@2024-03-01' = {
  name: 'nic-activegate-poc'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: '${vnet.id}/subnets/snet-activegate'
          }
        }
      }
    ]
  }
}

resource agVm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: 'vm-activegate-poc'
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${managedIdentityResourceId}': {}
    }
  }
  properties: {
    hardwareProfile: {
      vmSize: 'Standard_D2s_v5'
    }
    osProfile: {
      computerName: 'vm-activegate-poc'
      adminUsername: 'azureuser'
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/azureuser/.ssh/authorized_keys'
              keyData: adminSshPublicKey
            }
          ]
        }
      }
      customData: base64(agScript)
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
        diskSizeGB: 64
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: agNic.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

// ============================================================
// Test workload VM with OneAgent VM extension
// ============================================================

resource workloadNic 'Microsoft.Network/networkInterfaces@2024-03-01' = {
  name: 'nic-${workloadVmName}'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: '${vnet.id}/subnets/snet-workload'
          }
        }
      }
    ]
  }
}

resource workloadVm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: workloadVmName
  location: location
  properties: {
    hardwareProfile: {
      vmSize: 'Standard_B2s'
    }
    osProfile: {
      computerName: workloadVmName
      adminUsername: 'azureuser'
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/azureuser/.ssh/authorized_keys'
              keyData: adminSshPublicKey
            }
          ]
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
        diskSizeGB: 30
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: workloadNic.id
        }
      ]
    }
  }
}

// OneAgent VM extension — points server at the AG's private IP using v1.3 /e/<env-id>/api form.
resource oneAgent 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: workloadVm
  name: 'oneAgentLinux'
  location: location
  properties: {
    publisher: 'dynatrace.ruxit'
    type: 'oneAgentLinux'
    typeHandlerVersion: oneAgentExtensionVersion
    autoUpgradeMinorVersion: true
    settings: {
      tenantId: dynatraceEnvironmentId
      server: 'https://${agNic.properties.ipConfigurations[0].properties.privateIPAddress}:9999/e/${dynatraceEnvironmentId}/api'
      enableLogAnalytics: 'yes'
      hostGroup: hostGroup
      installerArguments: '--set-monitoring-mode=${monitoringMode} --set-network-zone=${networkZone}'
    }
    protectedSettings: {
      token: paasToken
    }
  }
}

// ============================================================
// Outputs
// ============================================================

output activeGatePrivateIp string = agNic.properties.ipConfigurations[0].properties.privateIPAddress
output activeGateServerUrl string = 'https://${agNic.properties.ipConfigurations[0].properties.privateIPAddress}:9999/e/${dynatraceEnvironmentId}/api'
output workloadVmPrivateIp string = workloadNic.properties.ipConfigurations[0].properties.privateIPAddress
