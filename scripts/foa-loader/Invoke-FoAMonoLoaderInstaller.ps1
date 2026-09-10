[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $PackageRoot,

    [ValidateSet('Check', 'Repair', 'Deploy', 'Unblock', 'OrganizeLogs', 'CleanDiagnostics', 'Uninstall')]
    [string] $Mode = 'Check',

    [string] $HealthScriptPath,

    [string] $SimulateFailureAfterPath,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')
$script:vortexGuard = $null

$FoALogRootRelativePath = 'FoALoader\logs'
$FoADiagnosticArchiveRootRelativePath = 'FoALoader\archives\diagnostics'
$InstallerLogRelativePath = 'FoALoader\logs\installer\FoALoader.installer.log'
$FoAStateRootRelativePath = 'FoALoader\state'
$ToolScriptRootRelativePath = 'FoALoader\scripts'
$InstalledStateRelativePath = 'FoALoader\state\FoALoader.installed-state.json'
$LastTransactionRelativePath = 'FoALoader\state\FoALoader.last-transaction.json'

function New-InstallerFinding {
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

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Resolve-HealthScriptPath {
    param([string] $Root)

    if (-not [string]::IsNullOrWhiteSpace($HealthScriptPath)) {
        return (Resolve-Path -LiteralPath $HealthScriptPath).Path
    }

    $candidates = @(
        (Join-Path (Join-Path $Root $ToolScriptRootRelativePath) 'Test-FoAMonoLoaderDeployment.ps1'),
        (Join-Path $Root 'Test-FoAMonoLoaderDeployment.ps1'),
        (Join-Path $PSScriptRoot 'Test-FoAMonoLoaderDeployment.ps1')
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "Deployment health script was not found."
}

function Resolve-PackageRootFromScriptRoot {
    $scriptRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
    $scriptDirectory = Split-Path -Leaf $scriptRoot
    $toolDirectory = Split-Path -Parent $scriptRoot
    $toolDirectoryName = Split-Path -Leaf $toolDirectory
    if ([string]::Equals($scriptDirectory, 'scripts', [StringComparison]::OrdinalIgnoreCase) -and
        [string]::Equals($toolDirectoryName, 'FoALoader', [StringComparison]::OrdinalIgnoreCase)) {
        return (Split-Path -Parent $toolDirectory)
    }

    return $scriptRoot
}

function Invoke-DeploymentHealth {
    param(
        [string] $Root,
        [string] $ScriptPath
    )

    $json = & $ScriptPath -DeploymentRoot $Root -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Read-PackageManifest {
    param([string] $Root)

    $manifestPath = Join-Path $Root 'FoALoader.manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "FoALoader.manifest.json was not found in package source: $Root"
    }

    Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
}

function Write-InstallerLog {
    param(
        [string] $Root,
        [string] $Message
    )

    $logPath = Join-Path $Root $InstallerLogRelativePath
    $script:vortexGuard.AssertPath($logPath)
    $logDirectory = Split-Path -Parent $logPath
    if (-not (Test-Path -LiteralPath $logDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    }

    $line = "$(Get-Date -Format o) $Message"
    Add-Content -LiteralPath $logPath -Value $line
    $logPath
}

function Get-RelativeInstallerPath {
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

    $fullPath
}

function Normalize-InstallerRelativePath {
    param([string] $Path)

    ([string] $Path).Replace('\', '/').TrimStart('/')
}

function Resolve-InstallerRelativePath {
    param(
        [string] $Root,
        [string] $RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        throw 'Manifest path is empty.'
    }

    $normalized = ([string] $RelativePath).Replace('/', [System.IO.Path]::DirectorySeparatorChar).TrimStart([char[]] @('\', '/'))
    if ([System.IO.Path]::IsPathRooted($normalized)) {
        throw "Manifest path is rooted: $RelativePath"
    }

    $segments = @($normalized -split '[\\/]') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    if (@($segments | Where-Object { $_ -eq '..' }).Count -gt 0) {
        throw "Manifest path escapes the deployment root: $RelativePath"
    }

    $rootPath = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $Root $normalized))
    $prefix = $rootPath + [System.IO.Path]::DirectorySeparatorChar
    if (-not $candidate.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Manifest path escapes the deployment root: $RelativePath"
    }

    $candidate
}

function Get-RelativeInstallerPathFromFull {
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

    $fullPath
}

function New-InstallerTransaction {
    param(
        [string] $Root,
        [string] $Mode
    )

    $transactionId = "{0}-{1}" -f ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff')), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
    $transactionRoot = Join-Path (Join-Path $Root $FoAStateRootRelativePath) "transactions\$transactionId"
    $script:vortexGuard.AssertPath($transactionRoot)
    $tempRoot = Join-Path $transactionRoot 'staged'
    $backupRoot = Join-Path $transactionRoot 'backup'
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

    [pscustomobject]@{
        id = $transactionId
        mode = $Mode
        root = $transactionRoot
        tempRoot = $tempRoot
        backupRoot = $backupRoot
        operations = (New-Object System.Collections.Generic.List[object])
    }
}

function New-TransactionArtifactPath {
    param(
        [object] $Transaction,
        [string] $RelativePath,
        [string] $Suffix
    )

    $safeName = (Normalize-InstallerRelativePath $RelativePath) -replace '[^A-Za-z0-9._-]', '_'
    if ($safeName.Length -gt 120) {
        $safeName = $safeName.Substring($safeName.Length - 120)
    }

    $index = $Transaction.operations.Count
    $root = $Transaction.PSObject.Properties[$Suffix].Value
    Join-Path $root ("{0:D4}-{1}" -f $index, $safeName)
}

function Get-UniqueLogDestination {
    param(
        [string] $Root,
        [string] $Category,
        [System.IO.FileInfo] $Source
    )

    $logDirectory = Join-Path (Join-Path $Root $FoALogRootRelativePath) $Category
    $script:vortexGuard.AssertPath($logDirectory)
    if (-not (Test-Path -LiteralPath $logDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    }

    $candidate = Join-Path $logDirectory $Source.Name
    if (-not (Test-Path -LiteralPath $candidate)) {
        return $candidate
    }

    $stamp = $Source.LastWriteTimeUtc.ToString('yyyyMMdd-HHmmssfff')
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($Source.Name)
    $extension = [System.IO.Path]::GetExtension($Source.Name)
    $candidate = Join-Path $logDirectory "$baseName-$stamp$extension"
    $index = 1
    while (Test-Path -LiteralPath $candidate) {
        $candidate = Join-Path $logDirectory "$baseName-$stamp-$index$extension"
        $index++
    }

    $candidate
}

function Move-FoALoaderLogs {
    param([string] $Root)

    $actions = New-Object System.Collections.Generic.List[object]
    $knownLogSets = @(
        [pscustomobject]@{ Category = 'installer'; Filter = 'FoALoader.installer.log' },
        [pscustomobject]@{ Category = 'bootstrap'; Filter = 'FoALoader.bootstrap.log' },
        [pscustomobject]@{ Category = 'bootstrap'; Filter = 'preloader_*.log' },
        [pscustomobject]@{ Category = 'doorstop'; Filter = 'doorstop*.log' },
        [pscustomobject]@{ Category = 'doorstop'; Filter = 'output_log*.txt' }
    )

    foreach ($set in $knownLogSets) {
        $files = @(Get-ChildItem -LiteralPath $Root -Filter $set.Filter -File -ErrorAction SilentlyContinue)
        foreach ($file in $files) {
            $script:vortexGuard.AssertPath($file.FullName)
            $destination = Get-UniqueLogDestination -Root $Root -Category $set.Category -Source $file
            if ([string]::Equals($file.FullName, $destination, [StringComparison]::OrdinalIgnoreCase)) {
                continue
            }

            $script:vortexGuard.AssertPath($destination)
            Move-Item -LiteralPath $file.FullName -Destination $destination -Force
            $actions.Add([pscustomobject]@{
                action = 'organized-log'
                category = $set.Category
                path = Get-RelativeInstallerPath $Root $file.FullName
                destination = Get-RelativeInstallerPath $Root $destination
                copied = $false
            })
        }
    }

    $actions.ToArray()
}

function New-DiagnosticArchiveRoot {
    param([string] $Root)

    $archiveRoot = Join-Path (Join-Path $Root $FoADiagnosticArchiveRootRelativePath) ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssZ'))
    $index = 1
    $candidate = $archiveRoot
    while (Test-Path -LiteralPath $candidate) {
        $candidate = "$archiveRoot-$index"
        $index++
    }

    $script:vortexGuard.AssertPath($candidate)
    New-Item -ItemType Directory -Path $candidate -Force | Out-Null
    $candidate
}

function Get-UniqueDiagnosticArchiveDestination {
    param(
        [string] $ArchiveRoot,
        [string] $Category,
        [string] $RelativePath
    )

    $safeRelativePath = (Normalize-InstallerRelativePath $RelativePath) -replace '/', [System.IO.Path]::DirectorySeparatorChar
    $candidate = Join-Path (Join-Path $ArchiveRoot $Category) $safeRelativePath
    $destinationDirectory = Split-Path -Parent $candidate
    $script:vortexGuard.AssertPath($destinationDirectory)
    if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
    }

    if (-not (Test-Path -LiteralPath $candidate)) {
        return $candidate
    }

    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($candidate)
    $extension = [System.IO.Path]::GetExtension($candidate)
    $parent = Split-Path -Parent $candidate
    $index = 1
    do {
        $candidate = Join-Path $parent "$baseName-$index$extension"
        $index++
    } while (Test-Path -LiteralPath $candidate)

    $candidate
}

function Move-DiagnosticArtifact {
    param(
        [string] $Root,
        [string] $ArchiveRoot,
        [System.IO.FileInfo] $File,
        [string] $Category,
        [System.Collections.Generic.List[object]] $Actions
    )

    if ($null -eq $File -or -not (Test-Path -LiteralPath $File.FullName -PathType Leaf)) {
        return
    }

    $relativePath = Get-RelativeInstallerPath $Root $File.FullName
    $script:vortexGuard.AssertPath($File.FullName)
    $destination = Get-UniqueDiagnosticArchiveDestination -ArchiveRoot $ArchiveRoot -Category $Category -RelativePath $relativePath
    $script:vortexGuard.AssertPath($destination)
    Move-Item -LiteralPath $File.FullName -Destination $destination -Force
    $Actions.Add([pscustomobject]@{
        action = 'archived-diagnostic'
        category = $Category
        path = $relativePath
        destination = Get-RelativeInstallerPath $Root $destination
        copied = $false
    })
}

function Invoke-CleanDiagnosticState {
    param([string] $Root)

    $actions = New-Object System.Collections.Generic.List[object]
    $archiveRoot = $null

    function Ensure-ArchiveRoot {
        if ([string]::IsNullOrWhiteSpace($script:cleanDiagnosticArchiveRoot)) {
            $script:cleanDiagnosticArchiveRoot = New-DiagnosticArchiveRoot $Root
        }

        $script:cleanDiagnosticArchiveRoot
    }

    $script:cleanDiagnosticArchiveRoot = $null

    $rootLogSets = @(
        [pscustomobject]@{ Category = 'legacy-root-logs'; Filter = 'FoALoader.installer.log' },
        [pscustomobject]@{ Category = 'legacy-root-logs'; Filter = 'FoALoader.bootstrap.log' },
        [pscustomobject]@{ Category = 'legacy-root-logs'; Filter = 'preloader_*.log' },
        [pscustomobject]@{ Category = 'legacy-root-logs'; Filter = 'doorstop*.log' },
        [pscustomobject]@{ Category = 'legacy-root-logs'; Filter = 'output_log*.txt' }
    )

    foreach ($set in $rootLogSets) {
        foreach ($file in @(Get-ChildItem -LiteralPath $Root -Filter $set.Filter -File -ErrorAction SilentlyContinue)) {
            $archiveRoot = Ensure-ArchiveRoot
            Move-DiagnosticArtifact -Root $Root -ArchiveRoot $archiveRoot -File $file -Category $set.Category -Actions $actions
        }
    }

    $doorstopLogRoot = Join-Path (Join-Path $Root $FoALogRootRelativePath) 'doorstop'
    if (Test-Path -LiteralPath $doorstopLogRoot -PathType Container) {
        $doorstopSpam = @(
            Get-ChildItem -LiteralPath $doorstopLogRoot -File -Filter 'doorstop*.log' -ErrorAction SilentlyContinue
            Get-ChildItem -LiteralPath $doorstopLogRoot -File -Filter 'output_log*.txt' -ErrorAction SilentlyContinue
        )
        foreach ($file in $doorstopSpam) {
            $archiveRoot = Ensure-ArchiveRoot
            Move-DiagnosticArtifact -Root $Root -ArchiveRoot $archiveRoot -File $file -Category 'doorstop-spam' -Actions $actions
        }
    }

    $supportBundleRoot = Join-Path $Root 'FoALoader\support-bundles'
    if (Test-Path -LiteralPath $supportBundleRoot -PathType Container) {
        $oldBundles = @(Get-ChildItem -LiteralPath $supportBundleRoot -File -Filter 'FoALoaderSupport_*.zip' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -Skip 1)
        foreach ($file in $oldBundles) {
            $archiveRoot = Ensure-ArchiveRoot
            Move-DiagnosticArtifact -Root $Root -ArchiveRoot $archiveRoot -File $file -Category 'old-support-bundles' -Actions $actions
        }
    }

    $reportRoot = Join-Path $Root 'FoALoader\reports'
    if (Test-Path -LiteralPath $reportRoot -PathType Container) {
        $quarantineRoot = Join-Path $reportRoot 'quarantine'
        $quarantinePrefix = [System.IO.Path]::GetFullPath($quarantineRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        $staleReports = @([FoALoader.Integration.WindowsLinks]::EnumeratePhysicalFiles($reportRoot) | ForEach-Object { Get-Item -LiteralPath $_ } | Where-Object { $_.Extension -in @('.json','.csv','.txt') } |
            Where-Object {
                $fullPath = [System.IO.Path]::GetFullPath($_.FullName)
                -not $fullPath.StartsWith($quarantinePrefix, [StringComparison]::OrdinalIgnoreCase) -and
                $_.Name -notmatch '_latest\.(json|csv|txt)$'
            })

        foreach ($file in $staleReports) {
            $archiveRoot = Ensure-ArchiveRoot
            Move-DiagnosticArtifact -Root $Root -ArchiveRoot $archiveRoot -File $file -Category 'stale-reports' -Actions $actions
        }
    }

    if ([string]::IsNullOrWhiteSpace($script:cleanDiagnosticArchiveRoot)) {
        $actions.Add([pscustomobject]@{
            action = 'clean-diagnostics-noop'
            path = $FoADiagnosticArchiveRootRelativePath.Replace('\', '/')
            copied = $false
        })
    }

    $actions.ToArray()
}

function Write-InstallerTransactionRecord {
    param(
        [string] $Root,
        [object] $Record
    )

    $recordPath = Resolve-InstallerRelativePath $Root $LastTransactionRelativePath
    $script:vortexGuard.AssertPath($recordPath)
    $recordDirectory = Split-Path -Parent $recordPath
    if (-not (Test-Path -LiteralPath $recordDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $recordDirectory -Force | Out-Null
    }

    $Record | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $recordPath -Encoding UTF8
    $recordPath
}

function Write-InstalledState {
    param(
        [string] $Root,
        [object] $Manifest,
        [string] $TransactionId
    )

    $statePath = Resolve-InstallerRelativePath $Root $InstalledStateRelativePath
    $script:vortexGuard.AssertPath($statePath)
    $stateDirectory = Split-Path -Parent $statePath
    if (-not (Test-Path -LiteralPath $stateDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
    }

    $managedFiles = New-Object System.Collections.Generic.List[object]
    $manifestPath = Resolve-InstallerRelativePath $Root 'FoALoader.manifest.json'
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $managedFiles.Add([pscustomobject]@{
            path = 'FoALoader.manifest.json'
            sha256 = Get-Sha256 $manifestPath
        })
    }

    foreach ($entry in @($Manifest.files)) {
        $relativePath = Normalize-InstallerRelativePath $entry.path
        $managedFiles.Add([pscustomobject]@{
            path = $relativePath
            sha256 = $entry.sha256
        })
    }

    $managedDirectories = @($Manifest.directories | ForEach-Object {
        [pscustomobject]@{
            path = Normalize-InstallerRelativePath $_.path
        }
    })

    $state = [pscustomobject]@{
        schemaVersion = 'foa-loader-installed-state-v1'
        package = $Manifest.package
        version = $Manifest.version
        targetGame = $Manifest.targetGame
        targetRuntime = $Manifest.targetRuntime
        sourceCommit = $Manifest.sourceCommit
        installedAtUtc = [DateTime]::UtcNow.ToString('o')
        transactionId = $TransactionId
        managedFiles = $managedFiles.ToArray()
        managedDirectories = $managedDirectories
    }

    $state | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $statePath -Encoding UTF8
    $statePath
}

function Invoke-InstallerTransactionRollback {
    param(
        [string] $Root,
        [object] $Transaction
    )

    $rollbackActions = New-Object System.Collections.Generic.List[object]
    for ($index = $Transaction.operations.Count - 1; $index -ge 0; $index--) {
        $operation = $Transaction.operations[$index]
        try {
            $script:vortexGuard.AssertPath($operation.target)
            if ($operation.kind -eq 'created-file') {
                if (Test-Path -LiteralPath $operation.target -PathType Leaf) {
                    Remove-Item -LiteralPath $operation.target -Force
                }

                $rollbackActions.Add([pscustomobject]@{
                    action = 'rollback-removed-created-file'
                    path = $operation.path
                    copied = $false
                })
            } elseif ($operation.kind -eq 'replaced-file') {
                if (Test-Path -LiteralPath $operation.backup -PathType Leaf) {
                    $targetDirectory = Split-Path -Parent $operation.target
                    if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
                        New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
                    }

                    $backupLeafName = (Split-Path -Leaf $operation.backup) -replace '[^A-Za-z0-9._-]', '_'
                    $restoreSourcePath = Join-Path $Transaction.tempRoot ("rollback-restore-{0:D4}-{1}" -f $index, $backupLeafName)
                    Copy-Item -LiteralPath $operation.backup -Destination $restoreSourcePath -Force

                    if (Test-Path -LiteralPath $operation.target -PathType Leaf) {
                        $rollbackBackupPath = Join-Path $Transaction.backupRoot ("rollback-current-{0:D4}-{1}" -f $index, $backupLeafName)
                        [System.IO.File]::Replace($restoreSourcePath, $operation.target, $rollbackBackupPath, $true)
                    } else {
                        Move-Item -LiteralPath $restoreSourcePath -Destination $operation.target -Force
                    }
                }

                $rollbackActions.Add([pscustomobject]@{
                    action = 'rollback-restored-backup'
                    path = $operation.path
                    copied = $false
                })
            } elseif ($operation.kind -eq 'created-directory') {
                if (Test-Path -LiteralPath $operation.target -PathType Container) {
                    $children = @(Get-ChildItem -LiteralPath $operation.target -Force -ErrorAction SilentlyContinue)
                    if ($children.Count -eq 0) {
                        Remove-Item -LiteralPath $operation.target -Force
                        $rollbackActions.Add([pscustomobject]@{
                            action = 'rollback-removed-created-directory'
                            path = $operation.path
                            copied = $false
                        })
                    } else {
                        $rollbackActions.Add([pscustomobject]@{
                            action = 'rollback-preserved-nonempty-directory'
                            path = $operation.path
                            copied = $false
                        })
                    }
                }
            }
        } catch {
            $rollbackActions.Add([pscustomobject]@{
                action = 'rollback-error'
                path = $operation.path
                message = $_.Exception.Message
                copied = $false
            })
        }
    }

    $rollbackActions.ToArray()
}

function Copy-TransactionalFile {
    param(
        [string] $SourceRoot,
        [string] $TargetRoot,
        [string] $RelativePath,
        [string] $ExpectedSha256,
        [bool] $OnlyWhenMissingOrMismatched,
        [object] $Transaction
    )

    $normalizedPath = Normalize-InstallerRelativePath $RelativePath
    $sourcePath = Resolve-InstallerRelativePath $SourceRoot $normalizedPath
    $targetPath = Resolve-InstallerRelativePath $TargetRoot $normalizedPath
    $script:vortexGuard.AssertPath($targetPath)

    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        return [pscustomobject]@{
            action = 'source-missing'
            path = $normalizedPath
            copied = $false
        }
    }

    $needsCopy = -not (Test-Path -LiteralPath $targetPath -PathType Leaf)
    if (-not $needsCopy -and $OnlyWhenMissingOrMismatched) {
        $expectedHash = if ([string]::IsNullOrWhiteSpace($ExpectedSha256)) { Get-Sha256 $sourcePath } else { $ExpectedSha256 }
        $needsCopy = (Get-Sha256 $targetPath) -ne $expectedHash
    } elseif (-not $OnlyWhenMissingOrMismatched) {
        $needsCopy = $true
    }

    if (-not $needsCopy) {
        return [pscustomobject]@{
            action = 'unchanged'
            path = $normalizedPath
            copied = $false
        }
    }

    $targetDirectory = Split-Path -Parent $targetPath
    if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
        $Transaction.operations.Add([pscustomobject]@{
            kind = 'created-directory'
            path = Normalize-InstallerRelativePath (Get-RelativeInstallerPathFromFull $TargetRoot $targetDirectory)
            target = $targetDirectory
        })
    }

    $stagedPath = New-TransactionArtifactPath $Transaction $normalizedPath 'tempRoot'
    Copy-Item -LiteralPath $sourcePath -Destination $stagedPath -Force
    $sourceHash = Get-Sha256 $sourcePath

    if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
        $backupPath = New-TransactionArtifactPath $Transaction $normalizedPath 'backupRoot'
        [System.IO.File]::Replace($stagedPath, $targetPath, $backupPath, $true)
        $Transaction.operations.Add([pscustomobject]@{
            kind = 'replaced-file'
            path = $normalizedPath
            target = $targetPath
            backup = $backupPath
            sha256 = $sourceHash
        })
    } else {
        Move-Item -LiteralPath $stagedPath -Destination $targetPath -Force
        $Transaction.operations.Add([pscustomobject]@{
            kind = 'created-file'
            path = $normalizedPath
            target = $targetPath
            sha256 = $sourceHash
        })
    }

    if (-not [string]::IsNullOrWhiteSpace($SimulateFailureAfterPath) -and
        [string]::Equals($normalizedPath, (Normalize-InstallerRelativePath $SimulateFailureAfterPath), [StringComparison]::OrdinalIgnoreCase)) {
        throw "Simulated transactional failure after $normalizedPath."
    }

    [pscustomobject]@{
        action = 'copied'
        path = $normalizedPath
        copied = $true
        transactional = $true
    }
}

function Copy-ManifestFiles {
    param(
        [string] $SourceRoot,
        [string] $TargetRoot,
        [object] $Manifest,
        [bool] $OnlyWhenMissingOrMismatched
    )

    $actions = New-Object System.Collections.Generic.List[object]
    $findings = New-Object System.Collections.Generic.List[object]
    $transactionMode = if ($OnlyWhenMissingOrMismatched) { 'Repair' } else { 'Deploy' }
    foreach ($path in @('FoALoader.manifest.json', $InstalledStateRelativePath, $LastTransactionRelativePath) + @($Manifest.files | ForEach-Object { $_.path })) {
        $script:vortexGuard.AssertPath((Resolve-InstallerRelativePath $TargetRoot $path))
    }
    $transaction = New-InstallerTransaction -Root $TargetRoot -Mode $transactionMode

    try {
        $manifestAction = Copy-TransactionalFile `
            -SourceRoot $SourceRoot `
            -TargetRoot $TargetRoot `
            -RelativePath 'FoALoader.manifest.json' `
            -ExpectedSha256 (Get-Sha256 (Resolve-InstallerRelativePath $SourceRoot 'FoALoader.manifest.json')) `
            -OnlyWhenMissingOrMismatched:$OnlyWhenMissingOrMismatched `
            -Transaction $transaction
        $actions.Add($manifestAction)

        foreach ($entry in @($Manifest.directories)) {
            $normalizedPath = Normalize-InstallerRelativePath $entry.path
            $targetPath = Resolve-InstallerRelativePath $TargetRoot $normalizedPath
            $needsCreate = -not (Test-Path -LiteralPath $targetPath -PathType Container)
            if ($needsCreate) {
                $script:vortexGuard.AssertPath($targetPath)
                New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
                $transaction.operations.Add([pscustomobject]@{
                    kind = 'created-directory'
                    path = $normalizedPath
                    target = $targetPath
                })
            }

            $actions.Add([pscustomobject]@{
                action = if ($needsCreate) { 'created-directory' } else { 'unchanged-directory' }
                path = $normalizedPath
                copied = $needsCreate
            })
        }

        foreach ($entry in @($Manifest.files)) {
            $actions.Add((Copy-TransactionalFile `
                -SourceRoot $SourceRoot `
                -TargetRoot $TargetRoot `
                -RelativePath $entry.path `
                -ExpectedSha256 $entry.sha256 `
                -OnlyWhenMissingOrMismatched:$OnlyWhenMissingOrMismatched `
                -Transaction $transaction))
        }

        $statePath = Write-InstalledState $TargetRoot $Manifest $transaction.id
        $actions.Add([pscustomobject]@{
            action = 'installed-state-written'
            path = Get-RelativeInstallerPathFromFull $TargetRoot $statePath
            copied = $false
            transactionId = $transaction.id
        })

        Write-InstallerTransactionRecord $TargetRoot ([pscustomobject]@{
            schemaVersion = 'foa-loader-installer-transaction-v1'
            transactionId = $transaction.id
            mode = $transaction.mode
            status = 'COMMITTED'
            completedAtUtc = [DateTime]::UtcNow.ToString('o')
            operationCount = $transaction.operations.Count
            actions = $actions.ToArray()
        }) | Out-Null

        if (Test-Path -LiteralPath $transaction.root -PathType Container) {
            $script:vortexGuard.AssertTree($transaction.root)
            Remove-Item -LiteralPath $transaction.root -Recurse -Force
        }
    } catch {
        $errorMessage = $_.Exception.Message
        $rollbackActions = @(Invoke-InstallerTransactionRollback $TargetRoot $transaction)
        foreach ($rollbackAction in $rollbackActions) {
            $actions.Add($rollbackAction)
        }
        $actions.Add([pscustomobject]@{
            action = 'transaction-rolled-back'
            path = $FoAStateRootRelativePath.Replace('\', '/')
            copied = $false
            transactionId = $transaction.id
        })

        Write-InstallerTransactionRecord $TargetRoot ([pscustomobject]@{
            schemaVersion = 'foa-loader-installer-transaction-v1'
            transactionId = $transaction.id
            mode = $transaction.mode
            status = 'ROLLED_BACK'
            error = $errorMessage
            completedAtUtc = [DateTime]::UtcNow.ToString('o')
            operationCount = $transaction.operations.Count
            rollbackActions = $rollbackActions
            actions = $actions.ToArray()
        }) | Out-Null

        if (Test-Path -LiteralPath $transaction.root -PathType Container) {
            $script:vortexGuard.AssertTree($transaction.root)
            Remove-Item -LiteralPath $transaction.root -Recurse -Force
        }

        $findings.Add((New-InstallerFinding 'PKG-001' 'installer-transaction' 'Error' "Transactional repair/deploy failed and rollback was attempted: $errorMessage" $TargetRoot))
    }

    [pscustomobject]@{
        actions = $actions.ToArray()
        findings = $findings.ToArray()
        transactionId = $transaction.id
    }
}

function Invoke-ManagedUninstall {
    param([string] $Root)

    $actions = New-Object System.Collections.Generic.List[object]
    $findings = New-Object System.Collections.Generic.List[object]
    $statePath = Resolve-InstallerRelativePath $Root $InstalledStateRelativePath

    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
        $findings.Add((New-InstallerFinding 'OWN-001' 'ownership-state' 'Warning' 'Installed-state ownership record is missing; safe uninstall will not remove files without ownership evidence.' $InstalledStateRelativePath))
        return [pscustomobject]@{
            actions = $actions.ToArray()
            findings = $findings.ToArray()
        }
    }

    try {
        $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    } catch {
        $findings.Add((New-InstallerFinding 'OWN-001' 'ownership-state' 'Error' "Installed-state ownership record is not valid JSON: $($_.Exception.Message)" $InstalledStateRelativePath))
        return [pscustomobject]@{
            actions = $actions.ToArray()
            findings = $findings.ToArray()
        }
    }

    foreach ($file in @($state.managedFiles)) { $script:vortexGuard.AssertPath((Resolve-InstallerRelativePath $Root $file.path)) }
    foreach ($file in @($state.managedFiles) | Sort-Object { ([string] $_.path).Length } -Descending) {
        $relativePath = Normalize-InstallerRelativePath $file.path
        $targetPath = Resolve-InstallerRelativePath $Root $relativePath
        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
            $actions.Add([pscustomobject]@{
                action = 'already-missing'
                path = $relativePath
                copied = $false
            })
            continue
        }

        $actualHash = Get-Sha256 $targetPath
        if ($actualHash -ne $file.sha256) {
            $findings.Add((New-InstallerFinding 'OWN-001' 'safe-uninstall' 'Warning' "Managed file was modified after install; preserving it instead of deleting it. Expected $($file.sha256), found $actualHash." $relativePath))
            $actions.Add([pscustomobject]@{
                action = 'preserved-modified'
                path = $relativePath
                copied = $false
            })
            continue
        }

        $script:vortexGuard.AssertPath($targetPath)
        Remove-Item -LiteralPath $targetPath -Force
        $actions.Add([pscustomobject]@{
            action = 'removed-owned-file'
            path = $relativePath
            copied = $false
        })
    }

    foreach ($directory in @($state.managedDirectories) | Sort-Object { ([string] $_.path).Length } -Descending) {
        $relativePath = Normalize-InstallerRelativePath $directory.path
        $targetPath = Resolve-InstallerRelativePath $Root $relativePath
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
            continue
        }

        $children = @(Get-ChildItem -LiteralPath $targetPath -Force -ErrorAction SilentlyContinue)
        if ($children.Count -eq 0) {
            $script:vortexGuard.AssertPath($targetPath)
            Remove-Item -LiteralPath $targetPath -Force
            $actions.Add([pscustomobject]@{
                action = 'removed-empty-owned-directory'
                path = $relativePath
                copied = $false
            })
        } else {
            $actions.Add([pscustomobject]@{
                action = 'preserved-nonempty-directory'
                path = $relativePath
                copied = $false
            })
        }
    }

    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $script:vortexGuard.AssertPath($statePath)
        Remove-Item -LiteralPath $statePath -Force
        $actions.Add([pscustomobject]@{
            action = 'removed-installed-state'
            path = $InstalledStateRelativePath.Replace('\', '/')
            copied = $false
        })
    }

    Write-InstallerTransactionRecord $Root ([pscustomobject]@{
        schemaVersion = 'foa-loader-installer-transaction-v1'
        transactionId = "{0}-{1}" -f ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff')), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
        mode = 'Uninstall'
        status = 'COMMITTED'
        completedAtUtc = [DateTime]::UtcNow.ToString('o')
        actions = $actions.ToArray()
    }) | Out-Null

    [pscustomobject]@{
        actions = $actions.ToArray()
        findings = $findings.ToArray()
    }
}

function Clear-ZoneIdentifierStreams {
    param([string] $Root)

    $actions = New-Object System.Collections.Generic.List[object]
    try {
        $streams = [FoALoader.Integration.WindowsLinks]::EnumeratePhysicalFiles($Root) |
            ForEach-Object {
                # A Zone.Identifier belongs to the shared file too; never read or
                # remove it through a linked target or a Vortex ownership claim.
                try { $script:vortexGuard.AssertPath($_); Get-Item -LiteralPath $_ -Stream Zone.Identifier -ErrorAction SilentlyContinue } catch { }
            }

        foreach ($stream in @($streams)) {
            if ($null -eq $stream) {
                continue
            }

            $relativePath = $stream.FileName.Substring($Root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
            try { $script:vortexGuard.AssertPath($stream.FileName) }
            catch {
                $actions.Add([pscustomobject]@{ action='preserved-managed-or-linked'; path=$relativePath; copied=$false; message=$_.Exception.Message })
                continue
            }
            Remove-Item -LiteralPath $stream.FileName -Stream Zone.Identifier -Force
            $actions.Add([pscustomobject]@{
                action = 'unblocked'
                path = $relativePath
                copied = $false
            })
        }
    } catch {
        throw "Zone.Identifier removal failed: $($_.Exception.Message)"
    }

    $actions.ToArray()
}

$defaultPackageRoot = Resolve-PackageRootFromScriptRoot
$package = $defaultPackageRoot
if ($Mode -eq 'Repair' -or $Mode -eq 'Deploy') {
    if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
        $PackageRoot = $defaultPackageRoot
    }
    $package = (Resolve-Path -LiteralPath $PackageRoot).Path
} elseif (-not [string]::IsNullOrWhiteSpace($PackageRoot) -and (Test-Path -LiteralPath $PackageRoot -PathType Container)) {
    $package = (Resolve-Path -LiteralPath $PackageRoot).Path
}

$deployment = [System.IO.Path]::GetFullPath($DeploymentRoot)
if (-not (Test-Path -LiteralPath $deployment -PathType Container)) {
    $finding = New-InstallerFinding 'FOA-001' 'installer-input' 'Error' 'Deployment root does not exist.' $deployment
    $result = [pscustomobject]@{
        status = 'FAIL'
        mode = $Mode
        healthState = 'DEPLOYMENT_INVALID'
        deploymentRoot = $deployment
        packageRoot = $package
        logPath = $null
        logRoot = $null
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        before = $null
        after = $null
        actions = @()
        findings = @($finding)
    }

    if ($AsJson) {
        $result | ConvertTo-Json -Depth 10
    } else {
        Write-Host "FoA Mono Loader installer $Mode status=FAIL healthState=DEPLOYMENT_INVALID"
        Write-Host "[$($finding.severity)] $($finding.code) $($finding.stage) $($finding.path): $($finding.message)"
        $result
    }

    if (-not $NoThrow) {
        throw "FoA Mono Loader installer $Mode failed because the deployment root does not exist."
    }

    return
}

$deployment = (Resolve-Path -LiteralPath $deployment).Path
try {
    $script:vortexGuard = New-Object FoALoader.Integration.DeploymentGuard($deployment)
    $script:vortexGuard.AssertPath((Join-Path $deployment $InstallerLogRelativePath))
} catch {
    $result = [pscustomobject]@{ status='FAIL'; mode=$Mode; healthState='DEPLOYMENT_OWNERSHIP_REVIEW'; deploymentRoot=$deployment; actions=@(); findings=@((New-InstallerFinding 'VTX-001' 'deployment-ownership' 'Error' $_.Exception.Message $deployment)) }
    if ($AsJson) { $result | ConvertTo-Json -Depth 10 } else { $result }
    if (-not $NoThrow) { throw }
    return
}
$healthScript = Resolve-HealthScriptPath $deployment
$findings = New-Object System.Collections.Generic.List[object]
$actions = @()

$before = Invoke-DeploymentHealth $deployment $healthScript
Write-InstallerLog $deployment "mode=$Mode beforeStatus=$($before.status) beforeHealthState=$($before.healthState)" | Out-Null

if ($Mode -eq 'Repair' -or $Mode -eq 'Deploy') {
    try {
        $manifest = Read-PackageManifest $package
        $transactionResult = Copy-ManifestFiles -SourceRoot $package -TargetRoot $deployment -Manifest $manifest -OnlyWhenMissingOrMismatched:($Mode -eq 'Repair')
        $actions = @($transactionResult.actions)
        foreach ($finding in @($transactionResult.findings)) {
            $findings.Add($finding)
        }
        Write-InstallerLog $deployment "mode=$Mode copied=$(@($actions | Where-Object { $_.copied }).Count) source=$package" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'PKG-001' 'installer-repair' 'Error' "Repair/redeploy failed: $($_.Exception.Message)" $package))
        Write-InstallerLog $deployment "mode=$Mode repairError=$($_.Exception.Message)" | Out-Null
    }
} elseif ($Mode -eq 'Uninstall') {
    try {
        $uninstallResult = Invoke-ManagedUninstall $deployment
        $actions = @($uninstallResult.actions)
        foreach ($finding in @($uninstallResult.findings)) {
            $findings.Add($finding)
        }
        Write-InstallerLog $deployment "mode=$Mode removed=$(@($actions | Where-Object { $_.action -eq 'removed-owned-file' }).Count)" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'OWN-001' 'safe-uninstall' 'Error' "Safe uninstall failed: $($_.Exception.Message)" $deployment))
        Write-InstallerLog $deployment "mode=$Mode uninstallError=$($_.Exception.Message)" | Out-Null
    }
} elseif ($Mode -eq 'CleanDiagnostics') {
    try {
        $cleanActions = @(Invoke-CleanDiagnosticState $deployment)
        $actions = @($actions) + $cleanActions
        Write-InstallerLog $deployment "mode=$Mode archivedDiagnostics=$(@($cleanActions | Where-Object { $_.action -eq 'archived-diagnostic' }).Count)" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'PKG-001' 'diagnostic-cleanup' 'Error' "Diagnostic cleanup failed: $($_.Exception.Message)" $deployment))
        Write-InstallerLog $deployment "mode=$Mode cleanDiagnosticsError=$($_.Exception.Message)" | Out-Null
    }
}

