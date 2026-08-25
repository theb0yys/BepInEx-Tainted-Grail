[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot,
    [string] $WorkRoot
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
} else {
    $RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
}

if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
    $PackageRoot = Join-Path $RepositoryRoot 'bin\dist\win_x64'
}
$PackageRoot = (Resolve-Path -LiteralPath $PackageRoot).Path

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $RepositoryRoot 'bin\foa-loader-installer-integration'
}
$WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)

$binRoot = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin'))
$binPrefix = $binRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "WorkRoot must stay under the repository bin directory. WorkRoot: $WorkRoot"
}

$deploymentHealthPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderDeployment.ps1'
$diagnosticsPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoAMonoLoaderDiagnostics.ps1'
$installerWrapperPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoAMonoLoaderInstaller.ps1'
$pluginInventoryPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderPlugins.ps1'
$duplicateResolverPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Resolve-FoAMonoLoaderDuplicatePlugins.ps1'
$quarantineManagerPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Manage-FoAMonoLoaderPluginQuarantine.ps1'
$logDiagnosticsPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderLogDiagnostics.ps1'
$supportBundlePath = Join-Path $RepositoryRoot 'scripts\foa-loader\New-FoAMonoLoaderSupportBundle.ps1'
$contractPath = Join-Path $RepositoryRoot 'scripts\foa-loader\FoALoader.vortex.contract.json'
$installerLogRelativePath = 'FoALoader\logs\installer\FoALoader.installer.log'
if (-not (Test-Path -LiteralPath $deploymentHealthPath -PathType Leaf)) {
    throw "Deployment health script is missing: $deploymentHealthPath"
}
if (-not (Test-Path -LiteralPath $diagnosticsPath -PathType Leaf)) {
    throw "Full diagnostics script is missing: $diagnosticsPath"
}
if (-not (Test-Path -LiteralPath $installerWrapperPath -PathType Leaf)) {
    throw "Installer wrapper is missing: $installerWrapperPath"
}
if (-not (Test-Path -LiteralPath $pluginInventoryPath -PathType Leaf)) {
    throw "Plugin inventory script is missing: $pluginInventoryPath"
}
if (-not (Test-Path -LiteralPath $duplicateResolverPath -PathType Leaf)) {
    throw "Duplicate plugin resolver script is missing: $duplicateResolverPath"
}
if (-not (Test-Path -LiteralPath $quarantineManagerPath -PathType Leaf)) {
    throw "Plugin quarantine manager script is missing: $quarantineManagerPath"
}
if (-not (Test-Path -LiteralPath $logDiagnosticsPath -PathType Leaf)) {
    throw "Log diagnostics script is missing: $logDiagnosticsPath"
}
if (-not (Test-Path -LiteralPath $supportBundlePath -PathType Leaf)) {
    throw "Support bundle script is missing: $supportBundlePath"
}
if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
    throw "Vortex contract is missing: $contractPath"
}

$failures = New-Object System.Collections.Generic.List[string]
$passedCases = New-Object System.Collections.Generic.List[string]

function Add-Failure {
    param([string] $Message)
    $failures.Add($Message)
}

function Assert-True {
    param(
        [bool] $Condition,
        [string] $Message
    )

    if (-not $Condition) {
        Add-Failure $Message
    }
}

