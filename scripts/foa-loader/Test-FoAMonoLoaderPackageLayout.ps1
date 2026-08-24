[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
} else {
    $RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
}

$failures = New-Object System.Collections.Generic.List[string]

function Assert-True {
    param(
        [bool] $Condition,
        [string] $Message
    )

    if (-not $Condition) {
        $failures.Add($Message)
    }
}

function Read-RepoFile {
    param([string] $RelativePath)
    Get-Content -LiteralPath (Join-Path $RepositoryRoot $RelativePath) -Raw
}

$props = Read-RepoFile 'Directory.Build.props'
Assert-True ($props -match '<BepInExVersionPrefix>5\.4\.23\.5</BepInExVersionPrefix>') 'BepInEx v5.4.23.5 must remain the Phase 1 FoA Mono baseline.'

$build = Read-RepoFile 'build.cake'
Assert-True ($build -match 'const string FOA_LOADER_VERSION = "1\.8\.0";') 'FoA Mono Loader product version must be 1.8.0 for the dashboard and screenshot-regression release.'
Assert-True ($build -match 'const string DOORSTOP_VER = "4\.5\.0";') 'UnityDoorstop 4.5.0 must remain pinned.'
Assert-True ($build -match 'const string DOORSTOP_WIN_FLAVOR = "verbose";') 'FoA Windows packages must use the official verbose Doorstop build for native bootstrap diagnostics.'
Assert-True ($build -match 'doorstop_win_\{DOORSTOP_WIN_FLAVOR\}_\{DOORSTOP_VER\}\.zip') 'Build must download the configured Windows Doorstop flavor.'
Assert-True ($build -match 'FoALoader\.manifest\.json') 'Build must generate FoALoader.manifest.json.'
Assert-True ($build -match '\["directories"\]') 'Build manifest must attest package directories.'
Assert-True ($build -match '\.foa-loader-keep') 'Build must preserve empty plugin/patcher directories in release zips.'
Assert-True ($build -match 'FoALoader\.vortex\.contract\.json') 'Build must package the FoA Vortex/installer contract.'
Assert-True ($build -match 'FoALoader\.Tools\.csproj') 'Build must publish the FoA desktop repair/validation tool.'
Assert-True ($build -match 'FoALoader\.Tools\.exe') 'Build must package the FoA desktop repair/validation executable.'
Assert-True ($build -notmatch 'foa_ui_assets') 'Build must not depend on external package-time UI asset intake.'
Assert-True ($build -notmatch 'FoALoader\.Tools\.assets') 'Build must not package loose desktop UI assets.'
Assert-True ($build -match 'Invoke-FoAMonoLoaderInstaller\.ps1') 'Build must package the FoA installer wrapper.'
Assert-True ($build -match 'Invoke-FoAMonoLoaderDiagnostics\.ps1') 'Build must package the FoA full diagnostics script.'
Assert-True ($build -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Build must package the FoA deployment health script.'
Assert-True ($build -match 'Test-FoAMonoLoaderPlugins\.ps1') 'Build must package the FoA plugin inventory script.'
Assert-True ($build -match 'New-FoAMonoLoaderSupportBundle\.ps1') 'Build must package the FoA support bundle script.'
Assert-True ($build -match 'Verify-FoAMonoLoaderPackage\.ps1') 'Build must package the FoA validator script.'
Assert-True ($build -match 'FoALoader"\) \+ Directory\("scripts"\)') 'Build must place packaged helper scripts under FoALoader\scripts.'
Assert-True ($build -match 'os == "win" && arch == "x64"') 'FoA manifest and validator must only be packaged for Windows x64.'
Assert-True ($build -match 'FoA_Mono_Loader_win_x64') 'Build must produce a FoA-named Windows x64 release artifact.'
Assert-True ($build -match 'foa-loader-package-attestation-v1') 'Build must write a package hash attestation record.'
Assert-True ($build -match '\.sha256') 'Build must write a package SHA-256 sidecar.'
Assert-True ($build -match 'SHA256') 'Build must use SHA-256 package attestation.'
Assert-True ($build -match 'organizedLogRoot') 'Build manifest must declare the organized FoALoader log root.'
Assert-True ($build -match 'FoALoader\\\\logs\\\\installer\\\\FoALoader\.installer\.log') 'Build manifest must declare the nested installer log path.'
Assert-True ($build -match 'reportRoot') 'Build manifest must declare the organized report root.'
Assert-True ($build -match 'pluginInventoryReportRoot') 'Build manifest must declare the plugin inventory report root.'
Assert-True ($build -match 'diagnosticsReportRoot') 'Build manifest must declare the diagnostics report root.'
Assert-True ($build -match 'diagnosticsSummary') 'Build manifest must declare the latest diagnostics summary.'
Assert-True ($build -match 'supportBundleReportCollection') 'Build manifest must declare support-bundle report collection.'
Assert-True ($build -match 'supportBundleRoot') 'Build manifest must declare the support bundle root.'
Assert-True ($build -match 'desktopReportViewer') 'Build manifest must declare the desktop report viewer capability.'
Assert-True ($build -match 'desktopHealthDashboard') 'Build manifest must declare the desktop health dashboard capability.'
Assert-True ($build -match 'desktopCopySupportBundlePath') 'Build manifest must declare the desktop copy-support-bundle-path capability.'
Assert-True ($build -match 'desktopScreenshotRegressionGate') 'Build manifest must declare the desktop screenshot regression gate capability.'
Assert-True ($build -match 'pluginInventory') 'Build manifest must declare the plugin inventory script.'
Assert-True ($build -match 'supportBundle') 'Build manifest must declare the support bundle script.'
Assert-True ($build -match 'diagnostics') 'Build manifest must declare the full diagnostics script.'
Assert-True ($build -match 'transactionalInstaller') 'Build manifest must declare transactional installer support.'
Assert-True ($build -match 'installedState') 'Build manifest must declare the installed-state ownership record path.'
Assert-True ($build -match 'lastTransaction') 'Build manifest must declare the last transaction record path.'
Assert-True ($build -match 'safeUninstall') 'Build manifest must declare safe uninstall support.'

$doorstop = Read-RepoFile 'doorstop\doorstop_config.ini'
Assert-True ($doorstop -match '(?im)^\s*target_assembly\s*=\s*BepInEx\\core\\BepInEx\.Preloader\.dll\s*$') 'Doorstop target_assembly must be the v5 Mono preloader.'
Assert-True ($doorstop -match '(?im)^\s*redirect_output_log\s*=\s*true\s*$') 'Doorstop output_log redirection must be enabled.'
Assert-True ($doorstop -match '(?im)^\s*ignore_disable_switch\s*=\s*true\s*$') 'Doorstop must ignore inherited DOORSTOP_DISABLE so Steam/relaunch chains cannot silently disable FoA Mono Loader.'
Assert-True ($doorstop -match '(?im)^\s*dll_search_path_override\s*=\s*BepInEx\\core\s*$') 'Doorstop Mono search path must include BepInEx core for early preloader dependency resolution.'
Assert-True ($doorstop -notmatch 'BepInEx\.Unity\.Mono\.Preloader\.dll') 'Doorstop config must not target the v6 Mono preloader.'

$diagnostics = Read-RepoFile 'BepInEx.Preloader\FoABootstrapDiagnostics.cs'
Assert-True ($diagnostics -match 'FoALoader\.bootstrap\.log') 'Preloader diagnostics must write FoALoader.bootstrap.log.'
Assert-True ($diagnostics -match 'ResolveLogPath') 'Preloader diagnostics must resolve logs through the FoALoader log path helper.'
Assert-True ($diagnostics -match '"FoALoader", "logs", "bootstrap"') 'Preloader diagnostics must write bootstrap logs under FoALoader\logs\bootstrap.'
Assert-True ($diagnostics -match 'BEP-001') 'Preloader diagnostics must report missing/wrong core files as BEP-001.'
Assert-True ($diagnostics -match 'PKG-002') 'Preloader diagnostics must report mixed BepInEx generation markers as PKG-002.'

$entrypoint = Read-RepoFile 'BepInEx.Preloader\Entrypoint.cs'
Assert-True ($entrypoint -match 'FOA-BOOT-001') 'Doorstop entrypoint must write a managed-bootstrap marker.'
Assert-True ($entrypoint -match 'critical-assembly-load') 'Critical assembly load failures must be recorded.'

$preloader = Read-RepoFile 'BepInEx.Preloader\Preloader.cs'
Assert-True ($preloader -match 'FOA-BOOT-100') 'Preloader start must write a bootstrap marker.'
Assert-True ($preloader -match 'FOA-BOOT-199') 'Preloader finish must write a bootstrap marker.'

$validatorPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Verify-FoAMonoLoaderPackage.ps1'
Assert-True (Test-Path -LiteralPath $validatorPath -PathType Leaf) 'FoA validator script must exist.'
$null = [scriptblock]::Create((Get-Content -LiteralPath $validatorPath -Raw))
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match '\$NoThrow') 'FoA validator must support non-throwing failure-injection checks.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match '\$AllowRuntimeFiles') 'FoA validator must allow runtime-generated files for deployment health checks.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'FoALoader\.Tools\.exe') 'FoA validator must require the desktop repair/validation executable.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'FoALoader\.Tools\.assets') 'FoA validator must reject loose desktop UI asset folders.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'Invoke-FoAMonoLoaderDiagnostics\.ps1') 'FoA validator must require the full diagnostics script.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'FoALoader\\scripts') 'FoA validator must require helper scripts under FoALoader\scripts.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'looseRootScripts') 'FoA validator must reject helper scripts dumped in the package root.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'organizedLogRoot') 'FoA validator must verify the organized log root manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'installerLog') 'FoA validator must verify the installer log manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'reportRoot') 'FoA validator must verify the report root manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'pluginInventoryReportRoot') 'FoA validator must verify the plugin inventory report root manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'diagnosticsReportRoot') 'FoA validator must verify the diagnostics report root manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'diagnosticsSummary') 'FoA validator must verify the diagnostics summary manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'supportBundleReportCollection') 'FoA validator must verify support-bundle report collection manifest evidence.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'desktopReportViewer') 'FoA validator must verify the desktop report viewer manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'desktopHealthDashboard') 'FoA validator must verify the desktop health dashboard manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'desktopCopySupportBundlePath') 'FoA validator must verify the desktop copy-support-bundle-path manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'desktopScreenshotRegressionGate') 'FoA validator must verify the desktop screenshot regression gate manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'Test-FoAMonoLoaderPlugins\.ps1') 'FoA validator must require the plugin inventory script.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'New-FoAMonoLoaderSupportBundle\.ps1') 'FoA validator must require the support bundle script.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'supportBundleRoot') 'FoA validator must verify the support bundle root manifest field.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'transactionalInstaller') 'FoA validator must verify transactional installer manifest evidence.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'installedState') 'FoA validator must verify installed-state manifest evidence.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'lastTransaction') 'FoA validator must verify last-transaction manifest evidence.'
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match 'safeUninstall') 'FoA validator must verify safe-uninstall manifest evidence.'

$deploymentHealthPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderDeployment.ps1'
Assert-True (Test-Path -LiteralPath $deploymentHealthPath -PathType Leaf) 'FoA deployment health script must exist.'
$deploymentHealth = Get-Content -LiteralPath $deploymentHealthPath -Raw
$null = [scriptblock]::Create($deploymentHealth)
Assert-True ($deploymentHealth -match 'FoALoader\.manifest\.json') 'Deployment health must consume FoALoader.manifest.json.'
Assert-True ($deploymentHealth -match 'AllowRuntimeFiles') 'Deployment health must permit expected runtime logs/configs outside manifest attestation.'
Assert-True ($deploymentHealth -match 'CHAINLOADER_LOG_PRESENT') 'Deployment health must report chainloader-log state.'
Assert-True ($deploymentHealth -match 'doorstop_\*\.log') 'Deployment health must consume native UnityDoorstop verbose logs.'
Assert-True ($deploymentHealth -match 'NATIVE_BOOTSTRAP_REPORTED_ERROR') 'Deployment health must report native bootstrap errors.'
Assert-True ($deploymentHealth -match 'NATIVE_PROXY_ONLY') 'Deployment health must distinguish native proxy-only runtime evidence.'
Assert-True ($deploymentHealth -match 'BOOTSTRAP_REPORTED_ERROR') 'Deployment health must report bootstrap-error state.'
Assert-True ($deploymentHealth -match 'FoALoader\\logs') 'Deployment health must inspect the organized FoALoader log root.'
Assert-True ($deploymentHealth -match 'organizedLogRootPresent') 'Deployment health must expose an organized log root signal.'
Assert-True ($deploymentHealth -match 'installedStatePresent') 'Deployment health must expose an installed-state ownership signal.'
Assert-True ($deploymentHealth -match 'installedStateValid') 'Deployment health must expose installed-state validity.'
Assert-True ($deploymentHealth -match 'Get-UniqueLogFiles') 'Deployment health must deduplicate legacy and organized runtime logs.'

$pluginInventoryPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderPlugins.ps1'
Assert-True (Test-Path -LiteralPath $pluginInventoryPath -PathType Leaf) 'FoA plugin inventory script must exist.'
$pluginInventory = Get-Content -LiteralPath $pluginInventoryPath -Raw
$null = [scriptblock]::Create($pluginInventory)
Assert-True ($pluginInventory -match 'pluginState') 'Plugin inventory must report pluginState.'
Assert-True ($pluginInventory -match 'Zone\.Identifier') 'Plugin inventory must detect Zone.Identifier streams.'
Assert-True ($pluginInventory -match 'missingReferences') 'Plugin inventory must report missing referenced assemblies.'
Assert-True ($pluginInventory -match 'BepInPlugin') 'Plugin inventory must inspect BepInPlugin GUID metadata.'
Assert-True ($pluginInventory -match 'plugin-duplicates') 'Plugin inventory must report duplicate plugins.'
Assert-True ($pluginInventory -match 'FoALoader\\reports\\plugin-inventory') 'Plugin inventory must write durable reports under FoALoader\reports\plugin-inventory.'
Assert-True ($pluginInventory -match 'ConvertTo-Csv') 'Plugin inventory must write CSV report output.'
Assert-True ($pluginInventory -match 'FoALoaderPluginInventory_latest\.json') 'Plugin inventory must maintain a latest JSON report.'

$diagnosticsPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoAMonoLoaderDiagnostics.ps1'
Assert-True (Test-Path -LiteralPath $diagnosticsPath -PathType Leaf) 'FoA full diagnostics script must exist.'
$diagnosticsScript = Get-Content -LiteralPath $diagnosticsPath -Raw
$null = [scriptblock]::Create($diagnosticsScript)
Assert-True ($diagnosticsScript -match 'DIAGNOSTICS_READY') 'Full diagnostics must report DIAGNOSTICS_READY.'
Assert-True ($diagnosticsScript -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Full diagnostics must run deployment health.'
Assert-True ($diagnosticsScript -match 'Verify-FoAMonoLoaderPackage\.ps1') 'Full diagnostics must run package verification.'
Assert-True ($diagnosticsScript -match 'Test-FoAMonoLoaderPlugins\.ps1') 'Full diagnostics must run plugin inventory.'
Assert-True ($diagnosticsScript -match 'New-FoAMonoLoaderSupportBundle\.ps1') 'Full diagnostics must create a support bundle.'
Assert-True ($diagnosticsScript -match 'FoALoader\\reports\\diagnostics') 'Full diagnostics must write durable diagnostics reports.'
Assert-True ($diagnosticsScript -match 'FoALoaderDiagnostics_latest\.json') 'Full diagnostics must maintain a latest diagnostics report.'
Assert-True ($diagnosticsScript -match 'Write-DiagnosticsSummary') 'Full diagnostics must write a human-readable diagnostics summary.'
Assert-True ($diagnosticsScript -match 'FoALoaderDiagnostics_latest\.txt') 'Full diagnostics must maintain a latest diagnostics text summary.'
Assert-True ($diagnosticsScript -match 'summaryTextPath') 'Full diagnostics JSON must expose the timestamped diagnostics summary path.'
Assert-True ($diagnosticsScript -match 'latestSummaryTextPath') 'Full diagnostics JSON must expose the latest diagnostics summary path.'

$supportBundlePath = Join-Path $RepositoryRoot 'scripts\foa-loader\New-FoAMonoLoaderSupportBundle.ps1'
Assert-True (Test-Path -LiteralPath $supportBundlePath -PathType Leaf) 'FoA support bundle script must exist.'
$supportBundle = Get-Content -LiteralPath $supportBundlePath -Raw
$null = [scriptblock]::Create($supportBundle)
Assert-True ($supportBundle -match 'FoALoader\\support-bundles') 'Support bundle must write under FoALoader\support-bundles.'
Assert-True ($supportBundle -match 'Redact-Text') 'Support bundle must redact local paths/user names.'
Assert-True ($supportBundle -match 'Test-FoAMonoLoaderPlugins\.ps1') 'Support bundle must include plugin inventory JSON.'
Assert-True ($supportBundle -match 'FoALoader\\reports') 'Support bundle must collect FoALoader report files.'
Assert-True ($supportBundle -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Support bundle must include deployment health JSON.'
Assert-True ($supportBundle -match 'Verify-FoAMonoLoaderPackage\.ps1') 'Support bundle must include package verification JSON.'
Assert-True ($supportBundle -match 'Compress-Archive') 'Support bundle must create a zip artifact.'

$installerWrapperPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoAMonoLoaderInstaller.ps1'
Assert-True (Test-Path -LiteralPath $installerWrapperPath -PathType Leaf) 'FoA installer wrapper must exist.'
$installerWrapper = Get-Content -LiteralPath $installerWrapperPath -Raw
$null = [scriptblock]::Create($installerWrapper)
Assert-True ($installerWrapper -match "ValidateSet\('Check', 'Repair', 'Deploy', 'Unblock', 'OrganizeLogs', 'Uninstall'\)") 'Installer wrapper must support Check, Repair, Deploy, Unblock, OrganizeLogs, and Uninstall modes.'
Assert-True ($installerWrapper -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Installer wrapper must call deployment health.'
Assert-True ($installerWrapper -match 'Copy-ManifestFiles') 'Installer wrapper must repair/redeploy from manifest evidence.'
Assert-True ($installerWrapper -match 'System\.IO\.File\]::Replace') 'Installer wrapper must use File.Replace for transactional replacement of existing files.'
Assert-True ($installerWrapper -match 'Invoke-InstallerTransactionRollback') 'Installer wrapper must roll back failed repair/deploy transactions.'
Assert-True ($installerWrapper -match 'FoALoader\.installed-state\.json') 'Installer wrapper must write an installed-state ownership record.'
Assert-True ($installerWrapper -match 'FoALoader\.last-transaction\.json') 'Installer wrapper must write last-transaction evidence.'
Assert-True ($installerWrapper -match 'Invoke-ManagedUninstall') 'Installer wrapper must provide a safe uninstall path from ownership evidence.'
Assert-True ($installerWrapper -match 'Clear-ZoneIdentifierStreams') 'Installer wrapper must clear Zone.Identifier alternate data streams.'
Assert-True ($installerWrapper -match 'Manifest\.directories') 'Installer wrapper must recreate manifest-attested directories.'
Assert-True ($installerWrapper -match 'FoALoader\.installer\.log') 'Installer wrapper must write installer logs.'
Assert-True ($installerWrapper -match 'Move-FoALoaderLogs') 'Installer wrapper must organize known loader/runtime logs.'
Assert-True ($installerWrapper -match 'organized-log') 'Installer wrapper must report organized-log actions.'
Assert-True ($installerWrapper -match 'FoALoader\\logs\\installer\\FoALoader\.installer\.log') 'Installer wrapper must write installer logs under FoALoader\logs\installer.'

$installerIntegrationPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderInstallerIntegration.ps1'
Assert-True (Test-Path -LiteralPath $installerIntegrationPath -PathType Leaf) 'FoA installer-integration test script must exist.'
$installerIntegration = Get-Content -LiteralPath $installerIntegrationPath -Raw
$null = [scriptblock]::Create($installerIntegration)
Assert-True ($installerIntegration -match 'missing-manifest-keeps-bepinex-folder') 'Installer integration tests must prove BepInEx folder presence is not enough.'
Assert-True ($installerIntegration -match 'runtime-logs-allowed') 'Installer integration tests must cover expected runtime files.'
Assert-True ($installerIntegration -match 'wrapper-organize-logs') 'Installer integration tests must cover log organization.'
Assert-True ($installerIntegration -match 'wrapper-transactional-rollback') 'Installer integration tests must cover transactional rollback.'
Assert-True ($installerIntegration -match 'wrapper-safe-uninstall') 'Installer integration tests must cover safe uninstall.'

$contractPath = Join-Path $RepositoryRoot 'scripts\foa-loader\FoALoader.vortex.contract.json'
Assert-True (Test-Path -LiteralPath $contractPath -PathType Leaf) 'FoA Vortex/installer contract must exist.'
$contract = Get-Content -LiteralPath $contractPath -Raw | ConvertFrom-Json
Assert-True ($contract.version -eq '1.8.0') 'FoA Vortex/installer contract version must match the 1.8.0 dashboard and screenshot-regression release.'

$releaseGatePath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderReleaseGate.ps1'
Assert-True (Test-Path -LiteralPath $releaseGatePath -PathType Leaf) 'FoA release gate script must exist.'
$releaseGate = Get-Content -LiteralPath $releaseGatePath -Raw
$null = [scriptblock]::Create($releaseGate)
Assert-True ($releaseGate -match 'FoALoader\.vortex\.contract\.json') 'Release gate must consume the packaged Vortex/installer contract.'
Assert-True ($releaseGate -match 'Assert-ReleaseProvenance') 'Release gate must verify stable artifact provenance.'
Assert-True ($releaseGate -match '\.attestation\.json') 'Release gate must verify package attestation.'
Assert-True ($releaseGate -match '\.sha256') 'Release gate must verify package SHA-256 sidecar.'
Assert-True ($releaseGate -match 'installerWrapper') 'Release gate must exercise installer wrapper contract commands.'
Assert-True ($releaseGate -match 'unblockArguments') 'Release gate must exercise installer unblock contract commands.'
Assert-True ($releaseGate -match 'FoALoader\.Tools\.exe') 'Release gate must verify packaged desktop executable presence.'
Assert-True ($releaseGate -match 'desktop-tool-startup-smoke') 'Release gate must launch the packaged desktop tool long enough to catch startup crashes.'
Assert-True ($releaseGate -match 'SkipDesktopToolStartupSmoke') 'Release gate must allow explicit desktop-startup smoke opt-out for non-interactive runners.'
Assert-True ($releaseGate -match 'desktop-tool-screenshot-regression') 'Release gate must capture a packaged desktop UI screenshot for layout regression evidence.'
Assert-True ($releaseGate -match 'SkipDesktopToolScreenshotRegression') 'Release gate must allow explicit screenshot-regression opt-out for non-interactive runners.'
Assert-True ($releaseGate -match 'CopyFromScreen') 'Release gate must capture the rendered Windows desktop window, not just launch the process.'
Assert-True ($releaseGate -match '--capture-ui-screenshot') 'Release gate must capture a full-size packaged layout screenshot through the desktop tool.'
Assert-True ($releaseGate -match 'full-layout\.png') 'Release gate must write full-layout screenshot evidence.'
Assert-True ($releaseGate -match 'uniqueSampleColors') 'Release gate screenshot evidence must include sampled pixel diversity.'
Assert-True ($releaseGate -match 'healthCheck') 'Release gate must exercise the health-check contract command.'
Assert-True ($releaseGate -match 'FoALoader\.installer\.log') 'Release gate must capture installer logs.'
Assert-True ($releaseGate -match 'organizeLogsArguments') 'Release gate must exercise installer log organization contract commands.'
Assert-True ($releaseGate -match 'uninstallArguments') 'Release gate must exercise installer safe-uninstall contract commands.'
Assert-True ($releaseGate -match 'pluginInventoryArguments') 'Release gate must exercise plugin inventory contract commands.'
Assert-True ($releaseGate -match 'supportBundleArguments') 'Release gate must exercise support bundle contract commands.'
Assert-True ($releaseGate -match 'diagnosticsArguments') 'Release gate must exercise full diagnostics contract commands.'
Assert-True ($releaseGate -match 'diagnostics-summary-text') 'Release gate must require the diagnostics summary text signal.'
Assert-True ($releaseGate -match 'summaryTextPath') 'Release gate must verify full diagnostics text summary output.'
Assert-True ($releaseGate -match 'collected-reports/FoALoader/reports/diagnostics') 'Release gate must verify support bundles collect diagnostics summaries.'
Assert-True ($releaseGate -match 'ui\.json') 'Release gate must capture UI JSON output.'
Assert-True ($releaseGate -match 'Assert-ManifestDirectories') 'Release gate must prove manifest-attested directories are deployed.'
Assert-True ($releaseGate -match 'Assert-ArchiveContainsDeploymentDirectories') 'Release gate must prove the zip preserves deployable plugin/patcher paths.'
Assert-True ($releaseGate -match 'RELEASE_GATE_PASS') 'Release gate must emit release gate state.'

$vortexContractPath = Join-Path $RepositoryRoot 'scripts\foa-loader\FoALoader.vortex.contract.json'
Assert-True (Test-Path -LiteralPath $vortexContractPath -PathType Leaf) 'FoA Vortex contract must exist.'
$vortexContract = Get-Content -LiteralPath $vortexContractPath -Raw | ConvertFrom-Json
Assert-True ($vortexContract.schemaVersion -eq 'foa-loader-vortex-contract-v1') 'FoA Vortex contract schemaVersion must be current.'
Assert-True ($vortexContract.manifest -eq 'FoALoader.manifest.json') 'FoA Vortex contract must require FoALoader.manifest.json.'
Assert-True (@($vortexContract.disallowedSignals) -contains 'BepInEx-directory-presence') 'FoA Vortex contract must disallow BepInEx folder presence as a health signal.'
Assert-True ($vortexContract.installerWrapper.log -eq 'FoALoader\logs\installer\FoALoader.installer.log') 'FoA Vortex contract must expose the nested installer log path.'
Assert-True ($vortexContract.installerWrapper.scriptRoot -eq 'FoALoader\scripts') 'FoA Vortex contract must expose the packaged helper script root.'
Assert-True ($vortexContract.installerWrapper.logRoot -eq 'FoALoader\logs') 'FoA Vortex contract must expose the organized log root.'
Assert-True ($vortexContract.installerWrapper.reportRoot -eq 'FoALoader\reports') 'FoA Vortex contract must expose the organized report root.'
Assert-True ($vortexContract.installerWrapper.pluginInventoryReportRoot -eq 'FoALoader\reports\plugin-inventory') 'FoA Vortex contract must expose the plugin inventory report root.'
Assert-True ($vortexContract.installerWrapper.diagnosticsReportRoot -eq 'FoALoader\reports\diagnostics') 'FoA Vortex contract must expose the diagnostics report root.'
Assert-True ($vortexContract.installerWrapper.diagnosticsSummary -eq 'FoALoader\reports\diagnostics\FoALoaderDiagnostics_latest.txt') 'FoA Vortex contract must expose the latest diagnostics summary path.'
Assert-True ($vortexContract.installerWrapper.supportBundleRoot -eq 'FoALoader\support-bundles') 'FoA Vortex contract must expose the support bundle root.'
Assert-True (@($vortexContract.installerWrapper.repairArguments) -contains 'Repair') 'FoA Vortex contract must expose repair mode.'
Assert-True (@($vortexContract.installerWrapper.deployArguments) -contains 'Deploy') 'FoA Vortex contract must expose deploy mode.'
Assert-True (@($vortexContract.installerWrapper.unblockArguments) -contains 'Unblock') 'FoA Vortex contract must expose unblock mode.'
Assert-True (@($vortexContract.installerWrapper.organizeLogsArguments) -contains 'OrganizeLogs') 'FoA Vortex contract must expose log organization mode.'
Assert-True (@($vortexContract.installerWrapper.uninstallArguments) -contains 'Uninstall') 'FoA Vortex contract must expose safe uninstall mode.'
Assert-True (@($vortexContract.healthCheck.arguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderDeployment.ps1') 'FoA Vortex contract must invoke deployment health from FoALoader\scripts.'
Assert-True (@($vortexContract.installerWrapper.checkArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1') 'FoA Vortex contract must expose the installer wrapper from FoALoader\scripts.'
Assert-True (@($vortexContract.installerWrapper.diagnosticsArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1') 'FoA Vortex contract must expose full diagnostics mode from FoALoader\scripts.'
Assert-True (@($vortexContract.installerWrapper.pluginInventoryArguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1') 'FoA Vortex contract must expose plugin inventory mode from FoALoader\scripts.'
Assert-True (@($vortexContract.installerWrapper.pluginInventoryArguments) -contains '-WriteReport') 'FoA Vortex contract plugin inventory mode must write report files.'
Assert-True (@($vortexContract.installerWrapper.supportBundleArguments) -contains 'FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1') 'FoA Vortex contract must expose support bundle mode from FoALoader\scripts.'
Assert-True ($vortexContract.desktopTool.executable -eq 'FoALoader.Tools.exe') 'FoA Vortex contract must expose FoALoader.Tools.exe.'
Assert-True ($vortexContract.desktopTool.targetFramework -eq 'net8.0-windows') 'Desktop tool must target the installed Windows Desktop runtime lane.'
Assert-True ($vortexContract.desktopTool.uiAssets.storage -eq 'embedded-resource') 'Desktop tool UI assets must be embedded resources, not package-root files.'
Assert-True ($vortexContract.desktopTool.uiAssets.logo -eq 'theB0yys_tainted_grail_teal.png') 'Desktop tool contract must expose the embedded theB0yys teal logo.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'OrganizeLogs') 'Desktop tool contract must expose OrganizeLogs.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'FullDiagnostics') 'Desktop tool contract must expose FullDiagnostics.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'PluginInventory') 'Desktop tool contract must expose PluginInventory.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'SupportBundle') 'Desktop tool contract must expose SupportBundle.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'OpenLogs') 'Desktop tool contract must expose OpenLogs.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'OpenReports') 'Desktop tool contract must expose OpenReports.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'OpenSupportBundles') 'Desktop tool contract must expose OpenSupportBundles.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'RefreshReports') 'Desktop tool contract must expose RefreshReports.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'CopySupportBundlePath') 'Desktop tool contract must expose CopySupportBundlePath.'
Assert-True (@($vortexContract.desktopTool.modes) -contains 'HealthDashboard') 'Desktop tool contract must expose the top-level health dashboard.'
Assert-True (@($vortexContract.requiredSignals) -contains 'zone-identifier-removal') 'FoA Vortex contract must require Zone.Identifier removal support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'transactional-deploy-repair') 'FoA Vortex contract must require transactional deploy/repair support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'installed-state-ownership') 'FoA Vortex contract must require installed-state ownership support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'safe-uninstall') 'FoA Vortex contract must require safe uninstall support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'organized-loader-logs') 'FoA Vortex contract must require organized loader log support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'full-diagnostics') 'FoA Vortex contract must require full diagnostics support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'diagnostics-summary-text') 'FoA Vortex contract must require diagnostics summary text output.'
Assert-True (@($vortexContract.requiredSignals) -contains 'plugin-inventory') 'FoA Vortex contract must require plugin inventory support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'plugin-inventory-report-files') 'FoA Vortex contract must require plugin inventory report files.'
Assert-True (@($vortexContract.requiredSignals) -contains 'report-folder-shortcuts') 'FoA Vortex contract must require report/support folder shortcuts.'
Assert-True (@($vortexContract.requiredSignals) -contains 'in-app-report-viewer') 'FoA Vortex contract must require in-app report viewer support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'top-level-health-dashboard') 'FoA Vortex contract must require top-level health dashboard support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'ui-screenshot-regression') 'FoA Vortex contract must require UI screenshot regression evidence.'
Assert-True (@($vortexContract.requiredSignals) -contains 'copy-support-bundle-path') 'FoA Vortex contract must require copy-support-bundle-path support.'
Assert-True (@($vortexContract.requiredSignals) -contains 'support-bundle-redaction') 'FoA Vortex contract must require support bundle redaction.'

$desktopToolProjectPath = Join-Path $RepositoryRoot 'FoALoader.Tools\FoALoader.Tools.csproj'
Assert-True (Test-Path -LiteralPath $desktopToolProjectPath -PathType Leaf) 'FoA desktop tool project must exist.'
$desktopToolProject = Get-Content -LiteralPath $desktopToolProjectPath -Raw
$null = [xml] $desktopToolProject
Assert-True ($desktopToolProject -match '<TargetFramework>net8\.0-windows</TargetFramework>') 'FoA desktop tool must target net8.0-windows.'
Assert-True ($desktopToolProject -match '<UseWindowsForms>true</UseWindowsForms>') 'FoA desktop tool must use Windows Forms.'
Assert-True ($desktopToolProject -match '<SelfContained>false</SelfContained>') 'FoA desktop tool must use the installed Windows Desktop runtime.'
Assert-True ($desktopToolProject -match '<ApplicationHighDpiMode>PerMonitorV2</ApplicationHighDpiMode>') 'FoA desktop tool must opt into PerMonitorV2 DPI handling.'
Assert-True ($desktopToolProject -match '<EmbeddedResource') 'FoA desktop tool must embed UI assets as resources.'
Assert-True ($desktopToolProject -match 'theB0yys_tainted_grail_teal\.png') 'FoA desktop tool must embed the provided theB0yys teal logo.'

$desktopToolProgramPath = Join-Path $RepositoryRoot 'FoALoader.Tools\Program.cs'
Assert-True (Test-Path -LiteralPath $desktopToolProgramPath -PathType Leaf) 'FoA desktop tool program must exist.'
$desktopToolProgram = Get-Content -LiteralPath $desktopToolProgramPath -Raw
Assert-True ($desktopToolProgram -match 'Invoke-FoAMonoLoaderInstaller\.ps1') 'FoA desktop tool must call the installer wrapper.'
Assert-True ($desktopToolProgram -match 'Invoke-FoAMonoLoaderDiagnostics\.ps1') 'FoA desktop tool must call the full diagnostics script.'
Assert-True ($desktopToolProgram -match 'Verify-FoAMonoLoaderPackage\.ps1') 'FoA desktop tool must call the package verifier.'
Assert-True ($desktopToolProgram -match 'ActionButtonCount = 12') 'FoA desktop tool must reserve layout space for all twelve action buttons.'
Assert-True ($desktopToolProgram -match 'Full Diagnostics') 'FoA desktop tool must expose full diagnostics.'
Assert-True ($desktopToolProgram -match 'Organize Logs') 'FoA desktop tool must expose log organization.'
Assert-True ($desktopToolProgram -match 'Open Reports') 'FoA desktop tool must expose report-folder access.'
Assert-True ($desktopToolProgram -match 'Open Bundles') 'FoA desktop tool must expose support-bundle folder access.'
Assert-True ($desktopToolProgram -match 'Plugin Inventory') 'FoA desktop tool must expose plugin inventory.'
Assert-True ($desktopToolProgram -match 'Support Bundle') 'FoA desktop tool must expose support bundle creation.'
Assert-True ($desktopToolProgram -match 'BuildHealthDashboard') 'FoA desktop tool must expose a top-level health dashboard.'
Assert-True ($desktopToolProgram -match '--capture-ui-screenshot') 'FoA desktop tool must expose a screenshot regression capture mode.'
Assert-True ($desktopToolProgram -match 'UiRegressionCapture') 'FoA desktop tool must implement UI regression capture.'
Assert-True ($desktopToolProgram -match 'DrawToBitmap') 'FoA desktop UI regression capture must render a full form bitmap.'
Assert-True ($desktopToolProgram -match 'HealthDashboardCard') 'FoA desktop tool must render health dashboard cards.'
Assert-True ($desktopToolProgram -match 'UpdateHealthDashboard') 'FoA desktop tool must refresh dashboard cards from current evidence.'
Assert-True ($desktopToolProgram -match 'UpdateLoaderCard') 'FoA desktop dashboard must include Loader health.'
Assert-True ($desktopToolProgram -match 'UpdatePackageCard') 'FoA desktop dashboard must include Package health.'
Assert-True ($desktopToolProgram -match 'UpdatePluginsCard') 'FoA desktop dashboard must include Plugins health.'
Assert-True ($desktopToolProgram -match 'UpdateLogsCard') 'FoA desktop dashboard must include Logs health.'
Assert-True ($desktopToolProgram -match 'SelectPageByTitle') 'FoA desktop dashboard cards must click through to report detail tabs.'
Assert-True ($desktopToolProgram -match 'RunInstallerModeAsync\("OrganizeLogs"\)') 'FoA desktop dashboard Logs card must guide users to OrganizeLogs.'
Assert-True ($desktopToolProgram -match 'ReportTabControl') 'FoA desktop tool must expose an in-app report tab control.'
Assert-True ($desktopToolProgram -match 'ReportTabButton') 'FoA desktop report tabs must use custom tab buttons instead of a native tab strip that can clip labels.'
Assert-True ($desktopToolProgram -match 'ReportPageEntry') 'FoA desktop report tabs must host pages through the custom report tab view.'
Assert-True ($desktopToolProgram -match 'TabHeight = 44') 'FoA desktop report tabs must reserve enough vertical height for readable boxes.'
Assert-True ($desktopToolProgram -match 'Diagnostics Summary') 'FoA desktop tool must expose latest diagnostics summary in a report tab.'
Assert-True ($desktopToolProgram -match 'Package Health') 'FoA desktop tool must expose package health in a report tab.'
Assert-True ($desktopToolProgram -match 'Refresh Reports') 'FoA desktop tool must expose a report refresh action.'
Assert-True ($desktopToolProgram -match 'Copy Bundle Path') 'FoA desktop tool must expose a copy support bundle path action.'
Assert-True ($desktopToolProgram -match 'ReportToolbarHeight') 'FoA desktop report toolbar must reserve enough vertical space for its action buttons.'
Assert-True ($desktopToolProgram -match 'ReportToolbarButtonWidth') 'FoA desktop report toolbar buttons must use measured widths.'
Assert-True ($desktopToolProgram -match 'ToolbarButtonHorizontalPadding') 'FoA desktop report toolbar buttons must include enough horizontal padding.'
Assert-True ($desktopToolProgram -match 'ToolScriptRootRelativePath') 'FoA desktop tool must resolve packaged scripts from FoALoader\scripts.'
Assert-True ($desktopToolProgram -match 'ResolveToolScript') 'FoA desktop tool must centralize script resolution.'
Assert-True ($desktopToolProgram -match 'MeasureTabWidth') 'FoA desktop report tab boxes must size to full visible labels.'
Assert-True ($desktopToolProgram -match 'TabTextHorizontalPadding') 'FoA desktop report tab labels must include measured horizontal padding.'
Assert-True ($desktopToolProgram -match 'Clipboard\.SetText') 'FoA desktop tool must copy the latest support bundle path to the clipboard.'
Assert-True ($desktopToolProgram -match 'Test-FoAMonoLoaderPlugins\.ps1') 'FoA desktop tool must call the plugin inventory script.'
Assert-True ($desktopToolProgram -match 'New-FoAMonoLoaderSupportBundle\.ps1') 'FoA desktop tool must call the support bundle script.'
Assert-True ($desktopToolProgram -match 'DiagnosticsState') 'FoA desktop tool must parse diagnosticsState output.'
Assert-True ($desktopToolProgram -match 'SummaryTextPath') 'FoA desktop tool must parse diagnostics summary text paths.'
Assert-True ($desktopToolProgram -match 'pluginCsvReportPath') 'FoA desktop tool must parse plugin CSV report paths.'
Assert-True ($desktopToolProgram -match 'FoALoaderDiagnostics_latest\.txt') 'FoA desktop tool must read the latest diagnostics text summary.'
Assert-True ($desktopToolProgram -match 'FoALoaderDiagnostics_latest\.json') 'FoA desktop tool must read the latest diagnostics JSON report.'
Assert-True ($desktopToolProgram -match 'FoALoaderPluginInventory_latest\.json') 'FoA desktop tool must read the latest plugin inventory JSON report.'
Assert-True ($desktopToolProgram -match 'BuildPackageHealthReport') 'FoA desktop tool must build a package health report from manifest and diagnostics evidence.'
Assert-True ($desktopToolProgram -match 'ResolveLatestSupportBundlePath') 'FoA desktop tool must resolve the latest support bundle path.'
Assert-True ($desktopToolProgram -match 'AllowRuntimeFiles') 'FoA desktop package verification must tolerate runtime-generated logs/configs.'
Assert-True ($desktopToolProgram -match 'FoALoader", "logs"') 'FoA desktop Open Logs action must target the organized FoALoader log root.'
Assert-True ($desktopToolProgram -match 'FoALoader", "reports"') 'FoA desktop Open Reports action must target the organized FoALoader report root.'
Assert-True ($desktopToolProgram -match 'FoALoader", "support-bundles"') 'FoA desktop Open Bundles action must target the organized support-bundle root.'
Assert-True ($desktopToolProgram -match 'GetManifestResourceStream') 'FoA desktop tool must load embedded UI resources.'
Assert-True ($desktopToolProgram -match 'FindingsListView') 'FoA desktop tool must owner-draw the findings list instead of using default white headers.'
Assert-True ($desktopToolProgram -match 'RichTextBoxScrollBars\.Vertical') 'FoA desktop tool must avoid forced always-visible white output scrollbars.'
Assert-True ($desktopToolProgram -match 'GetInitialSize') 'FoA desktop tool must choose a screen-aware initial size.'
Assert-True ($desktopToolProgram -match 'MeasureLayout') 'FoA desktop tool must measure font-driven layout dimensions instead of relying only on fixed pixels.'
Assert-True ($desktopToolProgram -match 'PathPanelHeight') 'FoA desktop path panel row must be tall enough for two non-overlapping path rows.'
Assert-True ($desktopToolProgram -match 'PathRowHeight') 'FoA desktop path inputs must keep each row tall enough for scaled text and controls.'
Assert-True ($desktopToolProgram -match 'PathLabelWidth') 'FoA desktop path labels must have measured width for full label text.'
Assert-True ($desktopToolProgram -match 'BrowseButtonWidth') 'FoA desktop browse buttons must have measured width for full label text.'
Assert-True ($desktopToolProgram -match 'CommandRailWidth') 'FoA desktop command rail must have measured width for full button labels.'
Assert-True ($desktopToolProgram -match 'MainPanelHeight') 'FoA desktop main panel must reserve enough height for the full action stack.'
Assert-True ($desktopToolProgram -match 'ActionRowHeight') 'FoA desktop action buttons must keep each row tall enough for scaled labels.'
Assert-True ($desktopToolProgram -match 'CreateFittingFont') 'FoA desktop buttons must fit full labels without chopping text off.'
Assert-True ($desktopToolProgram -match 'TextFormatFlags\.HorizontalCenter \| TextFormatFlags\.VerticalCenter \| TextFormatFlags\.SingleLine \| TextFormatFlags\.NoPrefix') 'FoA desktop action buttons must draw fitted single-line labels without ellipsis clipping.'
Assert-True ($desktopToolProgram -match 'TextWidth\("Severity", _findings\.Font\)') 'FoA desktop findings list must measure the Severity header width.'
Assert-True ($desktopToolProgram -match 'TextWidth\("Code", _findings\.Font\)') 'FoA desktop findings list must measure the Code header width.'
Assert-True ($desktopToolProgram -match 'TextWidth\("Stage", _findings\.Font\)') 'FoA desktop findings list must measure the Stage header width.'
Assert-True ($desktopToolProgram -match '_initialFocus\?\.Focus\(\)') 'FoA desktop tool must not start with the path textbox selected.'
Assert-True ($desktopToolProgram -match 'Shown \+= \(_, _\) =>') 'FoA desktop tool must defer UI resize work until the form handle is shown.'
Assert-True ($desktopToolProgram -notmatch 'BeginInvoke\(ResizeFindingsColumns\)') 'FoA desktop tool must not call BeginInvoke before the window handle exists.'
Assert-True ($desktopToolProgram -cnotmatch 'FoALoader\.Tools\.assets') 'FoA desktop tool must not depend on loose package-root UI assets.'

$failureInjectionPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderFailureInjection.ps1'
Assert-True (Test-Path -LiteralPath $failureInjectionPath -PathType Leaf) 'FoA failure-injection test script must exist.'
$failureInjection = Get-Content -LiteralPath $failureInjectionPath -Raw
$null = [scriptblock]::Create($failureInjection)
Assert-True ($failureInjection -match 'missing-winhttp') 'Failure-injection tests must cover missing winhttp.dll.'
Assert-True ($failureInjection -match 'corrupt-winhttp') 'Failure-injection tests must cover corrupt winhttp.dll.'
Assert-True ($failureInjection -match 'invalid-doorstop-config') 'Failure-injection tests must cover invalid doorstop_config.ini.'
Assert-True ($failureInjection -match 'stale-preloader-core-hash') 'Failure-injection tests must cover stale BepInEx core hashes.'
Assert-True ($failureInjection -match 'mixed-v6-core-marker') 'Failure-injection tests must cover mixed BepInEx generation markers.'
Assert-True ($failureInjection -match 'preloader-exception-diagnostics') 'Failure-injection tests must cover preloader exception diagnostics.'

if (-not [string]::IsNullOrWhiteSpace($PackageRoot)) {
    & $validatorPath -PackageRoot $PackageRoot -AllowRuntimeFiles | Out-Null
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.assets'))) 'Package root must not contain loose FoALoader.Tools.assets; UI assets belong inside FoALoader.Tools.exe.'
    Assert-True (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1') -PathType Leaf) 'Package must place the installer wrapper under FoALoader\scripts.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot 'Invoke-FoAMonoLoaderInstaller.ps1') -PathType Leaf)) 'Package root must not contain loose helper scripts.'
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Error $failure
    }

    throw "FoA Mono Loader package-layout test failed with $($failures.Count) finding(s)."
}

Write-Host "FoA Mono Loader package-layout test passed."