if ($Mode -eq 'Repair' -or $Mode -eq 'Deploy' -or $Mode -eq 'Unblock') {
    try {
        $unblockActions = @(Clear-ZoneIdentifierStreams $deployment)
        if ($unblockActions.Count -gt 0) {
            $actions = @($actions) + $unblockActions
        }
        Write-InstallerLog $deployment "mode=$Mode unblocked=$($unblockActions.Count)" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'PKG-001' 'package-zone' 'Error' $_.Exception.Message $deployment))
        Write-InstallerLog $deployment "mode=$Mode unblockError=$($_.Exception.Message)" | Out-Null
    }
}

if ($Mode -eq 'Check' -or $Mode -eq 'Repair' -or $Mode -eq 'Deploy' -or $Mode -eq 'Unblock' -or $Mode -eq 'OrganizeLogs') {
    try {
        $organizeActions = @(Move-FoALoaderLogs $deployment)
        if ($organizeActions.Count -gt 0) {
            $actions = @($actions) + $organizeActions
        }
        Write-InstallerLog $deployment "mode=$Mode organizedLogs=$($organizeActions.Count)" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'PKG-001' 'log-organization' 'Error' "Log organization failed: $($_.Exception.Message)" $deployment))
        Write-InstallerLog $deployment "mode=$Mode organizeLogsError=$($_.Exception.Message)" | Out-Null
    }
}

