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
    $PackageRoot = Join-Path $RepositoryRoot 'bin\dist\win_x64_universal'
}

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $RepositoryRoot 'bin\foa-universal-loader-package-layout'
}

$PackageRoot = [System.IO.Path]::GetFullPath($PackageRoot)
$WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)
$binRoot = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin'))
$binPrefix = $binRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "WorkRoot must stay under the repository bin directory. WorkRoot: $WorkRoot"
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

function Assert-File {
    param([string] $RelativePath)
    Assert-True (Test-Path -LiteralPath (Join-Path $PackageRoot $RelativePath) -PathType Leaf) "Required file is missing: $RelativePath"
}

function Assert-Directory {
    param([string] $RelativePath)
    Assert-True (Test-Path -LiteralPath (Join-Path $PackageRoot $RelativePath) -PathType Container) "Required directory is missing: $RelativePath"
}

function Assert-NoFile {
    param([string] $RelativePath)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot $RelativePath) -PathType Leaf)) "Universal package root must not contain active loader file: $RelativePath"
}

function Assert-NoDirectory {
    param([string] $RelativePath)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot $RelativePath) -PathType Container)) "Universal package root must not contain active loader directory: $RelativePath"
}

function Read-Json {
    param([string] $RelativePath)
    Get-Content -LiteralPath (Join-Path $PackageRoot $RelativePath) -Raw | ConvertFrom-Json
}

function Get-DoorstopTarget {
    param([string] $RelativePath)

    $path = Join-Path $PackageRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $null
    }

    $text = Get-Content -LiteralPath $path -Raw
    $match = [regex]::Match($text, '(?im)^\s*target_assembly\s*=\s*(.+?)\s*$')
    if ($match.Success) {
        return $match.Groups[1].Value.Trim().Replace('/', '\')
    }

    $null
}

function Reset-WorkRoot {
    if (Test-Path -LiteralPath $WorkRoot) {
        Remove-Item -LiteralPath $WorkRoot -Recurse -Force
    }

    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
}

function New-FixtureFile {
    param(
        [string] $Root,
        [string] $RelativePath
    )

    $path = Join-Path $Root $RelativePath
    $directory = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    Set-Content -LiteralPath $path -Value '' -Encoding UTF8
}

function Add-MonoRuntime {
    param([string] $Root)
    New-FixtureFile $Root 'Fall of Avalon.exe'
    New-FixtureFile $Root 'Fall of Avalon_Data\Managed\Assembly-CSharp.dll'
}

function Add-Il2CppRuntime {
    param([string] $Root)
    New-FixtureFile $Root 'Fall of Avalon.exe'
    New-FixtureFile $Root 'GameAssembly.dll'
    New-FixtureFile $Root 'Fall of Avalon_Data\il2cpp_data\Metadata\global-metadata.dat'
}

if (-not (Test-Path -LiteralPath $PackageRoot -PathType Container)) {
    throw "Universal package root was not found: $PackageRoot"
}

Assert-NoFile 'winhttp.dll'
Assert-NoFile 'doorstop_config.ini'
Assert-NoFile '.doorstop_version'
Assert-NoDirectory 'BepInEx'

Assert-File 'FoALoader.universal.manifest.json'
Assert-File 'README_UNIVERSAL_LOADER.txt'
Assert-File 'FoALoader.universal-security-notes.txt'
Assert-File 'FoALoader.universal-upload-checklist.txt'
Assert-File 'FoALoader\scripts\Invoke-FoALoaderRuntimeDetector.ps1'
Assert-File 'FoALoader\scripts\Invoke-FoALoaderMigration.ps1'
Assert-File 'FoALoader\scripts\Invoke-FoAUniversalLoaderInstaller.ps1'
Assert-File 'FoALoader\scripts\Test-FoAUniversalLoaderPackageLayout.ps1'
Assert-File 'FoALoader\scripts\Test-FoALoaderRuntimeDetectorFixtures.ps1'
Assert-File 'FoALoader\docs\FOA_DUAL_BACKEND_LOADER_PLAN.md'
Assert-File 'FoALoader\docs\FOA_IL2CPP_RUNTIME_AND_BEPINEX6_SELECTION.md'
Assert-File 'FoALoader\docs\evidence\foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json'
Assert-File 'FoALoader\docs\evidence\bepinex6-il2cpp-be785-payload-layout-and-runtime-2026-08-30.json'

