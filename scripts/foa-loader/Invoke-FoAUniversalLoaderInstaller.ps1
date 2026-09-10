[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $PackageRoot,

    [ValidateSet('Plan', 'Deploy', 'Backup', 'ValidateBackup', 'Migrate', 'Rollback')]
    [string] $Mode = 'Plan',

    [ValidateSet('Auto', 'Mono', 'IL2CPP')]
    [string] $Backend = 'Auto',

    [switch] $ConfirmMigration,

    [switch] $ConfirmRollback,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')
$script:vortexGuard = $null

$UniversalManifestRelativePath = 'FoALoader.universal.manifest.json'
$InstalledStateRelativePath = 'FoALoader\state\FoALoader.installed-state.json'
$LastTransactionRelativePath = 'FoALoader\state\FoALoader.last-transaction.json'

if ($Mode -in @('Backup', 'ValidateBackup', 'Migrate', 'Rollback')) {
    if ($Backend -ne 'Auto') { throw 'Migration selects the backend from the detected game runtime. Use -Backend Auto.' }
    & (Join-Path $PSScriptRoot 'Invoke-FoALoaderMigration.ps1') -DeploymentRoot $DeploymentRoot -PackageRoot $PackageRoot -Mode $Mode -ConfirmMigration:$ConfirmMigration -ConfirmRollback:$ConfirmRollback -AsJson:$AsJson -NoThrow:$NoThrow
    return
}

function New-UniversalFinding {
    param(
        [string] $Code,
        [string] $Stage,
        [string] $Severity,
        [string] $Message,
        [string] $Path
    )

    [pscustomobject]@{
        code = $Code
        stage = $Stage
        severity = $Severity
        message = $Message
        path = $Path
    }
}

function Resolve-PackageRootFromScriptRoot {
    $scriptRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
    $scriptDirectory = Split-Path -Leaf $scriptRoot
    $toolDirectory = Split-Path -Parent $scriptRoot
    $toolDirectoryName = Split-Path -Leaf $toolDirectory
    if ([string]::Equals($scriptDirectory, 'scripts', [StringComparison]::OrdinalIgnoreCase) -and
        [string]::Equals($toolDirectoryName, 'FoALoader', [StringComparison]::OrdinalIgnoreCase)) {
        return Split-Path -Parent $toolDirectory
    }

    return $scriptRoot
}

function Resolve-RelativePath {
    param(
        [string] $Root,
        [string] $RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        throw 'Relative path is empty.'
    }

    $normalized = ([string] $RelativePath).Replace('/', [System.IO.Path]::DirectorySeparatorChar).TrimStart([char[]] @('\', '/'))
    if ([System.IO.Path]::IsPathRooted($normalized)) {
        throw "Relative path is rooted: $RelativePath"
    }

    $segments = @($normalized -split '[\\/]') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    if (@($segments | Where-Object { $_ -eq '..' }).Count -gt 0) {
        throw "Relative path escapes its root: $RelativePath"
    }

    $rootPath = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $Root $normalized))
    $prefix = $rootPath + [System.IO.Path]::DirectorySeparatorChar
    if (-not $candidate.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Relative path escapes its root: $RelativePath"
    }

    $candidate
}

function Get-RelativePath {
    param(
        [string] $Root,
        [string] $Path
    )

    $rootPath = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $prefix = $rootPath + [System.IO.Path]::DirectorySeparatorChar
    if ($fullPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($prefix.Length).Replace('\', '/')
    }

    $fullPath.Replace('\', '/')
}

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Remove-ZoneIdentifier {
    param([string] $Path)

    $script:vortexGuard.AssertPath($Path)
    $zonePath = "$Path`:Zone.Identifier"
    try {
        if (Test-Path -LiteralPath $zonePath -PathType Leaf) {
            [System.IO.File]::Delete($zonePath)
        }
    } catch {
    }
}

function Read-JsonFile {
    param([string] $Path)
    Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Get-UniversalBackendId {
    param(
        [string] $RequestedBackend,
        [string] $Runtime
    )

    $selectedBackend = $RequestedBackend
    if ($RequestedBackend -eq 'Auto') {
        $selectedBackend = $Runtime
    }

    switch ($selectedBackend) {
        'Mono' { 'mono-bepinex5'; break }
        'IL2CPP' { 'il2cpp-bepinex6'; break }
        default { $null }
    }
}

function Get-BackendRecord {
    param(
        [object] $Manifest,
        [string] $BackendId
    )

    if ([string]::IsNullOrWhiteSpace($BackendId)) {
        return $null
    }

    @($Manifest.backends | Where-Object { $_.id -eq $BackendId } | Select-Object -First 1)[0]
}

function Ensure-Directory {
    param(
        [string] $Path,
        [System.Collections.Generic.List[string]] $CreatedDirectories
    )

    [FoALoader.Integration.WindowsLinks]::AssertPrivatePath($Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        $script:vortexGuard.AssertPath($Path)
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        $CreatedDirectories.Add([System.IO.Path]::GetFullPath($Path))
    }
}

function Undo-CleanDeployFiles {
    param(
        [System.Collections.Generic.List[string]] $CopiedFiles,
        [System.Collections.Generic.List[string]] $CreatedDirectories
    )

    for ($i = $CopiedFiles.Count - 1; $i -ge 0; $i--) {
        try {
            if ([System.IO.File]::Exists($CopiedFiles[$i])) {
                $script:vortexGuard.AssertPath($CopiedFiles[$i])
                [System.IO.File]::Delete($CopiedFiles[$i])
            }
        } catch {
        }
    }

    for ($i = $CreatedDirectories.Count - 1; $i -ge 0; $i--) {
        try {
            if ([System.IO.Directory]::Exists($CreatedDirectories[$i]) -and
                [System.IO.Directory]::GetFileSystemEntries($CreatedDirectories[$i]).Count -eq 0) {
                $script:vortexGuard.AssertPath($CreatedDirectories[$i])
                [System.IO.Directory]::Delete($CreatedDirectories[$i], $false)
            }
        } catch {
        }
    }
}

function Invoke-CleanBackendDeploy {
    param(
        [string] $SourceRoot,
        [string] $TargetRoot,
        [object] $Manifest,
        [object] $BackendRecord,
        [object] $DetectorBefore
    )

    $sourceFiles = @(Get-ChildItem -LiteralPath $SourceRoot -File -Recurse | Where-Object {
        $relativePath = (Get-RelativePath $SourceRoot $_.FullName).Replace('/', '\')
        $relativePath -ine 'changelog.txt' -and
            -not $relativePath.StartsWith('FoALoader\scripts\', [System.StringComparison]::OrdinalIgnoreCase)
    })
    $sourceDirectories = @(Get-ChildItem -LiteralPath $SourceRoot -Directory -Recurse | Where-Object {
        $relativePath = (Get-RelativePath $SourceRoot $_.FullName).Replace('/', '\')
        $relativePath -ine 'FoALoader' -and
            -not $relativePath.StartsWith('FoALoader\scripts', [System.StringComparison]::OrdinalIgnoreCase)
    })
    $collisions = New-Object System.Collections.Generic.List[object]

    foreach ($file in $sourceFiles) {
        $relativePath = Get-RelativePath $SourceRoot $file.FullName
        $targetPath = Resolve-RelativePath $TargetRoot $relativePath
        $script:vortexGuard.AssertPath($targetPath)
        if (Test-Path -LiteralPath $targetPath) {
            $collisions.Add((New-UniversalFinding 'UNI-003' 'clean-deploy-preflight' 'Error' 'Target file already exists; clean deploy will not overwrite files.' $relativePath))
        }
    }

    foreach ($relativePath in @($InstalledStateRelativePath, $LastTransactionRelativePath)) {
        $targetPath = Resolve-RelativePath $TargetRoot $relativePath
        $script:vortexGuard.AssertPath($targetPath)
        if (Test-Path -LiteralPath $targetPath) {
            $collisions.Add((New-UniversalFinding 'UNI-003' 'clean-deploy-preflight' 'Error' 'Target ownership record already exists; clean deploy will not overwrite receipts.' $relativePath))
        }
    }

    if ($collisions.Count -gt 0) {
        return [pscustomobject]@{
            deployed = $false
            state = 'TARGET_NOT_CLEAN'
            transactionId = $null
            copiedFiles = @()
            createdDirectories = @()
            findings = $collisions.ToArray()
        }
    }

    $transactionId = "{0}-{1}" -f ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff')), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
    $copiedFiles = New-Object System.Collections.Generic.List[string]
    $createdDirectories = New-Object System.Collections.Generic.List[string]
    $managedFiles = New-Object System.Collections.Generic.List[object]
    $managedDirectories = New-Object System.Collections.Generic.List[object]

    try {
        Ensure-Directory -Path $TargetRoot -CreatedDirectories $createdDirectories

        foreach ($directory in $sourceDirectories) {
            $relativePath = Get-RelativePath $SourceRoot $directory.FullName
            $targetPath = Resolve-RelativePath $TargetRoot $relativePath
            Ensure-Directory -Path $targetPath -CreatedDirectories $createdDirectories
            $managedDirectories.Add([pscustomobject]@{
                path = $relativePath
                ownerClass = if ($BackendRecord.backend -eq 'IL2CPP') { 'IL2CPP_OWNED' } else { 'MONO_OWNED' }
            })
        }

        foreach ($file in $sourceFiles) {
            $relativePath = Get-RelativePath $SourceRoot $file.FullName
            $targetPath = Resolve-RelativePath $TargetRoot $relativePath
            $script:vortexGuard.AssertPath($targetPath)
            Ensure-Directory -Path (Split-Path -Parent $targetPath) -CreatedDirectories $createdDirectories
            Copy-Item -LiteralPath $file.FullName -Destination $targetPath
            Remove-ZoneIdentifier $targetPath
            $copiedFiles.Add([System.IO.Path]::GetFullPath($targetPath))
            $managedFiles.Add([pscustomobject]@{
                path = $relativePath
                ownerClass = if ($BackendRecord.backend -eq 'IL2CPP') { 'IL2CPP_OWNED' } else { 'MONO_OWNED' }
                sha256 = Get-Sha256 $targetPath
            })
        }

        $stateDirectory = Resolve-RelativePath $TargetRoot 'FoALoader\state'
        Ensure-Directory -Path $stateDirectory -CreatedDirectories $createdDirectories

        $statePath = Resolve-RelativePath $TargetRoot $InstalledStateRelativePath
        $transactionPath = Resolve-RelativePath $TargetRoot $LastTransactionRelativePath
        $managedFiles.Add([pscustomobject]@{ path = $InstalledStateRelativePath.Replace('\', '/'); ownerClass = 'COMMON_OWNED'; sha256 = $null })
        $managedFiles.Add([pscustomobject]@{ path = $LastTransactionRelativePath.Replace('\', '/'); ownerClass = 'COMMON_OWNED'; sha256 = $null })

        $installedState = [pscustomobject]@{
            schemaVersion = 'foa-loader-installed-state-v1'
            package = $Manifest.package
            version = $Manifest.version
            backend = $BackendRecord.backend
            backendId = $BackendRecord.id
            targetGame = $Manifest.targetGame
            targetRuntime = $BackendRecord.runtime
            installedAtUtc = [DateTime]::UtcNow.ToString('o')
            transactionId = $transactionId
            sourcePackageManifest = $UniversalManifestRelativePath
            sourceBackendManifest = $BackendRecord.manifest
            sourceCommit = $Manifest.sourceCommit
            installMode = 'clean-deploy'
            rollbackPolicy = 'copy-only clean deploy; no existing files overwritten; partial copy is deleted on copy failure'
            detectorBefore = $DetectorBefore
            managedFiles = $managedFiles.ToArray()
            managedDirectories = $managedDirectories.ToArray()
        }

        $lastTransaction = [pscustomobject]@{
            schemaVersion = 'foa-loader-transaction-v1'
            package = $Manifest.package
            version = $Manifest.version
            transactionId = $transactionId
            mode = 'Deploy'
            backend = $BackendRecord.backend
            backendId = $BackendRecord.id
            state = 'COMPLETED'
            startedAtUtc = [DateTime]::UtcNow.ToString('o')
            completedAtUtc = [DateTime]::UtcNow.ToString('o')
            detectorBefore = $DetectorBefore
            copiedFileCount = $copiedFiles.Count
            rollbackPolicy = 'clean deploy copied no pre-existing files; use the separate verified-backup migration workflow to switch backends'
        }

        $script:vortexGuard.AssertPath($statePath)
        $script:vortexGuard.AssertPath($transactionPath)
        $installedState | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $statePath -Encoding UTF8
        $lastTransaction | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $transactionPath -Encoding UTF8

        return [pscustomobject]@{
            deployed = $true
            state = 'DEPLOYED'
            transactionId = $transactionId
            copiedFiles = @($copiedFiles | ForEach-Object { Get-RelativePath $TargetRoot $_ })
            createdDirectories = @($createdDirectories | ForEach-Object { Get-RelativePath $TargetRoot $_ })
            findings = @()
        }
    } catch {
        Undo-CleanDeployFiles -CopiedFiles $copiedFiles -CreatedDirectories $createdDirectories
        throw
    }
}

function New-OperationResult {
    param(
        [string] $Status,
        [string] $Action,
        [string] $Reason,
        [bool] $CanDeploy,
        [string] $DeploymentRootPath,
        [string] $PackageRootPath,
        [string] $BackendId,
        [object] $BackendRecord,
        [object] $Detector,
        [object[]] $Findings,
        [object] $DeployResult
    )

    [pscustomobject]@{
        schemaVersion = 'foa-universal-loader-operation-v1'
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        mode = $Mode
        requestedBackend = $Backend
        selectedBackendId = $BackendId
        selectedBackend = if ($null -ne $BackendRecord) { $BackendRecord.backend } else { $null }
        status = $Status
        action = $Action
        reason = $Reason
        canDeploy = $CanDeploy
        deploymentRoot = $DeploymentRootPath
        packageRoot = $PackageRootPath
        detector = $Detector
        deployResult = $DeployResult
        findings = $Findings
    }
}

$result = $null
$shouldThrow = $false
$throwMessage = $null

try {
    $deploymentRootPath = (Resolve-Path -LiteralPath $DeploymentRoot).Path
    $vortexState = [FoALoader.Integration.VortexDeployment]::Inspect($deploymentRootPath)
    $script:vortexGuard = New-Object FoALoader.Integration.DeploymentGuard($deploymentRootPath)
    if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
        $PackageRoot = Resolve-PackageRootFromScriptRoot
    }
    $packageRootPath = (Resolve-Path -LiteralPath $PackageRoot).Path

    $manifestPath = Join-Path $packageRootPath $UniversalManifestRelativePath
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "FoA universal manifest was not found: $manifestPath"
    }

    $manifest = Read-JsonFile $manifestPath
    if ($manifest.schemaVersion -ne 'foa-universal-loader-manifest-v1') {
        throw "Unexpected FoA universal manifest schema: $($manifest.schemaVersion)"
    }
    if ($manifest.activationModel -ne 'EXACTLY_ONE_BACKEND_ACTIVE') {
        throw "Unexpected FoA universal activation model: $($manifest.activationModel)"
    }

    $detectorPath = Resolve-RelativePath $packageRootPath $manifest.runtimeDetector
    if (-not (Test-Path -LiteralPath $detectorPath -PathType Leaf)) {
        $detectorPath = Join-Path $PSScriptRoot 'Invoke-FoALoaderRuntimeDetector.ps1'
    }
    if (-not (Test-Path -LiteralPath $detectorPath -PathType Leaf)) {
        throw "FoA runtime detector was not found."
    }

    $detector = (& $detectorPath -GameRoot $deploymentRootPath -AsJson) | ConvertFrom-Json
    $backendId = Get-UniversalBackendId -RequestedBackend $Backend -Runtime ([string] $detector.runtime)
    $backendRecord = Get-BackendRecord -Manifest $manifest -BackendId $backendId
    $findings = New-Object System.Collections.Generic.List[object]
    $canDeploy = $false
    $action = 'REFUSE_MUTATION'
    $status = 'REFUSED'
    $reason = 'No safe universal loader action was selected.'

    if ($null -eq $backendRecord) {
        $findings.Add((New-UniversalFinding 'UNI-001' 'backend-selection' 'Error' 'No packaged backend matches the requested backend and detected runtime.' $backendId))
        $status = 'BACKEND_SELECTION_FAILED'
        $reason = 'The requested backend cannot be mapped to a packaged lane.'
    } elseif ($detector.runtime -ne $backendRecord.backend) {
        $findings.Add((New-UniversalFinding 'UNI-002' 'runtime-selection' 'Error' "Detected runtime '$($detector.runtime)' does not match selected backend '$($backendRecord.backend)'." $deploymentRootPath))
        $status = 'RUNTIME_BACKEND_MISMATCH_REFUSED'
        $reason = 'The selected backend does not match the detected game runtime.'
    } elseif ($detector.loaderState -eq 'NO_LOADER') {
        $canDeploy = $true
        $status = 'READY_TO_DEPLOY'
        $action = if ($backendRecord.backend -eq 'IL2CPP') { 'DEPLOY_IL2CPP_CANDIDATE' } else { 'DEPLOY_MONO_CANDIDATE' }
        $reason = 'Detected a clean game root with no active loader.'
    } elseif (($detector.loaderState -eq 'FOA_LOADER_MONO' -and $backendRecord.backend -eq 'Mono') -or
        ($detector.loaderState -eq 'FOA_LOADER_IL2CPP' -and $backendRecord.backend -eq 'IL2CPP')) {
        $status = 'ALREADY_ACTIVE'
        $action = if ($backendRecord.backend -eq 'IL2CPP') { 'VALIDATE_OR_REPAIR_IL2CPP_ONLY' } else { 'VALIDATE_OR_REPAIR_MONO_ONLY' }
        $reason = 'The selected backend is already active; this guarded universal script does not overwrite it.'
    } elseif ($detector.loaderState -eq 'FOA_LOADER_MONO' -or $detector.loaderState -eq 'FOA_LOADER_IL2CPP') {
        $status = 'MIGRATION_GUARD_REFUSED'
        $action = 'REQUIRE_CONFIRMED_MIGRATION_WITH_ROLLBACK'
        $reason = 'An opposite FoA Loader backend is active. Select Back Up Loader, then Validate Backup, then Migrate Backend. Deploy does not switch backends.'
        $findings.Add((New-UniversalFinding 'UNI-004' 'migration-guard' 'Error' $reason 'FoALoader/state'))
    } elseif ($detector.loaderState -eq 'KNOWN_STOCK_BEPINEX5' -or $detector.loaderState -eq 'KNOWN_STOCK_BEPINEX6') {
        $status = 'ADOPTION_GUARD_REFUSED'
        $action = 'REQUIRE_CONFIRMED_STOCK_ADOPTION_WITH_BACKUP'
        $reason = 'A stock BepInEx install is present without FoA ownership records. Adoption is refused by this first universal framework.'
    } else {
        $status = 'UNSAFE_STATE_REFUSED'
        $action = 'REFUSE_MUTATION'
        $reason = "Loader state '$($detector.loaderState)' is not safe for automatic deployment."
    }

    $deployResult = $null
    if ($canDeploy) {
        # A read-only plan must not advertise readiness for a linked destination
        # or a missing file that Vortex still owns according to its manifest.
        $planRoot = Resolve-RelativePath $packageRootPath "FoALoader/backends/$($backendRecord.id)"
        foreach ($file in Get-ChildItem -LiteralPath $planRoot -File -Recurse) {
            $relative = Get-RelativePath $planRoot $file.FullName
            if ($relative -eq 'changelog.txt' -or $relative -like 'FoALoader/scripts/*') { continue }
            $script:vortexGuard.AssertPath((Resolve-RelativePath $deploymentRootPath $relative))
        }
        foreach ($relative in @($InstalledStateRelativePath,$LastTransactionRelativePath)) {
            $script:vortexGuard.AssertPath((Resolve-RelativePath $deploymentRootPath $relative))
        }
    }
    if ($Mode -eq 'Deploy') {
        if (-not $canDeploy) {
            $shouldThrow = $true
            $throwMessage = $reason
        } else {
            # Backend activation must only inspect/copy the selected backend payload. The
            # universal package may itself be extracted into the game root, so allowing a
            # manifest root of '.' here would treat package wrappers as game-file collisions.
            $expectedBackendRoot = "FoALoader\backends\$($backendRecord.id)"
            $sourceRoot = Resolve-RelativePath $packageRootPath $expectedBackendRoot
            if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) {
                throw "Selected backend payload root was not found: $sourceRoot"
            }
            $deployResult = Invoke-CleanBackendDeploy -SourceRoot $sourceRoot -TargetRoot $deploymentRootPath -Manifest $manifest -BackendRecord $backendRecord -DetectorBefore $detector
            if ($deployResult.deployed) {
                $status = 'DEPLOYED'
                $action = if ($backendRecord.backend -eq 'IL2CPP') { 'DEPLOYED_IL2CPP_CANDIDATE' } else { 'DEPLOYED_MONO_CANDIDATE' }
                $reason = 'Backend payload deployed with ownership receipts.'
            } else {
                $status = $deployResult.state
                $action = 'REFUSE_MUTATION'
                $reason = 'Clean deploy preflight found existing target files.'
                foreach ($finding in $deployResult.findings) {
                    $findings.Add($finding)
                }
                $shouldThrow = $true
                $throwMessage = $reason
            }
        }
    }

    $result = New-OperationResult -Status $status -Action $action -Reason $reason -CanDeploy $canDeploy -DeploymentRootPath $deploymentRootPath -PackageRootPath $packageRootPath -BackendId $backendId -BackendRecord $backendRecord -Detector $detector -Findings $findings.ToArray() -DeployResult $deployResult
    $result | Add-Member -NotePropertyName vortex -NotePropertyValue $vortexState
} catch {
    $result = [pscustomobject]@{
        schemaVersion = 'foa-universal-loader-operation-v1'
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        mode = $Mode
        requestedBackend = $Backend
        status = 'FAILED'
        action = 'REFUSE_MUTATION'
        reason = $_.Exception.Message
        canDeploy = $false
        findings = @((New-UniversalFinding 'UNI-000' 'universal-loader' 'Error' $_.Exception.Message $DeploymentRoot))
    }
    $shouldThrow = $true
    $throwMessage = $_.Exception.Message
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if ($shouldThrow -and -not $NoThrow) {
    throw $throwMessage
}
