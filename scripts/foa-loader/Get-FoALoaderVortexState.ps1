[CmdletBinding()]
param([Parameter(Mandatory=$true)][string] $DeploymentRoot, [switch] $AsJson)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')
$state = [FoALoader.Integration.VortexDeployment]::Inspect($DeploymentRoot)
if ($AsJson) { $state | ConvertTo-Json -Depth 10 }
else { [FoALoader.Integration.VortexDeployment]::Report($state) }