function Reset-CaseDeployment {
    param([string] $Name)

    $caseRoot = Join-Path $WorkRoot $Name
    if (Test-Path -LiteralPath $caseRoot) {
        Remove-Item -LiteralPath $caseRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $caseRoot -Force | Out-Null
    Get-ChildItem -LiteralPath $PackageRoot -Force | Copy-Item -Destination $caseRoot -Recurse -Force
    $caseRoot
}

function Invoke-DeploymentHealth {
    param([string] $DeploymentRoot)

    $json = & $deploymentHealthPath -DeploymentRoot $DeploymentRoot -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Invoke-InstallerWrapper {
    param(
        [string] $DeploymentRoot,
        [string] $Mode,
        [string] $SourceRoot = $PackageRoot,
        [string] $SimulateFailureAfterPath
    )

    if (-not [string]::IsNullOrWhiteSpace($SimulateFailureAfterPath)) {
        $json = & $installerWrapperPath `
            -DeploymentRoot $DeploymentRoot `
            -PackageRoot $SourceRoot `
            -Mode $Mode `
            -SimulateFailureAfterPath $SimulateFailureAfterPath `
            -AsJson `
            -NoThrow
    } else {
        $json = & $installerWrapperPath `
            -DeploymentRoot $DeploymentRoot `
            -PackageRoot $SourceRoot `
            -Mode $Mode `
            -AsJson `
            -NoThrow
    }

    $json | ConvertFrom-Json
}

function Invoke-PluginInventory {
    param([string] $DeploymentRoot)

    $json = & $pluginInventoryPath -DeploymentRoot $DeploymentRoot -WriteReport -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Invoke-DuplicateResolver {
    param(
        [string] $DeploymentRoot,
        [switch] $Apply
    )

    if ($Apply) {
        $json = & $duplicateResolverPath -DeploymentRoot $DeploymentRoot -WriteReport -Apply -AsJson -NoThrow
    } else {
        $json = & $duplicateResolverPath -DeploymentRoot $DeploymentRoot -WriteReport -AsJson -NoThrow
    }

    $json | ConvertFrom-Json
}

function Invoke-QuarantineManager {
    param(
        [string] $DeploymentRoot,
        [string] $Mode = 'List',
        [string] $QuarantinePath
    )

    if ([string]::Equals($Mode, 'Restore', [StringComparison]::OrdinalIgnoreCase)) {
        $json = & $quarantineManagerPath -DeploymentRoot $DeploymentRoot -Mode Restore -QuarantinePath $QuarantinePath -WriteReport -AsJson -NoThrow
    } else {
        $json = & $quarantineManagerPath -DeploymentRoot $DeploymentRoot -Mode List -WriteReport -AsJson -NoThrow
    }

    $json | ConvertFrom-Json
}

function Invoke-LogDiagnostics {
    param([string] $DeploymentRoot)

    $json = & $logDiagnosticsPath -DeploymentRoot $DeploymentRoot -WriteReport -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Invoke-FullDiagnostics {
    param([string] $DeploymentRoot)

    $json = & $diagnosticsPath -DeploymentRoot $DeploymentRoot -PackageRoot $PackageRoot -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Invoke-SupportBundle {
    param([string] $DeploymentRoot)

    $json = & $supportBundlePath -DeploymentRoot $DeploymentRoot -PackageRoot $PackageRoot -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Assert-Finding {
    param(
        [object] $Result,
        [string] $CaseName,
        [string] $Code,
        [string] $Stage
    )

    $match = @($Result.findings) | Where-Object {
        $_.code -eq $Code -and $_.stage -eq $Stage
    } | Select-Object -First 1

    Assert-True ($null -ne $match) "Case '$CaseName' did not report expected finding code=$Code stage=$Stage."
}

function Set-ZoneIdentifier {
    param([string] $Path)

    Set-Content -LiteralPath $Path -Stream Zone.Identifier -Value "[ZoneTransfer]`nZoneId=3"
}

function New-TestBepInPluginAssembly {
    param(
        [string] $DeploymentRoot,
        [string] $RelativePath,
        [string] $PluginGuid,
        [string] $ClassName
    )

    $outputPath = Join-Path $DeploymentRoot $RelativePath
    New-Item -ItemType Directory -Path (Split-Path -Parent $outputPath) -Force | Out-Null
    $bepInExAssembly = Join-Path $DeploymentRoot 'BepInEx\core\BepInEx.dll'
    $cecilAssembly = Join-Path $DeploymentRoot 'BepInEx\core\Mono.Cecil.dll'
    if ($null -eq [Type]::GetType('Mono.Cecil.AssemblyDefinition, Mono.Cecil', $false)) {
        Add-Type -LiteralPath $cecilAssembly
    }

    $safeClassName = $ClassName -replace '[^A-Za-z0-9_]', '_'
    $assemblyName = New-Object Mono.Cecil.AssemblyNameDefinition($safeClassName, (New-Object Version(1, 0, 0, 0)))
    $assembly = [Mono.Cecil.AssemblyDefinition]::CreateAssembly($assemblyName, $safeClassName, [Mono.Cecil.ModuleKind]::Dll)
    $bepInExDefinition = $null

    try {
        $module = $assembly.MainModule
        $typeAttributes = [Mono.Cecil.TypeAttributes] ([int] [Mono.Cecil.TypeAttributes]::Public -bor [int] [Mono.Cecil.TypeAttributes]::Class)
        $pluginType = New-Object Mono.Cecil.TypeDefinition('', $safeClassName, $typeAttributes, $module.TypeSystem.Object)
        $module.Types.Add($pluginType)

        $bepInExDefinition = [Mono.Cecil.AssemblyDefinition]::ReadAssembly($bepInExAssembly)
        $bepInPluginType = $bepInExDefinition.MainModule.Types |
            Where-Object { $_.FullName -eq 'BepInEx.BepInPlugin' } |
            Select-Object -First 1
        $bepInPluginConstructor = $bepInPluginType.Methods |
            Where-Object { $_.IsConstructor -and $_.Parameters.Count -eq 3 } |
            Select-Object -First 1

        $attribute = New-Object Mono.Cecil.CustomAttribute($module.ImportReference($bepInPluginConstructor))
        $attribute.ConstructorArguments.Add((New-Object Mono.Cecil.CustomAttributeArgument($module.TypeSystem.String, $PluginGuid)))
        $attribute.ConstructorArguments.Add((New-Object Mono.Cecil.CustomAttributeArgument($module.TypeSystem.String, $safeClassName)))
        $attribute.ConstructorArguments.Add((New-Object Mono.Cecil.CustomAttributeArgument($module.TypeSystem.String, '1.0.0')))
        $pluginType.CustomAttributes.Add($attribute)

        $assembly.Write($outputPath)
    } finally {
        if ($null -ne $bepInExDefinition) {
            $bepInExDefinition.Dispose()
        }
        $assembly.Dispose()
    }

    $outputPath
}

function Test-ZoneIdentifier {
    param([string] $Path)

    $null -ne (Get-Item -LiteralPath $Path -Stream Zone.Identifier -ErrorAction SilentlyContinue)
}

function Get-Sha256 {
    param([string] $Path)

    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Get-ZipEntries {
    param([string] $ZipPath)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        @($zip.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
    } finally {
        $zip.Dispose()
    }
}

function Get-ZipEntryText {
    param(
        [string] $ZipPath,
        [string] $EntryName
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $normalizedEntryName = $EntryName.Replace('\', '/')
        $entry = $zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $normalizedEntryName } | Select-Object -First 1
        if ($null -eq $entry) {
            return $null
        }

        $reader = New-Object System.IO.StreamReader($entry.Open())
        try {
            return $reader.ReadToEnd()
        } finally {
            $reader.Dispose()
        }
    } finally {
        $zip.Dispose()
    }
}

function Run-IntegrationCase {
    param(
        [string] $Name,
        [scriptblock] $Mutation,
        [string] $ExpectedStatus,
        [string] $ExpectedHealthState,
        [string] $ExpectedCode,
        [string] $ExpectedStage
    )

    $failureCountBefore = $failures.Count
    $caseRoot = Reset-CaseDeployment $Name
    & $Mutation $caseRoot
    $result = Invoke-DeploymentHealth $caseRoot

    Assert-True ($result.status -eq $ExpectedStatus) "Case '$Name' expected status $ExpectedStatus, got '$($result.status)'."
    Assert-True ($result.healthState -eq $ExpectedHealthState) "Case '$Name' expected healthState $ExpectedHealthState, got '$($result.healthState)'."

    if (-not [string]::IsNullOrWhiteSpace($ExpectedCode)) {
        Assert-Finding $result $Name $ExpectedCode $ExpectedStage
    }

    if ($failures.Count -eq $failureCountBefore) {
        $passedCases.Add($Name)
    }
}

if (Test-Path -LiteralPath $WorkRoot) {
    Remove-Item -LiteralPath $WorkRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null

$contract = Get-Content -LiteralPath $contractPath -Raw | ConvertFrom-Json
Assert-True ($contract.schemaVersion -eq 'foa-loader-vortex-contract-v1') 'Vortex contract schemaVersion is wrong.'
Assert-True ($contract.manifest -eq 'FoALoader.manifest.json') 'Vortex contract must name FoALoader.manifest.json.'
Assert-True (@($contract.disallowedSignals) -contains 'BepInEx-directory-presence') 'Vortex contract must disallow BepInEx directory presence as a health signal.'
Assert-True (@($contract.requiredSignals) -contains 'native-doorstop-diagnostics-enabled') 'Vortex contract must require native Doorstop diagnostics.'
Assert-True (@($contract.requiredSignals) -contains 'organized-loader-logs') 'Vortex contract must require organized loader logs.'
Assert-True (@($contract.requiredSignals) -contains 'full-diagnostics') 'Vortex contract must require full diagnostics.'
Assert-True (@($contract.requiredSignals) -contains 'diagnostics-summary-text') 'Vortex contract must require diagnostics summary text output.'
Assert-True (@($contract.requiredSignals) -contains 'plugin-inventory') 'Vortex contract must require plugin inventory.'
Assert-True (@($contract.requiredSignals) -contains 'plugin-inventory-report-files') 'Vortex contract must require plugin inventory report files.'
Assert-True (@($contract.requiredSignals) -contains 'duplicate-plugin-resolver') 'Vortex contract must require duplicate plugin resolver support.'
Assert-True (@($contract.requiredSignals) -contains 'duplicate-resolver-report-files') 'Vortex contract must require duplicate resolver report files.'
Assert-True (@($contract.requiredSignals) -contains 'duplicate-plugin-quarantine') 'Vortex contract must require duplicate plugin quarantine support.'
Assert-True (@($contract.requiredSignals) -contains 'log-diagnostic-rules') 'Vortex contract must require deterministic log diagnostic rules.'
Assert-True (@($contract.requiredSignals) -contains 'log-diagnostics-report-files') 'Vortex contract must require log diagnostics report files.'
Assert-True (@($contract.requiredSignals) -contains 'report-folder-shortcuts') 'Vortex contract must require report/support folder shortcuts.'
Assert-True (@($contract.requiredSignals) -contains 'in-app-report-viewer') 'Vortex contract must require in-app report viewer support.'
Assert-True (@($contract.requiredSignals) -contains 'top-level-health-dashboard') 'Vortex contract must require top-level health dashboard support.'
Assert-True (@($contract.requiredSignals) -contains 'ui-screenshot-regression') 'Vortex contract must require UI screenshot regression evidence.'
Assert-True (@($contract.requiredSignals) -contains 'copy-support-bundle-path') 'Vortex contract must require copy support bundle path support.'
Assert-True (@($contract.requiredSignals) -contains 'support-bundle-redaction') 'Vortex contract must require support bundle redaction.'
Assert-True (@($contract.requiredSignals) -contains 'transactional-deploy-repair') 'Vortex contract must require transactional deploy/repair.'
Assert-True (@($contract.requiredSignals) -contains 'installed-state-ownership') 'Vortex contract must require installed-state ownership.'
Assert-True (@($contract.requiredSignals) -contains 'safe-uninstall') 'Vortex contract must require safe uninstall.'
Assert-True (@($contract.healthCheck.failureStates) -contains 'NATIVE_BOOTSTRAP_REPORTED_ERROR') 'Vortex contract must expose native bootstrap errors as failure states.'
Assert-True (@($contract.healthCheck.arguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderDeployment.ps1') 'Vortex contract must invoke the deployment health script from FoALoader\scripts.'
Assert-True ($contract.installerWrapper.scriptRoot -eq 'FoALoader\scripts') 'Vortex contract must expose the packaged helper script root.'
Assert-True (@($contract.installerWrapper.checkArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1') 'Vortex contract must expose the installer wrapper from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.repairArguments) -contains 'Repair') 'Vortex contract must expose repair mode.'
Assert-True (@($contract.installerWrapper.deployArguments) -contains 'Deploy') 'Vortex contract must expose deploy mode.'
Assert-True (@($contract.installerWrapper.unblockArguments) -contains 'Unblock') 'Vortex contract must expose unblock mode.'
Assert-True (@($contract.installerWrapper.organizeLogsArguments) -contains 'OrganizeLogs') 'Vortex contract must expose organize logs mode.'
Assert-True (@($contract.installerWrapper.cleanDiagnosticsArguments) -contains 'CleanDiagnostics') 'Vortex contract must expose clean diagnostics mode.'
Assert-True (@($contract.installerWrapper.uninstallArguments) -contains 'Uninstall') 'Vortex contract must expose uninstall mode.'
Assert-True (@($contract.installerWrapper.diagnosticsArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1') 'Vortex contract must expose full diagnostics mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.pluginInventoryArguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1') 'Vortex contract must expose plugin inventory mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.pluginInventoryArguments) -contains '-WriteReport') 'Vortex contract plugin inventory mode must write report files.'
Assert-True (@($contract.installerWrapper.duplicateResolverArguments) -contains 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') 'Vortex contract must expose duplicate resolver preview mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.duplicateResolverArguments) -contains '-WriteReport') 'Vortex contract duplicate resolver preview mode must write report files.'
Assert-True (@($contract.installerWrapper.duplicateResolverApplyArguments) -contains 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') 'Vortex contract must expose duplicate resolver apply mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.duplicateResolverApplyArguments) -contains '-Apply') 'Vortex contract duplicate resolver apply mode must require the explicit Apply switch.'
Assert-True (@($contract.installerWrapper.quarantineManagerArguments) -contains 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') 'Vortex contract must expose quarantine manager list mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.quarantineManagerArguments) -contains 'List') 'Vortex contract quarantine manager list mode must be explicit.'
Assert-True (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') 'Vortex contract must expose quarantine manager restore mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains 'Restore') 'Vortex contract quarantine manager restore mode must be explicit.'
Assert-True (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains '{quarantinePath}') 'Vortex contract quarantine manager restore mode must include the selected quarantine path token.'
Assert-True (@($contract.installerWrapper.logDiagnosticsArguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1') 'Vortex contract must expose log diagnostics mode from FoALoader\scripts.'
Assert-True (@($contract.installerWrapper.logDiagnosticsArguments) -contains '-WriteReport') 'Vortex contract log diagnostics mode must write report files.'
Assert-True (@($contract.installerWrapper.supportBundleArguments) -contains 'FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1') 'Vortex contract must expose support bundle mode from FoALoader\scripts.'
Assert-True ($contract.installerWrapper.log -eq $installerLogRelativePath) 'Vortex contract must expose the nested installer log path.'
Assert-True ($contract.installerWrapper.logRoot -eq 'FoALoader\logs') 'Vortex contract must expose the organized log root.'
Assert-True ($contract.installerWrapper.reportRoot -eq 'FoALoader\reports') 'Vortex contract must expose the organized report root.'
Assert-True ($contract.installerWrapper.pluginInventoryReportRoot -eq 'FoALoader\reports\plugin-inventory') 'Vortex contract must expose the plugin inventory report root.'
Assert-True ($contract.installerWrapper.duplicateResolverReportRoot -eq 'FoALoader\reports\duplicate-resolver') 'Vortex contract must expose the duplicate resolver report root.'
Assert-True ($contract.installerWrapper.quarantineManagerReportRoot -eq 'FoALoader\reports\quarantine-manager') 'Vortex contract must expose the quarantine manager report root.'
Assert-True ($contract.installerWrapper.logDiagnosticsReportRoot -eq 'FoALoader\reports\log-diagnostics') 'Vortex contract must expose the log diagnostics report root.'
Assert-True ($contract.installerWrapper.diagnosticsReportRoot -eq 'FoALoader\reports\diagnostics') 'Vortex contract must expose the diagnostics report root.'
Assert-True ($contract.installerWrapper.diagnosticsSummary -eq 'FoALoader\reports\diagnostics\FoALoaderDiagnostics_latest.txt') 'Vortex contract must expose the diagnostics text summary path.'
Assert-True ($contract.installerWrapper.supportBundleRoot -eq 'FoALoader\support-bundles') 'Vortex contract must expose the support bundle root.'
Assert-True ($contract.installerWrapper.diagnosticArchiveRoot -eq 'FoALoader\archives\diagnostics') 'Vortex contract must expose the diagnostic archive root.'
Assert-True ($contract.installerWrapper.pluginQuarantineRoot -eq 'FoALoader\quarantine\plugins') 'Vortex contract must expose the duplicate plugin quarantine root.'
Assert-True ($contract.desktopTool.executable -eq 'FoALoader.Tools.exe') 'Vortex contract must expose the desktop repair/validation executable.'
Assert-True ($contract.desktopTool.assembly -eq 'FoALoader.Tools.dll') 'Vortex contract must expose the desktop repair/validation assembly.'
Assert-True ($contract.desktopTool.deps -eq 'FoALoader.Tools.deps.json') 'Vortex contract must expose the desktop repair/validation deps manifest.'
Assert-True ($contract.desktopTool.runtimeConfig -eq 'FoALoader.Tools.runtimeconfig.json') 'Vortex contract must expose the desktop repair/validation runtime config.'
Assert-True ($contract.desktopTool.packaging -eq 'framework-dependent-multi-file') 'Vortex contract must declare the desktop tool as framework-dependent multi-file.'
Assert-True ($contract.desktopTool.runtime -eq 'Microsoft.WindowsDesktop.App 8') 'Vortex contract must declare the installed Windows Desktop runtime 8 lane.'
Assert-True ($contract.desktopTool.signingState -eq 'unsigned-dev-build') 'Vortex contract must expose the current desktop signing state.'
Assert-True ($contract.desktopTool.tinyPaintRegression -eq '--paint-tiny-regression') 'Vortex contract must expose the tiny paint regression mode.'
Assert-True ($contract.desktopTool.reportPageNavigationRegression -eq '--report-page-navigation-regression') 'Vortex contract must expose the report-page navigation regression mode.'
Assert-True ($contract.desktopTool.startupSelfRepair -eq '--startup-self-repair') 'Vortex contract must expose the startup self-repair mode.'
Assert-True ($contract.desktopTool.crashLog -eq 'FoALoader\logs\tools\FoALoader.Tools.crash.log') 'Vortex contract must expose the desktop crash log path.'
Assert-True ($contract.desktopTool.reportQuarantineRoot -eq 'FoALoader\reports\quarantine') 'Vortex contract must expose the desktop report quarantine root.'
Assert-True (@($contract.desktopTool.modes) -contains 'OrganizeLogs') 'Vortex contract desktop tool modes must include OrganizeLogs.'
Assert-True (@($contract.desktopTool.modes) -contains 'FullDiagnostics') 'Vortex contract desktop tool modes must include FullDiagnostics.'
Assert-True (@($contract.desktopTool.modes) -contains 'PluginInventory') 'Vortex contract desktop tool modes must include PluginInventory.'
Assert-True (@($contract.desktopTool.modes) -contains 'ResolveDuplicatePlugins') 'Vortex contract desktop tool modes must include ResolveDuplicatePlugins.'
Assert-True (@($contract.desktopTool.modes) -contains 'PluginQuarantineManager') 'Vortex contract desktop tool modes must include PluginQuarantineManager.'
Assert-True (@($contract.desktopTool.modes) -contains 'LogDiagnostics') 'Vortex contract desktop tool modes must include LogDiagnostics.'
Assert-True (@($contract.desktopTool.modes) -contains 'SupportBundle') 'Vortex contract desktop tool modes must include SupportBundle.'
Assert-True (@($contract.desktopTool.modes) -contains 'OpenLogs') 'Vortex contract desktop tool modes must include OpenLogs.'
Assert-True (@($contract.desktopTool.modes) -contains 'OpenReports') 'Vortex contract desktop tool modes must include OpenReports.'
Assert-True (@($contract.desktopTool.modes) -contains 'OpenSupportBundles') 'Vortex contract desktop tool modes must include OpenSupportBundles.'
Assert-True (@($contract.desktopTool.modes) -contains 'RefreshReports') 'Vortex contract desktop tool modes must include RefreshReports.'
Assert-True (@($contract.desktopTool.modes) -contains 'ReportPageLauncher') 'Vortex contract desktop tool modes must include ReportPageLauncher.'
Assert-True (@($contract.desktopTool.modes) -contains 'ViewLatestGateEvidence') 'Vortex contract desktop tool modes must include ViewLatestGateEvidence.'
Assert-True (@($contract.desktopTool.modes) -contains 'CopySupportBundlePath') 'Vortex contract desktop tool modes must include CopySupportBundlePath.'
Assert-True (@($contract.desktopTool.modes) -contains 'HealthDashboard') 'Vortex contract desktop tool modes must include HealthDashboard.'
Assert-True (@($contract.desktopTool.modes) -contains 'RunGameLoaderCheck') 'Vortex contract desktop tool modes must include RunGameLoaderCheck.'
Assert-True (@($contract.desktopTool.modes) -contains 'CleanDiagnostics') 'Vortex contract desktop tool modes must include CleanDiagnostics.'
Assert-True (@($contract.desktopTool.modes) -contains 'PluginCompatibilitySummary') 'Vortex contract desktop tool modes must include PluginCompatibilitySummary.'
Assert-True (@($contract.desktopTool.modes) -contains 'SigningStatus') 'Vortex contract desktop tool modes must include SigningStatus.'
Assert-True ($contract.desktopTool.uiAssets.storage -eq 'embedded-resource') 'Vortex contract must state that desktop UI assets are embedded resources.'
Assert-True ($contract.desktopTool.uiAssets.assembly -eq 'FoALoader.Tools.dll') 'Vortex contract must state that desktop UI assets are embedded in the tool assembly.'
Assert-True (@($contract.requiredSignals) -contains 'scanner-friendly-desktop-packaging') 'Vortex contract must require scanner-friendly desktop packaging.'
Assert-True (@($contract.requiredSignals) -contains 'desktop-tiny-paint-regression') 'Vortex contract must require desktop tiny paint regression.'
Assert-True (@($contract.requiredSignals) -contains 'report-page-navigation-screenshot-regression') 'Vortex contract must require report-page navigation screenshot regression.'
Assert-True (@($contract.requiredSignals) -contains 'latest-gate-evidence-shortcut') 'Vortex contract must require the latest gate-evidence shortcut.'
Assert-True (@($contract.requiredSignals) -contains 'signing-readiness-report') 'Vortex contract must require signing readiness reporting.'
Assert-True (@($contract.requiredSignals) -contains 'proxy-dll-upload-checklist') 'Vortex contract must require a proxy-DLL upload checklist.'
Assert-True (@($contract.requiredSignals) -contains 'desktop-crash-log') 'Vortex contract must require desktop crash log support.'
Assert-True (@($contract.requiredSignals) -contains 'startup-self-repair') 'Vortex contract must require startup self-repair support.'
Assert-True (@($contract.requiredSignals) -contains 'report-quarantine') 'Vortex contract must require malformed report quarantine support.'
Assert-True (@($contract.requiredSignals) -contains 'run-game-loader-check') 'Vortex contract must require run-game loader check support.'
Assert-True (@($contract.requiredSignals) -contains 'clean-diagnostic-state') 'Vortex contract must require clean diagnostic state support.'
Assert-True (@($contract.requiredSignals) -contains 'plugin-compatibility-summary') 'Vortex contract must require plugin compatibility summary support.'
Assert-True (@($contract.requiredSignals) -contains 'plugin-quarantine-manager') 'Vortex contract must require plugin quarantine manager support.'
Assert-True (@($contract.requiredSignals) -contains 'plugin-quarantine-safe-restore') 'Vortex contract must require safe quarantine restore support.'
Assert-True (@($contract.requiredSignals) -contains 'quarantine-manager-report-files') 'Vortex contract must require quarantine manager report files.'
Assert-True (@($contract.requiredSignals) -contains 'duplicate-resolution-evidence-export') 'Vortex contract must require duplicate-resolution evidence export.'
Assert-True (@($contract.requiredSignals) -contains 'signed-release-readiness-tab') 'Vortex contract must require signed-release readiness tab support.'
Assert-True ($contract.signing.readinessScript -eq 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1') 'Vortex contract must expose the signing readiness script.'
Assert-True ($contract.signing.publicReleaseExpectedState -eq 'SignedRelease') 'Vortex contract must document signed public release expectations.'
Assert-True ($contract.signing.visibleReadinessTab -eq $true) 'Vortex contract must expose a visible signing readiness tab.'
Assert-True ($contract.signing.uploadChecklist -eq 'FoALoader.upload-checklist.txt') 'Vortex contract must expose the upload checklist.'

$baseline = Invoke-DeploymentHealth $PackageRoot
Assert-True ($baseline.status -eq 'PASS') "Baseline deployment health expected PASS, got '$($baseline.status)'."
Assert-True ($baseline.healthState -eq 'DEPLOYED_VERIFIED') "Baseline deployment health expected DEPLOYED_VERIFIED, got '$($baseline.healthState)'."
Assert-True (@($baseline.findings).Count -eq 0) 'Baseline deployment health must not have findings.'

$missingRoot = Join-Path $WorkRoot 'wrapper-missing-root'
$missingRootResult = Invoke-InstallerWrapper $missingRoot 'Check'
Assert-True ($missingRootResult.status -eq 'FAIL') "Wrapper Check with missing root expected FAIL, got '$($missingRootResult.status)'."
Assert-True ($missingRootResult.healthState -eq 'DEPLOYMENT_INVALID') "Wrapper Check with missing root expected DEPLOYMENT_INVALID, got '$($missingRootResult.healthState)'."
Assert-True (-not (Test-Path -LiteralPath $missingRoot)) 'Wrapper Check must not create a missing deployment root.'
Assert-True (@($missingRootResult.findings | Where-Object { $_.code -eq 'FOA-001' -and $_.stage -eq 'installer-input' }).Count -eq 1) 'Wrapper Check must report FOA-001 for a missing deployment root.'

$checkRoot = Reset-CaseDeployment 'wrapper-check'
$wrapperCheck = Invoke-InstallerWrapper $checkRoot 'Check'
Assert-True ($wrapperCheck.status -eq 'PASS') "Wrapper Check expected PASS, got '$($wrapperCheck.status)'."
Assert-True ($wrapperCheck.healthState -eq 'DEPLOYED_VERIFIED') "Wrapper Check expected DEPLOYED_VERIFIED, got '$($wrapperCheck.healthState)'."
Assert-True (Test-Path -LiteralPath (Join-Path $checkRoot $installerLogRelativePath) -PathType Leaf) 'Wrapper Check must write FoALoader\logs\installer\FoALoader.installer.log.'

$pluginCleanRoot = Reset-CaseDeployment 'plugin-inventory-clean'
$pluginClean = Invoke-PluginInventory $pluginCleanRoot
Assert-True ($pluginClean.status -eq 'PASS') "Plugin inventory clean case expected PASS, got '$($pluginClean.status)'."
Assert-True ($pluginClean.pluginState -eq 'HEALTHY') "Plugin inventory clean case expected HEALTHY, got '$($pluginClean.pluginState)'."
Assert-True ($pluginClean.pluginCount -eq 0) "Plugin inventory clean case expected 0 plugins, got '$($pluginClean.pluginCount)'."
Assert-True ($pluginClean.compatibilitySummary.missingDependency.count -eq 0) 'Plugin inventory clean case must report zero missing dependency groups.'
Assert-True ($pluginClean.compatibilitySummary.duplicatePluginId.count -eq 0) 'Plugin inventory clean case must report zero duplicate plugin ID groups.'
Assert-True ($pluginClean.compatibilitySummary.blockedFile.count -eq 0) 'Plugin inventory clean case must report zero blocked files.'
Assert-True ($pluginClean.compatibilitySummary.metadataReadFailure.count -eq 0) 'Plugin inventory clean case must report zero metadata read failures.'
Assert-True (Test-Path -LiteralPath $pluginClean.jsonReportPath -PathType Leaf) 'Plugin inventory clean case must write a JSON report file.'
Assert-True (Test-Path -LiteralPath $pluginClean.csvReportPath -PathType Leaf) 'Plugin inventory clean case must write a CSV report file.'
Assert-True (Test-Path -LiteralPath (Join-Path $pluginCleanRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_latest.json') -PathType Leaf) 'Plugin inventory clean case must maintain latest JSON report.'

$pluginZoneRoot = Reset-CaseDeployment 'plugin-inventory-zone-identifier'
$blockedPlugin = Join-Path $pluginZoneRoot 'BepInEx\plugins\Blocked.Dependency.dll'
Copy-Item -LiteralPath (Join-Path $pluginZoneRoot 'BepInEx\core\BepInEx.dll') -Destination $blockedPlugin -Force
Set-ZoneIdentifier $blockedPlugin
$pluginZone = Invoke-PluginInventory $pluginZoneRoot
Assert-True ($pluginZone.status -eq 'WARN') "Plugin inventory Zone.Identifier case expected WARN, got '$($pluginZone.status)'."
Assert-True ($pluginZone.pluginState -eq 'WARNING') "Plugin inventory Zone.Identifier case expected WARNING, got '$($pluginZone.pluginState)'."
Assert-True (@($pluginZone.findings | Where-Object { $_.code -eq 'PKG-001' -and $_.stage -eq 'package-zone' }).Count -eq 1) 'Plugin inventory must report Zone.Identifier streams on plugin DLLs.'
Assert-True ($pluginZone.compatibilitySummary.blockedFile.count -eq 1) 'Plugin compatibility summary must group Zone.Identifier blocked files.'

$pluginDuplicateRoot = Reset-CaseDeployment 'plugin-inventory-duplicate-assembly'
Copy-Item -LiteralPath (Join-Path $pluginDuplicateRoot 'BepInEx\core\BepInEx.dll') -Destination (Join-Path $pluginDuplicateRoot 'BepInEx\plugins\DuplicateA.dll') -Force
Copy-Item -LiteralPath (Join-Path $pluginDuplicateRoot 'BepInEx\core\BepInEx.dll') -Destination (Join-Path $pluginDuplicateRoot 'BepInEx\plugins\DuplicateB.dll') -Force
$pluginDuplicate = Invoke-PluginInventory $pluginDuplicateRoot
Assert-True ($pluginDuplicate.status -eq 'WARN') "Plugin inventory duplicate case expected WARN, got '$($pluginDuplicate.status)'."
Assert-True (@($pluginDuplicate.findings | Where-Object { $_.code -eq 'PLG-002' -and $_.stage -eq 'plugin-duplicates' }).Count -ge 1) 'Plugin inventory must report duplicate assembly identities.'
Assert-True ($pluginDuplicate.compatibilitySummary.duplicateAssemblyName.count -ge 1) 'Plugin compatibility summary must group duplicate assembly names.'
Assert-True (@($pluginDuplicate.plugins | Where-Object { $_.metadataReader -eq 'Mono.Cecil' -and [string]::IsNullOrWhiteSpace($_.metadataError) }).Count -ge 1) 'Plugin inventory must inspect managed plugin DLLs with Mono.Cecil without metadata read failures.'

$pluginDuplicateGuidRoot = Reset-CaseDeployment 'plugin-inventory-duplicate-guid'
$duplicatePluginGuid = 'kane.tgfoa.fixture.duplicate-guid'
[void] (New-TestBepInPluginAssembly -DeploymentRoot $pluginDuplicateGuidRoot -RelativePath 'BepInEx\plugins\DuplicateGuidA.dll' -PluginGuid $duplicatePluginGuid -ClassName 'DuplicateGuidA')
[void] (New-TestBepInPluginAssembly -DeploymentRoot $pluginDuplicateGuidRoot -RelativePath 'BepInEx\plugins\DuplicateGuidB.dll' -PluginGuid $duplicatePluginGuid -ClassName 'DuplicateGuidB')
$pluginDuplicateGuid = Invoke-PluginInventory $pluginDuplicateGuidRoot
Assert-True ($pluginDuplicateGuid.status -eq 'WARN') "Plugin inventory duplicate GUID case expected WARN, got '$($pluginDuplicateGuid.status)'."
Assert-True (@($pluginDuplicateGuid.findings | Where-Object { $_.code -eq 'PLG-002' -and $_.stage -eq 'plugin-duplicates' -and $_.message -match [regex]::Escape($duplicatePluginGuid) }).Count -ge 1) 'Plugin inventory must report duplicate BepInPlugin GUIDs from type-level metadata.'
Assert-True ($pluginDuplicateGuid.compatibilitySummary.duplicatePluginId.count -eq 1) 'Plugin compatibility summary must group duplicate BepInPlugin GUIDs.'
Assert-True (@($pluginDuplicateGuid.plugins | Where-Object { @($_.pluginGuids) -contains $duplicatePluginGuid }).Count -eq 2) 'Plugin inventory must read type-level BepInPlugin GUID metadata from plugin classes.'
Assert-True ($pluginDuplicateGuid.compatibilitySummary.metadataReadFailure.count -eq 0) 'Plugin inventory duplicate GUID case must not create metadata read failures.'

$duplicateResolverRoot = Reset-CaseDeployment 'plugin-duplicate-resolver-guided-quarantine'
$resolverDuplicateGuid = 'kane.tgfoa.fixture.duplicate-resolver'
$resolverOlderPath = New-TestBepInPluginAssembly -DeploymentRoot $duplicateResolverRoot -RelativePath 'BepInEx\plugins\DuplicateResolverA.dll' -PluginGuid $resolverDuplicateGuid -ClassName 'DuplicateResolverA'
Start-Sleep -Milliseconds 1100
$resolverNewerPath = New-TestBepInPluginAssembly -DeploymentRoot $duplicateResolverRoot -RelativePath 'BepInEx\plugins\DuplicateResolverB.dll' -PluginGuid $resolverDuplicateGuid -ClassName 'DuplicateResolverB'
$duplicateResolverPreview = Invoke-DuplicateResolver $duplicateResolverRoot
Assert-True ($duplicateResolverPreview.status -eq 'WARN') "Duplicate resolver preview expected WARN, got '$($duplicateResolverPreview.status)'."
Assert-True ($duplicateResolverPreview.duplicateResolverState -eq 'DUPLICATES_FOUND') "Duplicate resolver preview expected DUPLICATES_FOUND, got '$($duplicateResolverPreview.duplicateResolverState)'."
Assert-True ($duplicateResolverPreview.duplicateGroupCount -eq 1) 'Duplicate resolver preview must report one duplicate GUID group.'
Assert-True ($duplicateResolverPreview.quarantineCandidateCount -eq 1) 'Duplicate resolver preview must offer one quarantine candidate.'
Assert-True (@($duplicateResolverPreview.actions | Where-Object { $_.action -eq 'would-quarantine-plugin' -and $_.moved -eq $false }).Count -eq 1) 'Duplicate resolver preview must be a dry-run with no moved files.'
Assert-True (Test-Path -LiteralPath $resolverOlderPath -PathType Leaf) 'Duplicate resolver preview must not move the older duplicate plugin.'
Assert-True (Test-Path -LiteralPath $resolverNewerPath -PathType Leaf) 'Duplicate resolver preview must not move the newer duplicate plugin.'
Assert-True (Test-Path -LiteralPath $duplicateResolverPreview.latestJsonReportPath -PathType Leaf) 'Duplicate resolver preview must maintain a latest JSON report.'
Assert-True (Test-Path -LiteralPath $duplicateResolverPreview.latestTextReportPath -PathType Leaf) 'Duplicate resolver preview must maintain a latest text report.'

$duplicateResolverApply = Invoke-DuplicateResolver $duplicateResolverRoot -Apply
Assert-True ($duplicateResolverApply.status -eq 'PASS') "Duplicate resolver apply expected PASS, got '$($duplicateResolverApply.status)'."
Assert-True ($duplicateResolverApply.duplicateResolverState -eq 'DUPLICATES_QUARANTINED') "Duplicate resolver apply expected DUPLICATES_QUARANTINED, got '$($duplicateResolverApply.duplicateResolverState)'."
Assert-True ($duplicateResolverApply.quarantineCandidateCount -eq 1) 'Duplicate resolver apply must report one quarantine candidate.'
Assert-True ($duplicateResolverApply.remainingDuplicateGroupCount -eq 0) 'Duplicate resolver apply must remove the duplicate GUID group.'
Assert-True (@($duplicateResolverApply.actions | Where-Object { $_.action -eq 'quarantined-plugin' -and $_.moved -eq $true }).Count -eq 1) 'Duplicate resolver apply must move exactly one duplicate plugin.'
$remainingResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\plugins') -Filter 'DuplicateResolver*.dll' -File)
$quarantinedResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'FoALoader\quarantine\plugins') -Filter 'DuplicateResolver*.dll' -Recurse -File -ErrorAction SilentlyContinue)
Assert-True ($remainingResolverPlugins.Count -eq 1) 'Duplicate resolver apply must leave exactly one duplicate plugin copy in BepInEx\plugins.'
Assert-True ($quarantinedResolverPlugins.Count -eq 1) 'Duplicate resolver apply must move exactly one duplicate plugin copy into FoALoader\quarantine\plugins.'
Assert-True (Test-Path -LiteralPath $duplicateResolverApply.latestJsonReportPath -PathType Leaf) 'Duplicate resolver apply must maintain a latest JSON report.'
Assert-True (Test-Path -LiteralPath $duplicateResolverApply.latestTextReportPath -PathType Leaf) 'Duplicate resolver apply must maintain a latest text report.'
$duplicateResolverAfterInventory = Invoke-PluginInventory $duplicateResolverRoot
Assert-True ($duplicateResolverAfterInventory.pluginCount -eq 1) 'Plugin inventory after duplicate resolver must see only one remaining duplicate plugin fixture.'
Assert-True ($duplicateResolverAfterInventory.compatibilitySummary.duplicatePluginId.count -eq 0) 'Plugin inventory after duplicate resolver must report zero duplicate BepInPlugin GUID groups.'

$quarantineManagerList = Invoke-QuarantineManager $duplicateResolverRoot
Assert-True ($quarantineManagerList.status -eq 'WARN') "Quarantine manager list expected WARN with one quarantined DLL, got '$($quarantineManagerList.status)'."
Assert-True ($quarantineManagerList.quarantineManagerState -eq 'QUARANTINED_PLUGINS_PRESENT') "Quarantine manager list expected QUARANTINED_PLUGINS_PRESENT, got '$($quarantineManagerList.quarantineManagerState)'."
Assert-True ($quarantineManagerList.quarantineCount -eq 1) 'Quarantine manager list must report one quarantined duplicate plugin DLL.'
Assert-True (@($quarantineManagerList.quarantinedPlugins | Where-Object { $_.canRestore -eq $true }).Count -eq 1) 'Quarantine manager must mark the duplicate resolver quarantine as safely restorable.'
Assert-True ($quarantineManagerList.duplicateResolutionEvidence.reportCount -ge 2) 'Quarantine manager must export duplicate resolver before/after report evidence.'
Assert-True (Test-Path -LiteralPath $quarantineManagerList.latestJsonReportPath -PathType Leaf) 'Quarantine manager must maintain a latest JSON report.'
Assert-True (Test-Path -LiteralPath $quarantineManagerList.latestTextReportPath -PathType Leaf) 'Quarantine manager must maintain a latest text report.'

$selectedQuarantinePath = [string] $quarantineManagerList.quarantinedPlugins[0].relativeQuarantinePath
$quarantineManagerRestore = Invoke-QuarantineManager $duplicateResolverRoot -Mode Restore -QuarantinePath $selectedQuarantinePath
Assert-True ($quarantineManagerRestore.status -eq 'PASS') "Quarantine manager restore expected PASS, got '$($quarantineManagerRestore.status)'."
Assert-True ($quarantineManagerRestore.quarantineManagerState -eq 'PLUGIN_RESTORED') "Quarantine manager restore expected PLUGIN_RESTORED, got '$($quarantineManagerRestore.quarantineManagerState)'."
Assert-True ($quarantineManagerRestore.restoredCount -eq 1) 'Quarantine manager restore must report one restored DLL.'
Assert-True ($quarantineManagerRestore.quarantineCount -eq 0) 'Quarantine manager restore must leave no quarantined duplicate fixture DLLs.'
Assert-True (@($quarantineManagerRestore.actions | Where-Object { $_.action -eq 'restored-plugin' -and $_.moved -eq $true }).Count -eq 1) 'Quarantine manager restore must report a moved restore action.'
$restoreDestinationRelative = ([string] $quarantineManagerRestore.actions[0].destination).Replace('/', '\')
$restoredTarget = Join-Path $duplicateResolverRoot $restoreDestinationRelative
Assert-True (Test-Path -LiteralPath $restoredTarget -PathType Leaf) 'Quarantine manager restore must put the selected DLL back under BepInEx\plugins.'
$restoredResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\plugins') -Filter 'DuplicateResolver*.dll' -File)
Assert-True ($restoredResolverPlugins.Count -eq 2) 'Quarantine manager restore must restore the second duplicate plugin DLL.'
$quarantineManagerAfterRestoreInventory = Invoke-PluginInventory $duplicateResolverRoot
Assert-True ($quarantineManagerAfterRestoreInventory.compatibilitySummary.duplicatePluginId.count -eq 1) 'Plugin inventory after quarantine restore must show the duplicate GUID group again.'

$quarantineEvidenceBundle = Invoke-SupportBundle $duplicateResolverRoot
Assert-True ($quarantineEvidenceBundle.bundleState -eq 'CREATED') "Quarantine evidence support bundle expected CREATED, got '$($quarantineEvidenceBundle.bundleState)'."
$quarantineEvidenceEntries = @(Get-ZipEntries $quarantineEvidenceBundle.bundlePath)
Assert-True ($quarantineEvidenceEntries -contains 'reports/quarantine-manager.json') 'Support bundle must include quarantine manager JSON.'
Assert-True ($quarantineEvidenceEntries -contains 'reports/duplicate-resolution-evidence.json') 'Support bundle must include duplicate-resolution evidence JSON.'
Assert-True (@($quarantineEvidenceEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/quarantine-manager/.+\.json$' }).Count -ge 1) 'Support bundle must collect quarantine manager JSON report files.'
Assert-True (@($quarantineEvidenceEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/duplicate-resolver/.+\.json$' }).Count -ge 1) 'Support bundle must collect duplicate resolver JSON report files.'
Assert-True (@($quarantineEvidenceEntries | Where-Object { $_ -match '\.dll$' }).Count -eq 0) 'Quarantine evidence support bundle must not include raw DLL files.'

$logDiagnosticsRoot = Reset-CaseDeployment 'log-diagnostics-runtime-errors'
New-Item -ItemType Directory -Path (Join-Path $logDiagnosticsRoot 'BepInEx') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $logDiagnosticsRoot 'BepInEx\LogOutput.log') -Value @(
    '[Message: Preloader] BepInEx 5.4.23.5',
    '[Info   :   BepInEx] Chainloader initialized',
    '[Info   :   BepInEx] 2 plugins to load',
    '[Error  :   BepInEx] MissingMethodException: Method not found: void FoA.Game.Api.Removed()',
    '[Error  :   Harmony] Failed to apply patch FoA.BadPlugin.Target'
)
$logDiagnosticsResult = Invoke-LogDiagnostics $logDiagnosticsRoot
Assert-True ($logDiagnosticsResult.status -eq 'FAIL') "Log diagnostics runtime-error case expected FAIL, got '$($logDiagnosticsResult.status)'."
Assert-True ($logDiagnosticsResult.logDiagnosticsState -eq 'LOG_ERRORS') "Log diagnostics runtime-error case expected LOG_ERRORS, got '$($logDiagnosticsResult.logDiagnosticsState)'."
Assert-True ($logDiagnosticsResult.checkpoints.chainloaderSeen -eq $true) 'Log diagnostics must detect chainloader markers.'
Assert-True ($logDiagnosticsResult.checkpoints.pluginCount -eq 2) 'Log diagnostics must parse plugin count from BepInEx log.'
Assert-True (@($logDiagnosticsResult.findings | Where-Object { $_.code -eq 'FOA-PLG-04' }).Count -ge 1) 'Log diagnostics must report MissingMethodException as FOA-PLG-04.'
Assert-True (@($logDiagnosticsResult.findings | Where-Object { $_.code -eq 'FOA-LOG-01' }).Count -ge 1) 'Log diagnostics must report Harmony patch failures as FOA-LOG-01.'
Assert-True (Test-Path -LiteralPath $logDiagnosticsResult.jsonReportPath -PathType Leaf) 'Log diagnostics must write a JSON report file.'
Assert-True (Test-Path -LiteralPath $logDiagnosticsResult.textReportPath -PathType Leaf) 'Log diagnostics must write a text summary file.'
Assert-True (Test-Path -LiteralPath (Join-Path $logDiagnosticsRoot 'FoALoader\reports\log-diagnostics\FoALoaderLogDiagnostics_latest.json') -PathType Leaf) 'Log diagnostics must maintain latest JSON report.'
Assert-True (Test-Path -LiteralPath (Join-Path $logDiagnosticsRoot 'FoALoader\reports\log-diagnostics\FoALoaderLogDiagnostics_latest.txt') -PathType Leaf) 'Log diagnostics must maintain latest text summary.'

$diagnosticsRoot = Reset-CaseDeployment 'full-diagnostics-clean'
$diagnosticsResult = Invoke-FullDiagnostics $diagnosticsRoot
Assert-True ($diagnosticsResult.status -eq 'PASS') "Full diagnostics clean case expected PASS, got '$($diagnosticsResult.status)'."
Assert-True ($diagnosticsResult.diagnosticsState -eq 'DIAGNOSTICS_READY') "Full diagnostics clean case expected DIAGNOSTICS_READY, got '$($diagnosticsResult.diagnosticsState)'."
Assert-True (Test-Path -LiteralPath $diagnosticsResult.reportPath -PathType Leaf) 'Full diagnostics must write a timestamped report file.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.latestReportPath -PathType Leaf) 'Full diagnostics must maintain a latest report file.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.summaryTextPath -PathType Leaf) 'Full diagnostics must write a timestamped text summary file.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.latestSummaryTextPath -PathType Leaf) 'Full diagnostics must maintain a latest text summary file.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.pluginJsonReportPath -PathType Leaf) 'Full diagnostics must write plugin inventory JSON report.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.pluginCsvReportPath -PathType Leaf) 'Full diagnostics must write plugin inventory CSV report.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.logDiagnosticsJsonReportPath -PathType Leaf) 'Full diagnostics must write log diagnostics JSON report.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.logDiagnosticsTextReportPath -PathType Leaf) 'Full diagnostics must write log diagnostics text report.'
Assert-True (Test-Path -LiteralPath $diagnosticsResult.supportBundlePath -PathType Leaf) 'Full diagnostics must create a support bundle zip.'
Assert-True (@($diagnosticsResult.components | Where-Object { $_.name -eq 'Deployment Health' }).Count -eq 1) 'Full diagnostics must include a deployment health component.'
Assert-True (@($diagnosticsResult.components | Where-Object { $_.name -eq 'Plugin Inventory' }).Count -eq 1) 'Full diagnostics must include a plugin inventory component.'
Assert-True (@($diagnosticsResult.components | Where-Object { $_.name -eq 'Log Diagnostics' }).Count -eq 1) 'Full diagnostics must include a log diagnostics component.'
$diagnosticsEntries = @(Get-ZipEntries $diagnosticsResult.supportBundlePath)
Assert-True (@($diagnosticsEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/diagnostics/.+\.txt$' }).Count -ge 1) 'Full diagnostics support bundle must collect a diagnostics text summary.'
Assert-True (@($diagnosticsEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.txt$' }).Count -ge 1) 'Full diagnostics support bundle must collect a log diagnostics text summary.'

$supportRoot = Reset-CaseDeployment 'support-bundle-clean'
New-Item -ItemType Directory -Path (Join-Path $supportRoot 'FoALoader\logs\installer') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $supportRoot 'FoALoader\logs\installer\redaction-test.log') -Value "path=$supportRoot user=$env:USERNAME"
$supportResult = Invoke-SupportBundle $supportRoot
Assert-True ($supportResult.status -eq 'PASS') "Support bundle clean case expected PASS, got '$($supportResult.status)'."
Assert-True ($supportResult.bundleState -eq 'CREATED') "Support bundle clean case expected CREATED, got '$($supportResult.bundleState)'."
Assert-True (Test-Path -LiteralPath $supportResult.bundlePath -PathType Leaf) 'Support bundle must write a zip artifact.'
Assert-True ($supportResult.bundlePath.StartsWith((Join-Path $supportRoot 'FoALoader\support-bundles'), [StringComparison]::OrdinalIgnoreCase)) 'Support bundle must be created under FoALoader\support-bundles.'
$supportEntries = @(Get-ZipEntries $supportResult.bundlePath)
Assert-True ($supportEntries -contains 'reports/plugin-inventory.json') 'Support bundle must include plugin inventory JSON.'
Assert-True ($supportEntries -contains 'reports/log-diagnostics.json') 'Support bundle must include log diagnostics JSON.'
Assert-True ($supportEntries -contains 'reports/deployment-health.json') 'Support bundle must include deployment health JSON.'
Assert-True ($supportEntries -contains 'reports/package-verify.json') 'Support bundle must include package verification JSON.'
Assert-True ($supportEntries -contains 'reports/quarantine-manager.json') 'Support bundle must include quarantine manager JSON.'
Assert-True ($supportEntries -contains 'reports/duplicate-resolution-evidence.json') 'Support bundle must include duplicate-resolution evidence JSON.'
Assert-True ($supportEntries -contains 'reports/file-hashes.json') 'Support bundle must include file hash evidence.'
Assert-True ($supportEntries -contains 'support-summary.json') 'Support bundle must include a support summary.'
Assert-True (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/plugin-inventory/.+\.json$' }).Count -ge 1) 'Support bundle must collect plugin inventory JSON report files.'
Assert-True (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/plugin-inventory/.+\.csv$' }).Count -ge 1) 'Support bundle must collect plugin inventory CSV report files.'
Assert-True (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.json$' }).Count -ge 1) 'Support bundle must collect log diagnostics JSON report files.'
Assert-True (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.txt$' }).Count -ge 1) 'Support bundle must collect log diagnostics text report files.'
Assert-True (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/quarantine-manager/.+\.json$' }).Count -ge 1) 'Support bundle must collect quarantine manager JSON report files.'
Assert-True (@($supportEntries | Where-Object { $_ -match '\.dll$' }).Count -eq 0) 'Support bundle must not include raw DLL files.'
$redactedLog = Get-ZipEntryText $supportResult.bundlePath 'logs/FoALoader/logs/installer/redaction-test.log'
Assert-True ($redactedLog -match '<DEPLOYMENT_ROOT>') 'Support bundle must redact deployment root paths from collected logs.'
Assert-True ($redactedLog -notmatch [regex]::Escape($supportRoot)) 'Support bundle must not retain raw deployment root paths in collected logs.'
if (-not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
    Assert-True ($redactedLog -notmatch [regex]::Escape($env:USERNAME)) 'Support bundle must redact the Windows username from collected logs.'
}

$optionalDocsRoot = Reset-CaseDeployment 'deployment-optional-release-docs'
Remove-Item -LiteralPath (Join-Path $optionalDocsRoot 'changelog.txt') -Force
$optionalDocsResult = Invoke-InstallerWrapper $optionalDocsRoot 'Check'
Assert-True ($optionalDocsResult.status -eq 'PASS') "Wrapper Check must not fail an installed deployment when changelog.txt is absent, got '$($optionalDocsResult.status)'."
Assert-True ($optionalDocsResult.healthState -eq 'DEPLOYED_VERIFIED') "Wrapper Check expected DEPLOYED_VERIFIED without changelog.txt, got '$($optionalDocsResult.healthState)'."
Assert-True (@($optionalDocsResult.findings | Where-Object { $_.path -eq 'changelog.txt' }).Count -eq 0) 'Wrapper Check must not report changelog.txt as a live deployment finding.'

Run-IntegrationCase 'missing-manifest-keeps-bepinex-folder' {
    param([string] $caseRoot)
    Remove-Item -LiteralPath (Join-Path $caseRoot 'FoALoader.manifest.json') -Force
} 'FAIL' 'DEPLOYMENT_INVALID' 'PKG-001' 'manifest'

Run-IntegrationCase 'manifest-hash-mismatch' {
    param([string] $caseRoot)
    Add-Content -LiteralPath (Join-Path $caseRoot 'winhttp.dll') -Value 'hash-mismatch' -NoNewline
} 'FAIL' 'DEPLOYMENT_INVALID' 'PKG-001' 'manifest'

$repairRoot = Reset-CaseDeployment 'wrapper-repair-hash-mismatch'
Add-Content -LiteralPath (Join-Path $repairRoot 'winhttp.dll') -Value 'hash-mismatch' -NoNewline
$repairResult = Invoke-InstallerWrapper $repairRoot 'Repair'
Assert-True ($repairResult.status -eq 'PASS') "Wrapper Repair expected PASS after copying manifest-attested files, got '$($repairResult.status)'."
Assert-True ($repairResult.healthState -eq 'DEPLOYED_VERIFIED') "Wrapper Repair expected DEPLOYED_VERIFIED, got '$($repairResult.healthState)'."
Assert-True (@($repairResult.actions | Where-Object { $_.path -eq 'winhttp.dll' -and $_.copied }).Count -eq 1) 'Wrapper Repair must copy mismatched winhttp.dll from package source.'
Assert-True (Test-Path -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf) 'Wrapper Repair must write installed-state ownership evidence.'
$repairState = Get-Content -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.installed-state.json') -Raw | ConvertFrom-Json
Assert-True ($repairState.schemaVersion -eq 'foa-loader-installed-state-v1') 'Installed-state ownership record schema must be current.'
Assert-True (@($repairState.managedFiles | Where-Object { $_.path -eq 'winhttp.dll' }).Count -eq 1) 'Installed-state ownership record must include winhttp.dll.'
Assert-True (Test-Path -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.last-transaction.json') -PathType Leaf) 'Wrapper Repair must write last transaction evidence.'

$rollbackRoot = Reset-CaseDeployment 'wrapper-transactional-rollback'
$rollbackTarget = Join-Path $rollbackRoot 'winhttp.dll'
Add-Content -LiteralPath $rollbackTarget -Value 'rollback-original' -NoNewline
$rollbackOriginalHash = Get-Sha256 $rollbackTarget
$rollbackResult = Invoke-InstallerWrapper $rollbackRoot 'Repair' -SimulateFailureAfterPath 'winhttp.dll'
Assert-True ($rollbackResult.status -eq 'FAIL') "Wrapper transactional rollback expected FAIL after simulated failure, got '$($rollbackResult.status)'."
Assert-True (@($rollbackResult.findings | Where-Object { $_.code -eq 'PKG-001' -and $_.stage -eq 'installer-transaction' }).Count -eq 1) 'Wrapper transactional rollback must report installer-transaction failure.'
Assert-True (@($rollbackResult.actions | Where-Object { $_.action -eq 'transaction-rolled-back' }).Count -eq 1) 'Wrapper transactional rollback must report rollback action.'
Assert-True ((Get-Sha256 $rollbackTarget) -eq $rollbackOriginalHash) 'Wrapper transactional rollback must restore the original destination file.'
$rollbackRecord = Get-Content -LiteralPath (Join-Path $rollbackRoot 'FoALoader\state\FoALoader.last-transaction.json') -Raw | ConvertFrom-Json
Assert-True ($rollbackRecord.status -eq 'ROLLED_BACK') 'Wrapper transactional rollback must write ROLLED_BACK transaction evidence.'

$uninstallRoot = Reset-CaseDeployment 'wrapper-safe-uninstall'
$deployForUninstall = Invoke-InstallerWrapper $uninstallRoot 'Deploy'
Assert-True ($deployForUninstall.status -eq 'PASS') "Wrapper Deploy before uninstall expected PASS, got '$($deployForUninstall.status)'."
$userPlugin = Join-Path $uninstallRoot 'BepInEx\plugins\User.Plugin.dll'
Set-Content -LiteralPath $userPlugin -Value 'user-owned-plugin'
$uninstallResult = Invoke-InstallerWrapper $uninstallRoot 'Uninstall'
Assert-True ($uninstallResult.status -eq 'PASS') "Wrapper Uninstall expected PASS, got '$($uninstallResult.status)'."
Assert-True ($uninstallResult.healthState -eq 'UNINSTALLED') "Wrapper Uninstall expected UNINSTALLED, got '$($uninstallResult.healthState)'."
Assert-True (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'winhttp.dll') -PathType Leaf)) 'Wrapper Uninstall must remove owned winhttp.dll.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'FoALoader.manifest.json') -PathType Leaf)) 'Wrapper Uninstall must remove owned FoALoader.manifest.json.'
Assert-True (Test-Path -LiteralPath $userPlugin -PathType Leaf) 'Wrapper Uninstall must preserve user plugin files.'
Assert-True (Test-Path -LiteralPath (Join-Path $uninstallRoot 'BepInEx\plugins') -PathType Container) 'Wrapper Uninstall must preserve non-empty plugin directory.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf)) 'Wrapper Uninstall must remove installed-state ownership record after use.'
Assert-True (@($uninstallResult.actions | Where-Object { $_.action -eq 'removed-owned-file' -and $_.path -eq 'winhttp.dll' }).Count -eq 1) 'Wrapper Uninstall must report owned file removal.'

$unblockRoot = Reset-CaseDeployment 'wrapper-unblock-zone-identifier'
$blockedPath = Join-Path $unblockRoot 'BepInEx\plugins\.foa-loader-keep'
Set-ZoneIdentifier $blockedPath
$zoneBefore = Invoke-DeploymentHealth $unblockRoot
Assert-True ($zoneBefore.status -eq 'WARN') "Zone.Identifier baseline expected WARN, got '$($zoneBefore.status)'."
Assert-True (@($zoneBefore.findings | Where-Object { $_.code -eq 'PKG-001' -and $_.stage -eq 'package-zone' }).Count -eq 1) 'Zone.Identifier baseline must report package-zone warning.'
$unblockResult = Invoke-InstallerWrapper $unblockRoot 'Unblock'
Assert-True ($unblockResult.status -eq 'PASS') "Wrapper Unblock expected PASS after clearing Zone.Identifier, got '$($unblockResult.status)'."
Assert-True ($unblockResult.healthState -eq 'DEPLOYED_VERIFIED') "Wrapper Unblock expected DEPLOYED_VERIFIED, got '$($unblockResult.healthState)'."
Assert-True (@($unblockResult.actions | Where-Object { $_.action -eq 'unblocked' -and $_.path -eq 'BepInEx/plugins/.foa-loader-keep' }).Count -eq 1) 'Wrapper Unblock must report the unblocked file.'
Assert-True (-not (Test-ZoneIdentifier $blockedPath)) 'Wrapper Unblock must remove Zone.Identifier.'

$repairZoneRoot = Reset-CaseDeployment 'wrapper-repair-zone-identifier'
$repairBlockedPath = Join-Path $repairZoneRoot 'BepInEx\plugins\.foa-loader-keep'
Set-ZoneIdentifier $repairBlockedPath
$repairZoneResult = Invoke-InstallerWrapper $repairZoneRoot 'Repair'
Assert-True ($repairZoneResult.status -eq 'PASS') "Wrapper Repair expected PASS after clearing Zone.Identifier, got '$($repairZoneResult.status)'."
Assert-True (@($repairZoneResult.actions | Where-Object { $_.action -eq 'unblocked' -and $_.path -eq 'BepInEx/plugins/.foa-loader-keep' }).Count -eq 1) 'Wrapper Repair must clear Zone.Identifier as part of repair.'
Assert-True (-not (Test-ZoneIdentifier $repairBlockedPath)) 'Wrapper Repair must remove Zone.Identifier.'

$organizeRoot = Reset-CaseDeployment 'wrapper-organize-logs'
Set-Content -LiteralPath (Join-Path $organizeRoot 'FoALoader.installer.log') -Value 'legacy installer log'
Set-Content -LiteralPath (Join-Path $organizeRoot 'FoALoader.bootstrap.log') -Value @(
    'severity=INFO code=FOA-BOOT-001 stage=doorstop-entry message=started',
    'severity=INFO code=FOA-BOOT-100 stage=preloader message=started',
    'severity=INFO code=FOA-BOOT-199 stage=preloader message=finished'
)
Set-Content -LiteralPath (Join-Path $organizeRoot 'doorstop_1.log') -Value "Doorstop enabled!`nInvoking method 00000000`nDone"
Set-Content -LiteralPath (Join-Path $organizeRoot 'doorstop_extra.log') -Value 'Additional Doorstop backlog log.'
Set-Content -LiteralPath (Join-Path $organizeRoot 'output_log.txt') -Value 'Doorstop output log exists.'
Set-Content -LiteralPath (Join-Path $organizeRoot 'output_log_2.txt') -Value 'Rotated Doorstop output log exists.'
$organizeResult = Invoke-InstallerWrapper $organizeRoot 'OrganizeLogs'
Assert-True ($organizeResult.status -eq 'PASS') "Wrapper OrganizeLogs expected PASS, got '$($organizeResult.status)'."
Assert-True ($organizeResult.healthState -eq 'PRELOADER_FINISHED') "Wrapper OrganizeLogs expected PRELOADER_FINISHED, got '$($organizeResult.healthState)'."
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs') -PathType Container) 'Wrapper OrganizeLogs must create FoALoader\logs.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader.bootstrap.log') -PathType Leaf)) 'Wrapper OrganizeLogs must move root FoALoader.bootstrap.log.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'doorstop_1.log') -PathType Leaf)) 'Wrapper OrganizeLogs must move root doorstop_*.log.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'doorstop_extra.log') -PathType Leaf)) 'Wrapper OrganizeLogs must move root Doorstop backlog logs.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'output_log.txt') -PathType Leaf)) 'Wrapper OrganizeLogs must move root output_log.txt.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'output_log_2.txt') -PathType Leaf)) 'Wrapper OrganizeLogs must move rotated root output_log*.txt.'
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log') -PathType Leaf) 'Wrapper OrganizeLogs must move bootstrap logs into FoALoader\logs\bootstrap.'
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\doorstop_1.log') -PathType Leaf) 'Wrapper OrganizeLogs must move Doorstop logs into FoALoader\logs\doorstop.'
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\doorstop_extra.log') -PathType Leaf) 'Wrapper OrganizeLogs must move extra Doorstop backlog logs into FoALoader\logs\doorstop.'
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\output_log.txt') -PathType Leaf) 'Wrapper OrganizeLogs must move output_log.txt into FoALoader\logs\doorstop.'
Assert-True (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\output_log_2.txt') -PathType Leaf) 'Wrapper OrganizeLogs must move rotated output_log*.txt into FoALoader\logs\doorstop.'
Assert-True (@($organizeResult.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'installer' }).Count -eq 1) 'Wrapper OrganizeLogs must report installer log organization.'
Assert-True (@($organizeResult.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'bootstrap' }).Count -eq 1) 'Wrapper OrganizeLogs must report bootstrap log organization.'
Assert-True (@($organizeResult.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'doorstop' }).Count -eq 4) 'Wrapper OrganizeLogs must report Doorstop log organization.'

$cleanRoot = Reset-CaseDeployment 'wrapper-clean-diagnostics'
$userPluginDuringClean = Join-Path $cleanRoot 'BepInEx\plugins\User.Plugin.dll'
$userConfigDuringClean = Join-Path $cleanRoot 'BepInEx\config\User.Plugin.cfg'
New-Item -ItemType Directory -Path (Split-Path -Parent $userConfigDuringClean) -Force | Out-Null
Set-Content -LiteralPath $userPluginDuringClean -Value 'user-plugin'
Set-Content -LiteralPath $userConfigDuringClean -Value 'user-config'
Set-Content -LiteralPath (Join-Path $cleanRoot 'FoALoader.bootstrap.log') -Value 'legacy bootstrap log'
Set-Content -LiteralPath (Join-Path $cleanRoot 'doorstop_100.log') -Value 'legacy doorstop log'
Set-Content -LiteralPath (Join-Path $cleanRoot 'doorstop_extra.log') -Value 'extra legacy doorstop log'
Set-Content -LiteralPath (Join-Path $cleanRoot 'output_log_2.txt') -Value 'rotated legacy output log'
New-Item -ItemType Directory -Path (Join-Path $cleanRoot 'FoALoader\logs\doorstop') -Force | Out-Null
for ($i = 1; $i -le 5; $i++) {
    $doorstopLog = Join-Path $cleanRoot "FoALoader\logs\doorstop\doorstop_$i.log"
    Set-Content -LiteralPath $doorstopLog -Value "doorstop spam $i"
    (Get-Item -LiteralPath $doorstopLog).LastWriteTimeUtc = [DateTime]::UtcNow.AddMinutes(-$i)
}
New-Item -ItemType Directory -Path (Join-Path $cleanRoot 'FoALoader\reports\plugin-inventory') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $cleanRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_20260824-000001.json') -Value '{}'
Set-Content -LiteralPath (Join-Path $cleanRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_latest.json') -Value '{}'
New-Item -ItemType Directory -Path (Join-Path $cleanRoot 'FoALoader\support-bundles') -Force | Out-Null
$oldBundle = Join-Path $cleanRoot 'FoALoader\support-bundles\FoALoaderSupport_20260824-000001.zip'
$latestBundle = Join-Path $cleanRoot 'FoALoader\support-bundles\FoALoaderSupport_20260824-000002.zip'
Set-Content -LiteralPath $oldBundle -Value 'old bundle'
Set-Content -LiteralPath $latestBundle -Value 'latest bundle'
(Get-Item -LiteralPath $oldBundle).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-2)
(Get-Item -LiteralPath $latestBundle).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-1)
$cleanResult = Invoke-InstallerWrapper $cleanRoot 'CleanDiagnostics'
Assert-True ($cleanResult.status -eq 'PASS') "Wrapper CleanDiagnostics expected PASS, got '$($cleanResult.status)'."
Assert-True (Test-Path -LiteralPath (Join-Path $cleanRoot 'FoALoader\archives\diagnostics') -PathType Container) 'Wrapper CleanDiagnostics must create FoALoader\archives\diagnostics.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cleanRoot 'FoALoader.bootstrap.log') -PathType Leaf)) 'Wrapper CleanDiagnostics must archive legacy root bootstrap logs.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cleanRoot 'doorstop_100.log') -PathType Leaf)) 'Wrapper CleanDiagnostics must archive legacy root Doorstop logs.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cleanRoot 'doorstop_extra.log') -PathType Leaf)) 'Wrapper CleanDiagnostics must archive extra root Doorstop backlog logs.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cleanRoot 'output_log_2.txt') -PathType Leaf)) 'Wrapper CleanDiagnostics must archive rotated root output_log*.txt files.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cleanRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_20260824-000001.json') -PathType Leaf)) 'Wrapper CleanDiagnostics must archive stale timestamped report files.'
Assert-True (Test-Path -LiteralPath (Join-Path $cleanRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_latest.json') -PathType Leaf) 'Wrapper CleanDiagnostics must preserve latest report aliases.'
Assert-True (-not (Test-Path -LiteralPath $oldBundle -PathType Leaf)) 'Wrapper CleanDiagnostics must archive old support bundles.'
Assert-True (Test-Path -LiteralPath $latestBundle -PathType Leaf) 'Wrapper CleanDiagnostics must preserve the newest support bundle.'
Assert-True (Test-Path -LiteralPath $userPluginDuringClean -PathType Leaf) 'Wrapper CleanDiagnostics must preserve user plugin files.'
Assert-True (Test-Path -LiteralPath $userConfigDuringClean -PathType Leaf) 'Wrapper CleanDiagnostics must preserve user config files.'
Assert-True (@($cleanResult.actions | Where-Object { $_.action -eq 'archived-diagnostic' }).Count -ge 5) 'Wrapper CleanDiagnostics must report archived diagnostic artifacts.'

$redeployRoot = Reset-CaseDeployment 'wrapper-deploy-missing-manifest'
Remove-Item -LiteralPath (Join-Path $redeployRoot 'FoALoader.manifest.json') -Force
$redeployResult = Invoke-InstallerWrapper $redeployRoot 'Deploy'
Assert-True ($redeployResult.status -eq 'PASS') "Wrapper Deploy expected PASS after redeploying manifest files, got '$($redeployResult.status)'."
Assert-True ($redeployResult.healthState -eq 'DEPLOYED_VERIFIED') "Wrapper Deploy expected DEPLOYED_VERIFIED, got '$($redeployResult.healthState)'."
Assert-True (Test-Path -LiteralPath (Join-Path $redeployRoot 'FoALoader.manifest.json') -PathType Leaf) 'Wrapper Deploy must restore FoALoader.manifest.json.'

Run-IntegrationCase 'runtime-logs-allowed' {
    param([string] $caseRoot)
    New-Item -ItemType Directory -Path (Join-Path $caseRoot 'BepInEx') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $caseRoot 'FoALoader\logs\bootstrap') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $caseRoot 'FoALoader\logs\doorstop') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $caseRoot 'FoALoader\logs\doorstop\doorstop_1.log') -Value "Doorstop enabled!`nInvoking method 00000000`nDone"
    Set-Content -LiteralPath (Join-Path $caseRoot 'FoALoader\logs\doorstop\output_log.txt') -Value 'Doorstop output log exists.'
    Set-Content -LiteralPath (Join-Path $caseRoot 'BepInEx\LogOutput.log') -Value 'BepInEx chainloader log exists.'
    Set-Content -LiteralPath (Join-Path $caseRoot 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log') -Value 'severity=INFO code=FOA-BOOT-199 stage=preloader message=finished'
} 'PASS' 'CHAINLOADER_LOG_PRESENT' $null $null

