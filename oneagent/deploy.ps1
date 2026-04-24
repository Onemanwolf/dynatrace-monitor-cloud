[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SubscriptionId,

    [Parameter(Mandatory = $true)]
    [string]$ResourceGroupName,

    [Parameter(Mandatory = $true)]
    [ValidateSet('dev', 'nonprod', 'prod')]
    [string]$Environment,

    [Parameter(Mandatory = $false)]
    [string]$Location = 'eastus',

    [Parameter(Mandatory = $false)]
    [string]$TemplateFile = (Join-Path $PSScriptRoot 'main.bicep'),

    [Parameter(Mandatory = $false)]
    [string]$ParameterFile,

    [Parameter(Mandatory = $false)]
    [switch]$SkipWhatIf,

    [Parameter(Mandatory = $false)]
    [switch]$CreateResourceGroup
)

$ErrorActionPreference = 'Stop'

if (-not $ParameterFile) {
    $ParameterFile = Join-Path $PSScriptRoot "parameters/$Environment.bicepparam"
}
if (-not (Test-Path $ParameterFile)) {
    throw "Parameter file not found: $ParameterFile"
}

function Assert-Command {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' not found in PATH."
    }
}

Assert-Command 'az'

Write-Host "==> Setting subscription: $SubscriptionId"
az account set --subscription $SubscriptionId | Out-Null

if ($CreateResourceGroup) {
    Write-Host "==> Ensuring resource group '$ResourceGroupName' in '$Location'"
    az group create --name $ResourceGroupName --location $Location --output none
}
else {
    $rg = az group show --name $ResourceGroupName --output json 2>$null
    if (-not $rg) {
        throw "Resource group '$ResourceGroupName' not found. Re-run with -CreateResourceGroup to create it."
    }
}

$deploymentName = "dynatrace-oneagent-$Environment-$(Get-Date -Format 'yyyyMMddHHmmss')"

if (-not $SkipWhatIf) {
    Write-Host "==> Running what-if preview (env=$Environment)"
    az deployment group what-if `
        --resource-group $ResourceGroupName `
        --template-file $TemplateFile `
        --parameters $ParameterFile

    $confirm = Read-Host "Proceed with deployment to '$Environment'? (y/N)"
    if ($confirm -notmatch '^[Yy]$') {
        Write-Host "Aborted by user."
        exit 0
    }
}

Write-Host "==> Deploying: $deploymentName"
az deployment group create `
    --name $deploymentName `
    --resource-group $ResourceGroupName `
    --template-file $TemplateFile `
    --parameters $ParameterFile `
    --output json | Out-Null

Write-Host "==> Reading outputs"
$outputs = az deployment group show `
    --name $deploymentName `
    --resource-group $ResourceGroupName `
    --query properties.outputs `
    --output json | ConvertFrom-Json

Write-Host ""
Write-Host "Deployment complete."
Write-Host "  Extension ID       : $($outputs.oneAgentExtensionId.value)"
Write-Host "  Provisioning state : $($outputs.oneAgentProvisioningState.value)"