Assert-Directory 'FoALoader\backends\mono-bepinex5'
Assert-Directory 'FoALoader\backends\il2cpp-bepinex6'

$monoRoot = 'FoALoader\backends\mono-bepinex5'
$il2cppRoot = 'FoALoader\backends\il2cpp-bepinex6'

foreach ($scriptRoot in @('FoALoader/scripts', "$monoRoot/FoALoader/scripts", "$il2cppRoot/FoALoader/scripts")) {
    foreach ($helper in @('FoALoader.Vortex.cs','Import-FoALoaderVortex.ps1','Get-FoALoaderVortexState.ps1')) {
        Assert-File "$scriptRoot/$helper"
    }
}

foreach ($relativePath in @(
    "$monoRoot\winhttp.dll",
    "$monoRoot\doorstop_config.ini",
    "$monoRoot\.doorstop_version",
    "$monoRoot\FoALoader.manifest.json",
    "$monoRoot\BepInEx\core\BepInEx.dll",
    "$monoRoot\BepInEx\core\BepInEx.Preloader.dll",
    "$monoRoot\BepInEx\plugins\.foa-loader-keep",
    "$monoRoot\BepInEx\patchers\.foa-loader-keep",
    "$monoRoot\FoALoader\scripts\Invoke-FoALoaderRuntimeDetector.ps1",
    "$monoRoot\FoALoader\scripts\Invoke-FoAUniversalLoaderInstaller.ps1"
)) {
    Assert-File $relativePath
}

foreach ($relativePath in @(
    "$il2cppRoot\winhttp.dll",
    "$il2cppRoot\doorstop_config.ini",
    "$il2cppRoot\.doorstop_version",
    "$il2cppRoot\FoALoader.manifest.json",
    "$il2cppRoot\BepInEx\core\BepInEx.Core.dll",
    "$il2cppRoot\BepInEx\core\BepInEx.Preloader.Core.dll",
    "$il2cppRoot\BepInEx\core\BepInEx.Unity.Common.dll",
    "$il2cppRoot\BepInEx\core\BepInEx.Unity.IL2CPP.dll",
    "$il2cppRoot\BepInEx\core\BepInEx.Unity.IL2CPP.dll.config",
    "$il2cppRoot\BepInEx\core\Cpp2IL.Core.dll",
    "$il2cppRoot\BepInEx\core\Il2CppInterop.Common.dll",
    "$il2cppRoot\BepInEx\core\Il2CppInterop.Generator.dll",
    "$il2cppRoot\BepInEx\core\Il2CppInterop.HarmonySupport.dll",
    "$il2cppRoot\BepInEx\core\Il2CppInterop.Runtime.dll",
    "$il2cppRoot\BepInEx\core\LibCpp2IL.dll",
    "$il2cppRoot\BepInEx\core\dobby.dll",
    "$il2cppRoot\dotnet\.version",
    "$il2cppRoot\dotnet\coreclr.dll",
    "$il2cppRoot\dotnet\hostpolicy.dll",
    "$il2cppRoot\BepInEx\plugins\.foa-loader-keep",
    "$il2cppRoot\BepInEx\config\.foa-loader-keep",
    "$il2cppRoot\BepInEx\interop\.foa-loader-keep",
    "$il2cppRoot\FoALoader\scripts\Invoke-FoALoaderRuntimeDetector.ps1",
    "$il2cppRoot\FoALoader\scripts\Invoke-FoAUniversalLoaderInstaller.ps1"
)) {
    Assert-File $relativePath
}