Run-IntegrationCase 'native-proxy-only-health' {
    param([string] $caseRoot)
    Set-Content -LiteralPath (Join-Path $caseRoot 'doorstop_2.log') -Value "Doorstop enabled!`nHooks installed"
} 'WARN' 'NATIVE_PROXY_ONLY' 'MON-002' 'native-bootstrap'

Run-IntegrationCase 'native-bootstrap-error-health' {
    param([string] $caseRoot)
    Set-Content -LiteralPath (Join-Path $caseRoot 'doorstop_3.log') -Value 'DOORSTOP_DISABLE is set! Disabling Doorstop!'
} 'FAIL' 'NATIVE_BOOTSTRAP_REPORTED_ERROR' 'MON-002' 'native-bootstrap'

Run-IntegrationCase 'bootstrap-error-health' {
    param([string] $caseRoot)
    New-Item -ItemType Directory -Path (Join-Path $caseRoot 'FoALoader\logs\bootstrap') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $caseRoot 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log') -Value 'severity=ERROR code=BEP-002 stage=preloader message=injected'
} 'FAIL' 'BOOTSTRAP_REPORTED_ERROR' 'BEP-002' 'runtime-health'

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Error $failure
    }

    throw "FoA Mono Loader installer-integration test failed with $($failures.Count) finding(s)."
}

[pscustomobject]@{
    status = 'PASS'
    packageRoot = $PackageRoot
    workRoot = $WorkRoot
    passedCases = $passedCases.ToArray()
}

Write-Host "FoA Mono Loader installer-integration test passed."
