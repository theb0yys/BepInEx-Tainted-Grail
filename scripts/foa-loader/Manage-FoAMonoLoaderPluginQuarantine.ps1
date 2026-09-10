[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [ValidateSet('List', 'Restore')]
    [string] $Mode = 'List',

    [string] $QuarantinePath,

    [string] $OutputRoot,

    [switch] $WriteReport,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')

function New-Finding {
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

function New-DirectorySafe {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-Sha256 {
    param([string] $Path)

    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function ConvertTo-RelativeDisplayPath {
    param(
        [string] $Root,
        [string] $Path
    )

    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd([char[]] @('\', '/'))
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    if ([string]::Equals($fullPath.TrimEnd([char[]] @('\', '/')), $fullRoot, [StringComparison]::OrdinalIgnoreCase)) {
        return '.'
    }

    if ($fullPath.StartsWith($fullRoot + [System.IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($fullRoot.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
    }

    $fullPath.Replace('\', '/')
}

function Test-PathInside {
    param(
        [string] $Child,
        [string] $Parent
    )

    $childPath = [System.IO.Path]::GetFullPath($Child).TrimEnd([char[]] @('\', '/'))
    $parentPath = [System.IO.Path]::GetFullPath($Parent).TrimEnd([char[]] @('\', '/'))
    $prefix = $parentPath + [System.IO.Path]::DirectorySeparatorChar

    $childPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function Get-RestoreRelativePath {
    param(
        [string] $Root,
        [string] $QuarantineRoot,
        [string] $SourcePath
    )

    if (-not (Test-PathInside -Child $SourcePath -Parent $QuarantineRoot)) {
        throw 'Quarantined plugin is outside FoALoader\quarantine\plugins.'
    }

    $relativeToQuarantine = ConvertTo-RelativeDisplayPath -Root $QuarantineRoot -Path $SourcePath
    $parts = @($relativeToQuarantine.Replace('/', '\').Split([char[]] @('\'), [System.StringSplitOptions]::RemoveEmptyEntries))
    if ($parts.Count -lt 4) {
        throw 'Quarantine path is too short to derive an original plugin location.'
    }

    $restoreRelativePath = ($parts | Select-Object -Skip 1) -join '\'
    if (-not $restoreRelativePath.StartsWith('BepInEx\plugins\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Quarantine path does not map back into BepInEx\plugins: $relativeToQuarantine"
    }

    $pluginRoot = Join-Path $Root 'BepInEx\plugins'
    $targetPath = Join-Path $Root $restoreRelativePath
    if (-not (Test-PathInside -Child $targetPath -Parent $pluginRoot)) {
        throw "Refusing restore outside BepInEx\plugins: $restoreRelativePath"
    }

    $restoreRelativePath.Replace('\', '/')
}

function Resolve-QuarantineSourcePath {
    param(
        [string] $Root,
        [string] $QuarantineRoot,
        [string] $RequestedPath
    )

    if ([string]::IsNullOrWhiteSpace($RequestedPath)) {
        throw 'A quarantined DLL path must be selected before restore.'
    }

    $normalized = $RequestedPath.Replace('/', '\')
    $candidates = New-Object System.Collections.Generic.List[string]
    if ([System.IO.Path]::IsPathRooted($normalized)) {
        $candidates.Add([System.IO.Path]::GetFullPath($normalized))
    } else {
        $candidates.Add([System.IO.Path]::GetFullPath((Join-Path $Root $normalized)))
        $candidates.Add([System.IO.Path]::GetFullPath((Join-Path $QuarantineRoot $normalized)))
    }

    foreach ($candidate in @($candidates | Select-Object -Unique)) {
        if ((Test-PathInside -Child $candidate -Parent $QuarantineRoot) -and
            $candidate.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase) -and
            (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }

    throw "Quarantined DLL was not found under FoALoader\quarantine\plugins: $RequestedPath"
}

function Get-QuarantinedPluginInventory {
    param(
        [string] $Root,
        [string] $QuarantineRoot
    )

    $items = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $QuarantineRoot -PathType Container)) {
        return $items.ToArray()
    }

    $pluginRoot = Join-Path $Root 'BepInEx\plugins'
    foreach ($file in @(Get-ChildItem -LiteralPath $QuarantineRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue | Sort-Object FullName)) {
        $restoreRelativePath = $null
        $restorePath = $null
        $canRestore = $false
        $blockedReason = $null

        try {
            $restoreRelativePath = Get-RestoreRelativePath -Root $Root -QuarantineRoot $QuarantineRoot -SourcePath $file.FullName
            $restorePath = Join-Path $Root ($restoreRelativePath.Replace('/', '\'))
            if (Test-Path -LiteralPath $restorePath -PathType Leaf) {
                $blockedReason = 'Target plugin path already exists; restore would overwrite an active plugin.'
            } elseif (-not (Test-PathInside -Child $restorePath -Parent $pluginRoot)) {
                $blockedReason = 'Computed restore target is outside BepInEx\plugins.'
            } else {
                $canRestore = $true
            }
        } catch {
            $blockedReason = $_.Exception.Message
        }

        $relativeQuarantinePath = ConvertTo-RelativeDisplayPath -Root $Root -Path $file.FullName
        $quarantineRelativePath = ConvertTo-RelativeDisplayPath -Root $QuarantineRoot -Path $file.FullName
        $restorePathText = if ($null -eq $restorePath) { $null } else { $restorePath }
        $items.Add([pscustomobject]@{
            relativeQuarantinePath = $relativeQuarantinePath
            quarantineRelativePath = $quarantineRelativePath
            restoreRelativePath = $restoreRelativePath
            quarantinePath = $file.FullName
            restorePath = $restorePathText
            fileName = $file.Name
            sizeBytes = [long] $file.Length
            sha256 = Get-Sha256 $file.FullName
            quarantinedLastWriteUtc = $file.LastWriteTimeUtc.ToString('o')
            canRestore = $canRestore
            restoreBlockedReason = $blockedReason
        })
    }

    $items.ToArray()
}

function Get-DuplicateResolutionEvidence {
    param(
        [string] $Root,
        [object[]] $CurrentQuarantine
    )

    $resolverRoot = Join-Path $Root 'FoALoader\reports\duplicate-resolver'
    $reports = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $resolverRoot -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $resolverRoot -File -Filter 'FoALoaderDuplicateResolver_*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc)) {
            try {
                $json = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
                if ([string]::Equals($file.Name, 'FoALoaderDuplicateResolver_latest.json', [StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }

                $movedCount = @($json.actions | Where-Object { $_.moved -eq $true }).Count
                $quarantinedPaths = @($json.actions | Where-Object { $_.moved -eq $true } | ForEach-Object { $_.destination })
                $reports.Add([pscustomobject]@{
                    path = ConvertTo-RelativeDisplayPath -Root $Root -Path $file.FullName
                    checkedAtUtc = $json.checkedAtUtc
                    apply = [bool] $json.apply
                    duplicateResolverState = $json.duplicateResolverState
                    duplicateGroupCount = $json.duplicateGroupCount
                    quarantineCandidateCount = $json.quarantineCandidateCount
                    remainingDuplicateGroupCount = $json.remainingDuplicateGroupCount
                    movedCount = $movedCount
                    quarantinedPaths = $quarantinedPaths
                })
            } catch {
                $reports.Add([pscustomobject]@{
                    path = ConvertTo-RelativeDisplayPath -Root $Root -Path $file.FullName
                    readError = $_.Exception.Message
                })
            }
        }
    }

    $pluginRoot = Join-Path $Root 'BepInEx\plugins'
    $activePluginCount = 0
    if (Test-Path -LiteralPath $pluginRoot -PathType Container) {
        $activePluginCount = @(Get-ChildItem -LiteralPath $pluginRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue).Count
    }

    [pscustomobject]@{
        resolverReportRoot = if (Test-Path -LiteralPath $resolverRoot -PathType Container) { ConvertTo-RelativeDisplayPath -Root $Root -Path $resolverRoot } else { 'FoALoader/reports/duplicate-resolver' }
        reportCount = $reports.Count
        reports = $reports.ToArray()
        activePluginCount = $activePluginCount
        quarantinedPluginCount = @($CurrentQuarantine).Count
        quarantinedPlugins = @($CurrentQuarantine | Select-Object relativeQuarantinePath, restoreRelativePath, sha256, canRestore, restoreBlockedReason)
    }
}

function Format-ManagerSummary {
    param([object] $Result)

    $builder = New-Object System.Text.StringBuilder
    [void] $builder.AppendLine('FoA Mono Loader Plugin Quarantine Manager')
    [void] $builder.AppendLine()
    [void] $builder.AppendLine("Status: $($Result.status)")
    [void] $builder.AppendLine("State: $($Result.quarantineManagerState)")
    [void] $builder.AppendLine("Checked UTC: $($Result.checkedAtUtc)")
    [void] $builder.AppendLine("Deployment root: $($Result.deploymentRoot)")
    [void] $builder.AppendLine("Mode: $($Result.mode)")
    [void] $builder.AppendLine("Quarantine root: $($Result.quarantineRoot)")
    [void] $builder.AppendLine("Quarantined DLLs: $($Result.quarantineCount)")
    [void] $builder.AppendLine("Restored DLLs: $($Result.restoredCount)")

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Quarantined plugins:')
    if (@($Result.quarantinedPlugins).Count -eq 0) {
        [void] $builder.AppendLine('- None')
    } else {
        foreach ($plugin in @($Result.quarantinedPlugins)) {
            [void] $builder.AppendLine("- $($plugin.relativeQuarantinePath)")
            [void] $builder.AppendLine("  Restore target: $($plugin.restoreRelativePath)")
            [void] $builder.AppendLine("  SHA256: $($plugin.sha256)")
            [void] $builder.AppendLine("  Can restore: $($plugin.canRestore)")
            if (-not [string]::IsNullOrWhiteSpace($plugin.restoreBlockedReason)) {
                [void] $builder.AppendLine("  Blocked: $($plugin.restoreBlockedReason)")
            }
        }
    }

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Actions:')
    if (@($Result.actions).Count -eq 0) {
        [void] $builder.AppendLine('- None')
    } else {
        foreach ($action in @($Result.actions)) {
            [void] $builder.AppendLine("- $($action.action): $($action.source) -> $($action.destination)")
            [void] $builder.AppendLine("  Moved: $($action.moved)")
            [void] $builder.AppendLine("  SHA256: $($action.sha256)")
        }
    }

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Duplicate-resolution evidence:')
    [void] $builder.AppendLine("- Resolver reports: $($Result.duplicateResolutionEvidence.reportCount)")
    [void] $builder.AppendLine("- Active plugin DLLs: $($Result.duplicateResolutionEvidence.activePluginCount)")
    [void] $builder.AppendLine("- Quarantined plugin DLLs: $($Result.duplicateResolutionEvidence.quarantinedPluginCount)")

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Findings:')
    if (@($Result.findings).Count -eq 0) {
        [void] $builder.AppendLine('- None')
    } else {
        foreach ($finding in @($Result.findings)) {
            [void] $builder.AppendLine("- [$($finding.severity)] $($finding.code) $($finding.stage) $($finding.path) - $($finding.message)")
        }
    }

    $builder.ToString()
}

$fatalError = $null
$result = $null

try {
    $root = (Resolve-Path -LiteralPath $DeploymentRoot).Path
    $vortexGuard = New-Object FoALoader.Integration.DeploymentGuard($root)
    $quarantineRoot = Join-Path $root 'FoALoader\quarantine\plugins'
    $reportRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) { Join-Path $root 'FoALoader\reports\quarantine-manager' } else { [System.IO.Path]::GetFullPath($OutputRoot) }
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfffZ')
    $findings = New-Object System.Collections.Generic.List[object]
    $actions = New-Object System.Collections.Generic.List[object]

    $beforeInventory = @(Get-QuarantinedPluginInventory -Root $root -QuarantineRoot $quarantineRoot)
    $restoredCount = 0

    if ([string]::Equals($Mode, 'Restore', [StringComparison]::OrdinalIgnoreCase)) {
        try {
            $sourcePath = Resolve-QuarantineSourcePath -Root $root -QuarantineRoot $quarantineRoot -RequestedPath $QuarantinePath
            $restoreRelativePath = Get-RestoreRelativePath -Root $root -QuarantineRoot $quarantineRoot -SourcePath $sourcePath
            $targetPath = Join-Path $root ($restoreRelativePath.Replace('/', '\'))
            $vortexGuard.AssertPath($sourcePath)
            $vortexGuard.AssertPath($targetPath)
            $sourceSha256 = Get-Sha256 $sourcePath
            $sourceRelative = ConvertTo-RelativeDisplayPath -Root $root -Path $sourcePath

            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                $findings.Add((New-Finding 'PLG-002' 'plugin-restore' 'Error' 'Restore target already exists; refusing to overwrite an active plugin DLL.' $restoreRelativePath))
            } else {
                $vortexGuard.AssertPath($sourcePath)
                $vortexGuard.AssertPath($targetPath)
                New-DirectorySafe (Split-Path -Parent $targetPath)
                Move-Item -LiteralPath $sourcePath -Destination $targetPath
                $moved = (Test-Path -LiteralPath $targetPath -PathType Leaf) -and -not (Test-Path -LiteralPath $sourcePath -PathType Leaf)
                if ($moved) {
                    $restoredCount = 1
                } else {
                    $findings.Add((New-Finding 'PLG-002' 'plugin-restore' 'Error' 'Restore move did not complete.' $sourceRelative))
                }

                $actions.Add([pscustomobject]@{
                    action = 'restored-plugin'
                    source = $sourceRelative
                    destination = $restoreRelativePath
                    sourcePath = $sourcePath
                    destinationPath = $targetPath
                    sha256 = $sourceSha256
                    moved = $moved
                    restoredAtUtc = [DateTime]::UtcNow.ToString('o')
                })
            }
        } catch {
            $findings.Add((New-Finding 'PLG-002' 'plugin-restore' 'Error' $_.Exception.Message $QuarantinePath))
        }
    }

    $afterInventory = @(Get-QuarantinedPluginInventory -Root $root -QuarantineRoot $quarantineRoot)
    $duplicateEvidence = Get-DuplicateResolutionEvidence -Root $root -CurrentQuarantine $afterInventory
    $hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0

    $status = 'PASS'
    $state = 'NO_QUARANTINED_PLUGINS'
    if ($hasErrors) {
        $status = 'FAIL'
        $state = 'RESTORE_BLOCKED'
    } elseif ([string]::Equals($Mode, 'Restore', [StringComparison]::OrdinalIgnoreCase) -and $restoredCount -gt 0) {
        $status = 'PASS'
        $state = 'PLUGIN_RESTORED'
    } elseif ($afterInventory.Count -gt 0) {
        $status = 'WARN'
        $state = 'QUARANTINED_PLUGINS_PRESENT'
    }

    $summary = if ($hasErrors) {
        'Quarantine restore was blocked; no unsafe overwrite was performed.'
    } elseif ($restoredCount -gt 0) {
        'Restored one quarantined plugin DLL to BepInEx\plugins.'
    } elseif ($afterInventory.Count -gt 0) {
        "Found $($afterInventory.Count) quarantined plugin DLL(s)."
    } else {
        'No quarantined plugin DLLs are present.'
    }

    $reportRootValue = if ($WriteReport) { $reportRoot } else { $null }
    $result = [pscustomobject]@{
        status = $status
        quarantineManagerState = $state
        deploymentRoot = $root
        reportRoot = $reportRootValue
        jsonReportPath = $null
        textReportPath = $null
        latestJsonReportPath = $null
        latestTextReportPath = $null
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        mode = $Mode
        quarantineRoot = ConvertTo-RelativeDisplayPath -Root $root -Path $quarantineRoot
        quarantineCountBefore = $beforeInventory.Count
        quarantineCount = $afterInventory.Count
        restoredCount = $restoredCount
        quarantinedPlugins = $afterInventory
        actions = @($actions.ToArray())
        duplicateResolutionEvidence = $duplicateEvidence
        summary = $summary
        findings = @($findings.ToArray())
    }

    if ($WriteReport) {
        $reportScope = Split-Path -Parent $reportRoot
        while (-not (Test-Path -LiteralPath $reportScope -PathType Container)) { $reportScope = Split-Path -Parent $reportScope }
        $reportGuard = if (Test-PathInside -Child $reportRoot -Parent $root) { $vortexGuard } else { New-Object FoALoader.Integration.DeploymentGuard($reportScope) }
        $reportGuard.AssertTree($reportRoot)
        New-DirectorySafe $reportRoot
        $jsonReportPath = Join-Path $reportRoot "FoALoaderQuarantineManager_$stamp.json"
        $textReportPath = Join-Path $reportRoot "FoALoaderQuarantineManager_$stamp.txt"
        $latestJsonReportPath = Join-Path $reportRoot 'FoALoaderQuarantineManager_latest.json'
        $latestTextReportPath = Join-Path $reportRoot 'FoALoaderQuarantineManager_latest.txt'

        $result.jsonReportPath = $jsonReportPath
        $result.textReportPath = $textReportPath
        $result.latestJsonReportPath = $latestJsonReportPath
        $result.latestTextReportPath = $latestTextReportPath

        $jsonText = $result | ConvertTo-Json -Depth 18
        $summaryText = Format-ManagerSummary -Result $result
        Set-Content -LiteralPath $jsonReportPath -Value $jsonText -Encoding UTF8
        Set-Content -LiteralPath $latestJsonReportPath -Value $jsonText -Encoding UTF8
        Set-Content -LiteralPath $textReportPath -Value $summaryText -Encoding UTF8
        Set-Content -LiteralPath $latestTextReportPath -Value $summaryText -Encoding UTF8
    }
} catch {
    $fatalError = $_
    $rootText = if ([string]::IsNullOrWhiteSpace($DeploymentRoot)) { '<empty>' } else { $DeploymentRoot }
    $finding = New-Finding 'PLG-002' 'quarantine-manager' 'Error' "Quarantine manager failed: $($_.Exception.Message)" $rootText
    $result = [pscustomobject]@{
        status = 'FAIL'
        quarantineManagerState = 'QUARANTINE_MANAGER_ERROR'
        deploymentRoot = $rootText
        reportRoot = $null
        jsonReportPath = $null
        textReportPath = $null
        latestJsonReportPath = $null
        latestTextReportPath = $null
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        mode = $Mode
        quarantineRoot = $null
        quarantineCountBefore = 0
        quarantineCount = 0
        restoredCount = 0
        quarantinedPlugins = @()
        actions = @()
        duplicateResolutionEvidence = $null
        summary = $_.Exception.Message
        findings = @($finding)
    }
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 18
} else {
    Format-ManagerSummary -Result $result
}

if ($null -ne $fatalError -and -not $NoThrow) {
    throw $fatalError
}

if ($result.status -eq 'FAIL' -and -not $NoThrow) {
    throw "FoA Mono Loader quarantine manager failed."
}