Assert-True ((Get-DoorstopTarget "$monoRoot\doorstop_config.ini") -eq 'BepInEx\core\BepInEx.Preloader.dll') 'Mono backend Doorstop target must remain the v5 preloader.'
Assert-True ((Get-DoorstopTarget "$il2cppRoot\doorstop_config.ini") -eq 'BepInEx\core\BepInEx.Unity.IL2CPP.dll') 'IL2CPP backend Doorstop target must be the BepInEx 6 IL2CPP bootstrap assembly.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot "$monoRoot\BepInEx\core\BepInEx.Core.dll") -PathType Leaf)) 'Mono backend must not contain BepInEx 6 core markers.'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $PackageRoot "$il2cppRoot\BepInEx\core\BepInEx.dll") -PathType Leaf)) 'IL2CPP backend must not contain BepInEx 5 core markers.'

$manifest = Read-Json 'FoALoader.universal.manifest.json'
Assert-True ($manifest.schemaVersion -eq 'foa-universal-loader-manifest-v1') 'Universal manifest schemaVersion is wrong.'
Assert-True ($manifest.package -eq 'FoA Universal Loader') 'Universal manifest package identity is wrong.'
Assert-True ($manifest.version -eq '1.13.1') 'Universal manifest version must follow the FoA loader version.'
Assert-True ($manifest.activationModel -eq 'EXACTLY_ONE_BACKEND_ACTIVE') 'Universal manifest must enforce exactly-one-backend-active.'
Assert-True ($manifest.components.Il2CppBepInEx -eq '6.0.0-be.785+6abdba4') 'Universal manifest must record the selected BepInEx6 IL2CPP version.'
Assert-True ($manifest.components.Il2CppBepInExAssetSha256 -eq 'sha256:2a7cbf74d26abe4765c3e662db1721b923bac39849ebfef2ca5dc7de7e2d9b7f') 'Universal manifest must record the selected BepInEx6 IL2CPP zip hash.'
Assert-True (@($manifest.backends).Count -eq 2) 'Universal manifest must contain exactly two backend lanes.'
Assert-True (@($manifest.backends | Where-Object { $_.id -eq 'mono-bepinex5' -and $_.backend -eq 'Mono' }).Count -eq 1) 'Universal manifest must contain the Mono BepInEx5 backend lane.'
Assert-True (@($manifest.backends | Where-Object { $_.id -eq 'il2cpp-bepinex6' -and $_.backend -eq 'IL2CPP' }).Count -eq 1) 'Universal manifest must contain the IL2CPP BepInEx6 backend lane.'
Assert-True (@($manifest.files | Where-Object { $_.path -eq 'FoALoader/backends/il2cpp-bepinex6/BepInEx/core/BepInEx.Unity.IL2CPP.dll' }).Count -eq 1) 'Universal manifest file inventory must include the IL2CPP bootstrap assembly.'

$il2cppManifest = Read-Json "$il2cppRoot\FoALoader.manifest.json"
Assert-True ($il2cppManifest.schemaVersion -eq 'foa-loader-manifest-v1') 'IL2CPP backend manifest schemaVersion is wrong.'
Assert-True ($il2cppManifest.backend -eq 'IL2CPP') 'IL2CPP backend manifest must declare backend IL2CPP.'
Assert-True ($il2cppManifest.components.BepInEx -eq '6.0.0-be.785+6abdba4') 'IL2CPP backend manifest must record pinned BepInEx build 785.'
Assert-True (@($il2cppManifest.files | Where-Object { $_.path -eq 'BepInEx/core/BepInEx.Unity.IL2CPP.dll' }).Count -eq 1) 'IL2CPP backend manifest file inventory must include the IL2CPP bootstrap assembly.'

$installerPath = Join-Path $PackageRoot 'FoALoader\scripts\Invoke-FoAUniversalLoaderInstaller.ps1'
$detectorPath = Join-Path $PackageRoot 'FoALoader\scripts\Invoke-FoALoaderRuntimeDetector.ps1'
$null = [scriptblock]::Create((Get-Content -LiteralPath $installerPath -Raw))
$null = [scriptblock]::Create((Get-Content -LiteralPath $detectorPath -Raw))

Reset-WorkRoot

