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
Assert-True ($build -match 'const string FOA_LOADER_VERSION = "1\.0\.0";') 'FoA Mono Loader stable product version must be 1.0.0.'
Assert-True ($build -match 'const string DOORSTOP_VER = "4\.5\.0";') 'UnityDoorstop 4.5.0 must remain pinned.'
Assert-True ($build -match 'const string DOORSTOP_WIN_FLAVOR = "verbose";') 'FoA Windows packages must use the official verbose Doorstop build for native bootstrap diagnostics.'
Assert-True ($build -match 'doorstop_win_\{DOORSTOP_WIN_FLAVOR\}_\{DOORSTOP_VER\}\.zip') 'Build must download the configured Windows Doorstop flavor.'
Assert-True ($build -match 'FoALoader\.manifest\.json') 'Build must generate FoALoader.manifest.json.'
Assert-True ($build -match '\["directories"\]') 'Build manifest must attest package directories.'
Assert-True ($build -match '\.foa-loader-keep') 'Build must preserve empty plugin/patcher directories in release zips.'
Assert-True ($build -match 'FoALoader\.vortex\.contract\.json') 'Build must package the FoA Vortex/installer contract.'
Assert-True ($build -match 'Invoke-FoAMonoLoaderInstaller\.ps1') 'Build must package the FoA installer wrapper.'
Assert-True ($build -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Build must package the FoA deployment health script.'
Assert-True ($build -match 'Verify-FoAMonoLoaderPackage\.ps1') 'Build must package the FoA validator script.'
Assert-True ($build -match 'os == "win" && arch == "x64"') 'FoA manifest and validator must only be packaged for Windows x64.'
Assert-True ($build -match 'FoA_Mono_Loader_win_x64') 'Build must produce a FoA-named Windows x64 release artifact.'
Assert-True ($build -match 'foa-loader-package-attestation-v1') 'Build must write a package hash attestation record.'
Assert-True ($build -match '\.sha256') 'Build must write a package SHA-256 sidecar.'
Assert-True ($build -match 'SHA256') 'Build must use SHA-256 package attestation.'

$doorstop = Read-RepoFile 'doorstop\doorstop_config.ini'
Assert-True ($doorstop -match '(?im)^\s*target_assembly\s*=\s*BepInEx\\core\\BepInEx\.Preloader\.dll\s*$') 'Doorstop target_assembly must be the v5 Mono preloader.'
Assert-True ($doorstop -match '(?im)^\s*redirect_output_log\s*=\s*true\s*$') 'Doorstop output_log redirection must be enabled.'
Assert-True ($doorstop -match '(?im)^\s*ignore_disable_switch\s*=\s*true\s*$') 'Doorstop must ignore inherited DOORSTOP_DISABLE so Steam/relaunch chains cannot silently disable FoA Mono Loader.'
Assert-True ($doorstop -match '(?im)^\s*dll_search_path_override\s*=\s*BepInEx\\core\s*$') 'Doorstop Mono search path must include BepInEx core for early preloader dependency resolution.'
Assert-True ($doorstop -notmatch 'BepInEx\.Unity\.Mono\.Preloader\.dll') 'Doorstop config must not target the v6 Mono preloader.'

$diagnostics = Read-RepoFile 'BepInEx.Preloader\FoABootstrapDiagnostics.cs'
Assert-True ($diagnostics -match 'FoALoader\.bootstrap\.log') 'Preloader diagnostics must write FoALoader.bootstrap.log.'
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

$installerWrapperPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoAMonoLoaderInstaller.ps1'
Assert-True (Test-Path -LiteralPath $installerWrapperPath -PathType Leaf) 'FoA installer wrapper must exist.'
$installerWrapper = Get-Content -LiteralPath $installerWrapperPath -Raw
$null = [scriptblock]::Create($installerWrapper)
Assert-True ($installerWrapper -match "ValidateSet\('Check', 'Repair', 'Deploy'\)") 'Installer wrapper must support Check, Repair, and Deploy modes.'
Assert-True ($installerWrapper -match 'Test-FoAMonoLoaderDeployment\.ps1') 'Installer wrapper must call deployment health.'
Assert-True ($installerWrapper -match 'Copy-ManifestFiles') 'Installer wrapper must repair/redeploy from manifest evidence.'
Assert-True ($installerWrapper -match 'Manifest\.directories') 'Installer wrapper must recreate manifest-attested directories.'
Assert-True ($installerWrapper -match 'FoALoader\.installer\.log') 'Installer wrapper must write installer logs.'

$installerIntegrationPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderInstallerIntegration.ps1'
Assert-True (Test-Path -LiteralPath $installerIntegrationPath -PathType Leaf) 'FoA installer-integration test script must exist.'
$installerIntegration = Get-Content -LiteralPath $installerIntegrationPath -Raw
$null = [scriptblock]::Create($installerIntegration)
Assert-True ($installerIntegration -match 'missing-manifest-keeps-bepinex-folder') 'Installer integration tests must prove BepInEx folder presence is not enough.'
Assert-True ($installerIntegration -match 'runtime-logs-allowed') 'Installer integration tests must cover expected runtime files.'

$contractPath = Join-Path $RepositoryRoot 'scripts\foa-loader\FoALoader.vortex.contract.json'
Assert-True (Test-Path -LiteralPath $contractPath -PathType Leaf) 'FoA Vortex/installer contract must exist.'
$contract = Get-Content -LiteralPath $contractPath -Raw | ConvertFrom-Json
Assert-True ($contract.version -eq '1.0.0') 'FoA Vortex/installer contract version must match stable 1.0.0.'

$releaseGatePath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderReleaseGate.ps1'
Assert-True (Test-Path -LiteralPath $releaseGatePath -PathType Leaf) 'FoA release gate script must exist.'
$releaseGate = Get-Content -LiteralPath $releaseGatePath -Raw
$null = [scriptblock]::Create($releaseGate)
Assert-True ($releaseGate -match 'FoALoader\.vortex\.contract\.json') 'Release gate must consume the packaged Vortex/installer contract.'
Assert-True ($releaseGate -match 'Assert-ReleaseProvenance') 'Release gate must verify stable artifact provenance.'
Assert-True ($releaseGate -match '\.attestation\.json') 'Release gate must verify package attestation.'
Assert-True ($releaseGate -match '\.sha256') 'Release gate must verify package SHA-256 sidecar.'
Assert-True ($releaseGate -match 'installerWrapper') 'Release gate must exercise installer wrapper contract commands.'
Assert-True ($releaseGate -match 'healthCheck') 'Release gate must exercise the health-check contract command.'
Assert-True ($releaseGate -match 'FoALoader\.installer\.log') 'Release gate must capture installer logs.'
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
Assert-True ($vortexContract.installerWrapper.log -eq 'FoALoader.installer.log') 'FoA Vortex contract must expose the installer log path.'
Assert-True (@($vortexContract.installerWrapper.repairArguments) -contains 'Repair') 'FoA Vortex contract must expose repair mode.'
Assert-True (@($vortexContract.installerWrapper.deployArguments) -contains 'Deploy') 'FoA Vortex contract must expose deploy mode.'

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
    & $validatorPath -PackageRoot $PackageRoot | Out-Null
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Error $failure
    }

    throw "FoA Mono Loader package-layout test failed with $($failures.Count) finding(s)."
}

Write-Host "FoA Mono Loader package-layout test passed."
