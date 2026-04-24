metadata description = 'Grants Key Vault Secrets User on a single secret to a principal. Deploy at the resource group that owns the Key Vault.'

targetScope = 'resourceGroup'

@description('Name of the Key Vault in this resource group.')
param keyVaultName string

@description('Name of the secret to scope the role assignment to.')
param secretName string

@description('Object / principal ID of the identity receiving Key Vault Secrets User.')
param principalId string

@description('Principal type. ServicePrincipal covers Managed Identities and Entra app registrations.')
@allowed([
  'ServicePrincipal'
  'User'
  'Group'
])
param principalType string = 'ServicePrincipal'

var keyVaultSecretsUserRoleId = '4633458b-17de-408a-b874-0445c86b69e6'

resource kv 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

resource secret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' existing = {
  parent: kv
  name: secretName
}

resource roleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(secret.id, principalId, keyVaultSecretsUserRoleId)
  scope: secret
  properties: {
    principalId: principalId
    principalType: principalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', keyVaultSecretsUserRoleId)
  }
}

output roleAssignmentId string = roleAssignment.id