$after = $null
$healthState = $before.healthState
if ($Mode -eq 'Uninstall') {
    $hasUninstallErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
    $hasUninstallWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0
    if ($hasUninstallErrors) {
        $healthState = 'UNINSTALL_INCOMPLETE'
    } elseif ($hasUninstallWarnings) {
        $healthState = 'UNINSTALL_REVIEW'
    } else {
        $healthState = 'UNINSTALLED'
    }
    Write-InstallerLog $deployment "mode=$Mode afterStatus=SKIPPED afterHealthState=$healthState" | Out-Null
} else {
    $after = Invoke-DeploymentHealth $deployment $healthScript
    $healthState = $after.healthState
    Write-InstallerLog $deployment "mode=$Mode afterStatus=$($after.status) afterHealthState=$healthState" | Out-Null

    foreach ($finding in @($after.findings)) {
        $findings.Add($finding)
    }
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0

$status = 'PASS'
if ($hasErrors) {
    $status = 'FAIL'
} elseif ($hasWarnings) {
    $status = 'WARN'
}

$result = [pscustomobject]@{
    status = $status
    mode = $Mode
    healthState = $healthState
    deploymentRoot = $deployment
    packageRoot = $package
    logPath = (Join-Path $deployment $InstallerLogRelativePath)
    logRoot = (Join-Path $deployment $FoALogRootRelativePath)
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    before = $before
    vortex = $script:vortexGuard.State
    after = $after
    actions = @($actions)
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 10
} else {
    Write-Host "FoA Mono Loader installer $Mode status=$status healthState=$healthState"
    foreach ($finding in $findings.ToArray()) {
        Write-Host "[$($finding.severity)] $($finding.code) $($finding.stage) $($finding.path): $($finding.message)"
    }
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader installer $Mode failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
