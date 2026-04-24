metadata description = 'Installs a GitHub Actions self-hosted runner on an existing Linux VM via Azure Custom Script Extension. Also installs Azure CLI + Bicep for workflow use.'

@description('Name of the existing VM.')
param vmName string

@description('Azure region.')
param location string = resourceGroup().location

@description('Tags applied to the extension resource.')
param tags object = {}

@description('GitHub repository URL to register the runner at (e.g. https://github.com/org/repo).')
param githubUrl string

@description('Short-lived registration token. Generate just before deploy via: gh api -X POST repos/<org>/<repo>/actions/runners/registration-token --jq .token — token expires in 1 hour.')
@secure()
param runnerRegistrationToken string

@description('Runner display name shown in the GitHub UI.')
param runnerName string

@description('Comma-separated runner labels used by workflow runs-on selectors.')
param runnerLabels string = 'self-hosted,linux,azure-hub'

@description('GitHub Actions runner release version.')
param runnerVersion string = '2.321.0'

@description('Bump to force the Custom Script Extension to re-run (re-registers the runner).')
param forceUpdateTag string = '1'

var scriptTemplate = loadTextContent('../scripts/install-runner.sh')
var script = replace(
  replace(
    replace(
      replace(
        replace(scriptTemplate, '__GITHUB_URL__', githubUrl),
        '__RUNNER_REG_TOKEN__', runnerRegistrationToken),
      '__RUNNER_NAME__', runnerName),
    '__RUNNER_LABELS__', runnerLabels),
  '__RUNNER_VERSION__', runnerVersion)

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' existing = {
  name: vmName
}

resource runnerExtension 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: vm
  name: 'InstallGitHubRunner'
  location: location
  tags: tags
  properties: {
    publisher: 'Microsoft.Azure.Extensions'
    type: 'CustomScript'
    typeHandlerVersion: '2.1'
    autoUpgradeMinorVersion: true
    forceUpdateTag: forceUpdateTag
    protectedSettings: {
      script: base64(script)
    }
  }
}

output extensionId string = runnerExtension.id
output provisioningState string = runnerExtension.properties.provisioningState