$monoCleanRoot = Join-Path $WorkRoot 'mono-clean'
New-Item -ItemType Directory -Path $monoCleanRoot -Force | Out-Null
Add-MonoRuntime $monoCleanRoot
$monoPlan = (& $installerPath -DeploymentRoot $monoCleanRoot -PackageRoot $PackageRoot -Mode Plan -Backend Auto -AsJson -NoThrow) | ConvertFrom-Json
Assert-True ($monoPlan.status -eq 'READY_TO_DEPLOY') 'Universal installer must plan a Mono backend for a clean Mono runtime.'
Assert-True ($monoPlan.selectedBackendId -eq 'mono-bepinex5') 'Universal installer must select mono-bepinex5 for a clean Mono runtime.'

$il2cppCleanRoot = Join-Path $WorkRoot 'il2cpp-clean'
New-Item -ItemType Directory -Path $il2cppCleanRoot -Force | Out-Null
Add-Il2CppRuntime $il2cppCleanRoot
$il2cppPlan = (& $installerPath -DeploymentRoot $il2cppCleanRoot -PackageRoot $PackageRoot -Mode Plan -Backend Auto -AsJson -NoThrow) | ConvertFrom-Json
Assert-True ($il2cppPlan.status -eq 'READY_TO_DEPLOY') 'Universal installer must plan an IL2CPP backend for a clean IL2CPP runtime.'
Assert-True ($il2cppPlan.selectedBackendId -eq 'il2cpp-bepinex6') 'Universal installer must select il2cpp-bepinex6 for a clean IL2CPP runtime.'

$monoDeployRoot = Join-Path $WorkRoot 'mono-deploy'
New-Item -ItemType Directory -Path $monoDeployRoot -Force | Out-Null
Add-MonoRuntime $monoDeployRoot
$monoDeploy = (& $installerPath -DeploymentRoot $monoDeployRoot -PackageRoot $PackageRoot -Mode Deploy -Backend Auto -AsJson -NoThrow) | ConvertFrom-Json
Assert-True ($monoDeploy.status -eq 'DEPLOYED') 'Universal installer must clean-deploy the Mono backend into a clean Mono fixture.'
Assert-True ((Test-Path -LiteralPath (Join-Path $monoDeployRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf)) 'Mono clean deploy must write installed-state receipt.'
$monoState = Get-Content -LiteralPath (Join-Path $monoDeployRoot 'FoALoader\state\FoALoader.installed-state.json') -Raw | ConvertFrom-Json
Assert-True ($monoState.backend -eq 'Mono') 'Mono clean-deploy receipt must declare backend Mono.'
$monoDetector = (& $detectorPath -GameRoot $monoDeployRoot -AsJson) | ConvertFrom-Json
Assert-True ($monoDetector.loaderState -eq 'FOA_LOADER_MONO') 'Detector must classify a universal Mono clean deploy as FOA_LOADER_MONO.'

$il2cppDeployRoot = Join-Path $WorkRoot 'il2cpp-deploy'
New-Item -ItemType Directory -Path $il2cppDeployRoot -Force | Out-Null
Add-Il2CppRuntime $il2cppDeployRoot
$il2cppDeploy = (& $installerPath -DeploymentRoot $il2cppDeployRoot -PackageRoot $PackageRoot -Mode Deploy -Backend Auto -AsJson -NoThrow) | ConvertFrom-Json
Assert-True ($il2cppDeploy.status -eq 'DEPLOYED') 'Universal installer must clean-deploy the IL2CPP backend into a clean IL2CPP fixture.'
Assert-True ((Test-Path -LiteralPath (Join-Path $il2cppDeployRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf)) 'IL2CPP clean deploy must write installed-state receipt.'
$il2cppState = Get-Content -LiteralPath (Join-Path $il2cppDeployRoot 'FoALoader\state\FoALoader.installed-state.json') -Raw | ConvertFrom-Json
Assert-True ($il2cppState.backend -eq 'IL2CPP') 'IL2CPP clean-deploy receipt must declare backend IL2CPP.'
$il2cppDetector = (& $detectorPath -GameRoot $il2cppDeployRoot -AsJson) | ConvertFrom-Json
Assert-True ($il2cppDetector.loaderState -eq 'FOA_LOADER_IL2CPP') 'Detector must classify a universal IL2CPP clean deploy as FOA_LOADER_IL2CPP.'

# Exercise the real distributed payload, including the Mono suite contract and
# helpers. Marker-only detector tests cannot prove deployment health.
Remove-Item -LiteralPath (Join-Path $il2cppDeployRoot 'GameAssembly.dll')
$metadataFiles = @(Get-ChildItem -LiteralPath $il2cppDeployRoot -Filter 'global-metadata.dat' -File -Recurse)
foreach ($file in $metadataFiles) { Remove-Item -LiteralPath $file.FullName }
Add-MonoRuntime $il2cppDeployRoot
$beforeMigration = @{}
foreach ($file in Get-ChildItem -LiteralPath $il2cppDeployRoot -File -Recurse -Force) {
    $beforeMigration[$file.FullName.Substring($il2cppDeployRoot.Length + 1)] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
}
$migrationPath = Join-Path $PackageRoot 'FoALoader/scripts/Invoke-FoALoaderMigration.ps1'
foreach ($mode in @('Backup', 'ValidateBackup', 'Migrate')) {
    $migration = & $migrationPath -DeploymentRoot $il2cppDeployRoot -PackageRoot $PackageRoot -Mode $mode -ConfirmMigration -NoThrow
    Assert-True ($migration.status -eq 'PASS') "Packaged migration $mode failed: $($migration.summary)"
}
$health = & (Join-Path $PackageRoot "$monoRoot/FoALoader/scripts/Test-FoAMonoLoaderDeployment.ps1") -DeploymentRoot $il2cppDeployRoot -NoThrow
Assert-True ($health.status -eq 'PASS') "Migrated Mono deployment health failed: $(($health.findings.message) -join '; ')"
$activePlan = & $installerPath -DeploymentRoot $il2cppDeployRoot -PackageRoot $PackageRoot -Mode Plan -NoThrow
Assert-True ($activePlan.status -eq 'ALREADY_ACTIVE' -and $activePlan.selectedBackend -eq 'Mono') 'Validation must clear the migration guard after a successful Mono switch.'
$rollback = & $migrationPath -DeploymentRoot $il2cppDeployRoot -Mode Rollback -ConfirmRollback -NoThrow
Assert-True ($rollback.status -eq 'PASS') "Packaged rollback failed: $($rollback.summary)"
$restored = @(Get-ChildItem -LiteralPath $il2cppDeployRoot -File -Recurse -Force | Where-Object {
    $relative = $_.FullName.Substring($il2cppDeployRoot.Length + 1).Replace('\','/')
    $relative -notlike 'FoALoader/backups/*' -and $relative -notlike 'FoALoader/state/FoALoader.migration.*'
})
Assert-True ($restored.Count -eq $beforeMigration.Count) 'Rollback must remove newly installed Mono support files.'
foreach ($file in $restored) {
    $relative = $file.FullName.Substring($il2cppDeployRoot.Length + 1)
    Assert-True ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -eq $beforeMigration[$relative]) "Packaged rollback did not restore $relative"
}

$blockedMigrationRoot = Join-Path $WorkRoot 'il2cpp-with-mono-loader'
New-Item -ItemType Directory -Path $blockedMigrationRoot -Force | Out-Null
Add-Il2CppRuntime $blockedMigrationRoot
Get-ChildItem -LiteralPath (Join-Path $PackageRoot $monoRoot) -Force | Copy-Item -Destination $blockedMigrationRoot -Recurse -Force
$blockedMigration = (& $installerPath -DeploymentRoot $blockedMigrationRoot -PackageRoot $PackageRoot -Mode Plan -Backend Auto -AsJson -NoThrow) | ConvertFrom-Json
Assert-True ($blockedMigration.status -eq 'MIGRATION_GUARD_REFUSED') 'Universal installer must refuse Mono-to-IL2CPP migration until rollback is proven.'
Assert-True ($blockedMigration.action -eq 'REQUIRE_CONFIRMED_MIGRATION_WITH_ROLLBACK') 'Universal installer migration refusal must advertise the rollback requirement.'

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Error $_ }
    throw "FoA Universal Loader package layout failed $($failures.Count) assertion(s)."
}

Write-Host "FoA Universal Loader package layout checks passed."
