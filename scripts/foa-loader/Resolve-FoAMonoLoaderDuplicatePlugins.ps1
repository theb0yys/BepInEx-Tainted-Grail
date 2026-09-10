[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $OutputRoot,

    [switch] $Apply,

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
    if ($fullPath.StartsWith($fullRoot + [System.IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($fullRoot.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
    }

    $fullPath.Replace('\', '/')
}

function Resolve-PluginFilePath {
    param(
        [string] $Root,
        [string] $RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        throw 'Plugin path is empty.'
    }

    $normalizedRelativePath = $RelativePath.Replace('/', '\')
    $fullPath = [System.IO.Path]::GetFullPath((Join-Path $Root $normalizedRelativePath))
    $pluginRoot = [System.IO.Path]::GetFullPath((Join-Path $Root 'BepInEx\plugins')).TrimEnd([char[]] @('\', '/'))
    $pluginPrefix = $pluginRoot + [System.IO.Path]::DirectorySeparatorChar

    if (-not $fullPath.StartsWith($pluginPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to resolve duplicate plugin outside BepInEx\plugins: $RelativePath"
    }

    $fullPath
}

function Select-KeepPath {
    param(
        [string] $Root,
        [string[]] $Paths
    )

    $candidates = @()
    foreach ($relativePath in @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)) {
        try {
            $fullPath = Resolve-PluginFilePath -Root $Root -RelativePath $relativePath
            if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
                $candidates += [pscustomobject]@{
                    path = $relativePath
                    exists = $false
                    lastWriteTimeUtc = [DateTime]::MinValue
                    sizeBytes = 0L
                }
                continue
            }

            $file = Get-Item -LiteralPath $fullPath
            $candidates += [pscustomobject]@{
                path = $relativePath
                exists = $true
                lastWriteTimeUtc = $file.LastWriteTimeUtc
                sizeBytes = [long] $file.Length
            }
        } catch {
            $candidates += [pscustomobject]@{
                path = $relativePath
                exists = $false
                lastWriteTimeUtc = [DateTime]::MinValue
                sizeBytes = 0L
            }
        }
    }

    $selected = $candidates |
        Sort-Object -Property @{ Expression = 'exists'; Descending = $true },
            @{ Expression = 'lastWriteTimeUtc'; Descending = $true },
            @{ Expression = 'sizeBytes'; Descending = $true },
            @{ Expression = 'path'; Descending = $false } |
        Select-Object -First 1

    if ($null -eq $selected) {
        return $null
    }

    $selected.path
}

function Add-DuplicateGroup {
    param(
        [string] $Root,
        [string] $Kind,
        [string] $Identity,
        [object[]] $Paths,
        [System.Collections.Generic.List[object]] $Groups,
        [hashtable] $CandidateMap,
        [System.Collections.Generic.List[object]] $Findings
    )

    $uniquePaths = @($Paths | ForEach-Object { [string] $_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
    if ($uniquePaths.Count -lt 2) {
        return
    }

    $keepPath = Select-KeepPath -Root $Root -Paths $uniquePaths
    if ([string]::IsNullOrWhiteSpace($keepPath)) {
        $Findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Warning' "Could not select a safe duplicate survivor for $Kind '$Identity'." 'BepInEx/plugins'))
        return
    }

    $candidatePaths = @($uniquePaths | Where-Object { -not [string]::Equals($_, $keepPath, [StringComparison]::OrdinalIgnoreCase) })
    $Groups.Add([pscustomobject]@{
        kind = $Kind
        identity = $Identity
        keepPath = $keepPath
        paths = $uniquePaths
        quarantineCandidates = $candidatePaths
    })

    foreach ($candidatePath in $candidatePaths) {
        try {
            $sourcePath = Resolve-PluginFilePath -Root $Root -RelativePath $candidatePath
        } catch {
            $Findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Error' $_.Exception.Message $candidatePath))
            continue
        }

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $Findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Warning' "Duplicate candidate no longer exists on disk: $candidatePath" $candidatePath))
            continue
        }

        if (-not $CandidateMap.ContainsKey($candidatePath)) {
            $CandidateMap[$candidatePath] = [ordered]@{
                path = $candidatePath
                sourcePath = $sourcePath
                sha256 = Get-Sha256 $sourcePath
                reasons = New-Object System.Collections.Generic.List[string]
                keptPaths = New-Object System.Collections.Generic.List[string]
            }
        }

        $entry = $CandidateMap[$candidatePath]
        $entry.reasons.Add("$Kind '$Identity' duplicates kept copy '$keepPath'.")
        if (-not @($entry.keptPaths).Contains($keepPath)) {
            $entry.keptPaths.Add($keepPath)
        }
    }
}

function Invoke-PluginInventory {
    param([string] $Root)

    $scriptPath = Join-Path $PSScriptRoot 'Test-FoAMonoLoaderPlugins.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        throw "Plugin inventory script is missing: $scriptPath"
    }

    $json = & $scriptPath -DeploymentRoot $Root -WriteReport -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Get-DuplicateGroupCount {
    param([object] $Inventory)

    if ($null -eq $Inventory -or $null -eq $Inventory.compatibilitySummary) {
        return 0
    }

    $pluginIdCount = 0
    $assemblyCount = 0
    if ($null -ne $Inventory.compatibilitySummary.duplicatePluginId) {
        $pluginIdCount = [int] $Inventory.compatibilitySummary.duplicatePluginId.count
    }
    if ($null -ne $Inventory.compatibilitySummary.duplicateAssemblyName) {
        $assemblyCount = [int] $Inventory.compatibilitySummary.duplicateAssemblyName.count
    }

    $pluginIdCount + $assemblyCount
}

function Format-ResolverSummary {
    param([object] $Result)

    $builder = New-Object System.Text.StringBuilder
    [void] $builder.AppendLine('FoA Mono Loader Duplicate Plugin Resolver')
    [void] $builder.AppendLine()
    [void] $builder.AppendLine("Status: $($Result.status)")
    [void] $builder.AppendLine("State: $($Result.duplicateResolverState)")
    [void] $builder.AppendLine("Checked UTC: $($Result.checkedAtUtc)")
    [void] $builder.AppendLine("Deployment root: $($Result.deploymentRoot)")
    [void] $builder.AppendLine("Apply mode: $($Result.apply)")
    [void] $builder.AppendLine("Duplicate group count: $($Result.duplicateGroupCount)")
    [void] $builder.AppendLine("Quarantine candidate count: $($Result.quarantineCandidateCount)")
    [void] $builder.AppendLine("Quarantine root: $($Result.quarantineRoot)")

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Duplicate groups:')
    if (@($Result.duplicateGroups).Count -eq 0) {
        [void] $builder.AppendLine('- None')
    } else {
        foreach ($group in @($Result.duplicateGroups)) {
            [void] $builder.AppendLine("- $($group.kind): $($group.identity)")
            [void] $builder.AppendLine("  Keep: $($group.keepPath)")
            [void] $builder.AppendLine("  Quarantine: $(@($group.quarantineCandidates) -join ', ')")
        }
    }

    [void] $builder.AppendLine()
    [void] $builder.AppendLine('Quarantine actions:')
    if (@($Result.actions).Count -eq 0) {
        [void] $builder.AppendLine('- None')
    } else {
        foreach ($action in @($Result.actions)) {
            [void] $builder.AppendLine("- $($action.action): $($action.path)")
            [void] $builder.AppendLine("  Destination: $($action.destination)")
            [void] $builder.AppendLine("  Moved: $($action.moved)")
            [void] $builder.AppendLine("  Reasons: $(@($action.reasons) -join '; ')")
        }
    }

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
    $reportRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) { Join-Path $root 'FoALoader\reports\duplicate-resolver' } else { [System.IO.Path]::GetFullPath($OutputRoot) }
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfffZ')
    $quarantineRoot = Join-Path $root (Join-Path 'FoALoader\quarantine\plugins' $stamp)
    $findings = New-Object System.Collections.Generic.List[object]
    $groups = New-Object System.Collections.Generic.List[object]
    $candidateMap = @{}

    $inventory = Invoke-PluginInventory -Root $root
    $duplicatePluginIdGroups = @()
    $duplicateAssemblyGroups = @()
    if ($null -ne $inventory.compatibilitySummary) {
        if ($null -ne $inventory.compatibilitySummary.duplicatePluginId) {
            $duplicatePluginIdGroups = @($inventory.compatibilitySummary.duplicatePluginId.groups)
        }
        if ($null -ne $inventory.compatibilitySummary.duplicateAssemblyName) {
            $duplicateAssemblyGroups = @($inventory.compatibilitySummary.duplicateAssemblyName.groups)
        }
    }

    foreach ($group in $duplicatePluginIdGroups) {
        Add-DuplicateGroup -Root $root -Kind 'plugin-guid' -Identity ([string] $group.pluginId) -Paths @($group.paths) -Groups $groups -CandidateMap $candidateMap -Findings $findings
    }

    foreach ($group in $duplicateAssemblyGroups) {
        Add-DuplicateGroup -Root $root -Kind 'assembly-name' -Identity ([string] $group.assemblyName) -Paths @($group.paths) -Groups $groups -CandidateMap $candidateMap -Findings $findings
    }

    $actions = @($candidateMap.GetEnumerator() |
        Sort-Object Key |
        ForEach-Object {
            $entry = $_.Value
            $destinationPath = Join-Path $quarantineRoot ($entry.path.Replace('/', '\'))
            [pscustomobject]@{
                action = if ($Apply) { 'quarantined-plugin' } else { 'would-quarantine-plugin' }
                path = $entry.path
                sourcePath = $entry.sourcePath
                destination = ConvertTo-RelativeDisplayPath -Root $root -Path $destinationPath
                destinationPath = $destinationPath
                sha256 = $entry.sha256
                keptPaths = @($entry.keptPaths.ToArray())
                reasons = @($entry.reasons.ToArray())
                moved = $false
                appliedAtUtc = $null
            }
        })

    if ($Apply -and $actions.Count -gt 0) {
        foreach ($action in $actions) {
            $vortexGuard.AssertPath($action.sourcePath)
            $vortexGuard.AssertPath($action.destinationPath)
        }
        $vortexGuard.AssertPath($quarantineRoot)
        New-DirectorySafe $quarantineRoot
        foreach ($action in $actions) {
            try {
                if (-not (Test-Path -LiteralPath $action.sourcePath -PathType Leaf)) {
                    $findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Warning' 'Duplicate candidate no longer exists on disk.' $action.path))
                    continue
                }

                $vortexGuard.AssertPath($action.sourcePath)
                $vortexGuard.AssertPath($action.destinationPath)
                New-DirectorySafe (Split-Path -Parent $action.destinationPath)
                Move-Item -LiteralPath $action.sourcePath -Destination $action.destinationPath -Force
                $action.moved = (Test-Path -LiteralPath $action.destinationPath -PathType Leaf) -and -not (Test-Path -LiteralPath $action.sourcePath -PathType Leaf)
                $action.appliedAtUtc = [DateTime]::UtcNow.ToString('o')
                if (-not $action.moved) {
                    $findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Error' 'Quarantine move did not complete.' $action.path))
                }
            } catch {
                $findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Error' "Could not quarantine duplicate plugin: $($_.Exception.Message)" $action.path))
            }
        }
    }

    $remainingDuplicateGroupCount = $null
    if ($Apply) {
        try {
            $afterInventory = Invoke-PluginInventory -Root $root
            $remainingDuplicateGroupCount = Get-DuplicateGroupCount -Inventory $afterInventory
        } catch {
            $findings.Add((New-Finding 'PLG-002' 'duplicate-resolution' 'Warning' "Could not re-run plugin inventory after quarantine: $($_.Exception.Message)" 'BepInEx/plugins'))
        }
    }

    $hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
    $status = 'PASS'
    $state = 'NO_DUPLICATES'
    if ($hasErrors) {
        $status = 'FAIL'
        $state = 'DUPLICATE_RESOLUTION_FAILED'
    } elseif ($Apply -and $actions.Count -gt 0 -and $remainingDuplicateGroupCount -gt 0) {
        $status = 'WARN'
        $state = 'DUPLICATES_REMAIN'
    } elseif ($Apply -and $actions.Count -gt 0) {
        $status = 'PASS'
        $state = 'DUPLICATES_QUARANTINED'
    } elseif ($actions.Count -gt 0) {
        $status = 'WARN'
        $state = 'DUPLICATES_FOUND'
    }

    $summary = if ($actions.Count -eq 0) {
        'No duplicate plugin copies require quarantine.'
    } elseif ($Apply) {
        "Quarantined $(@($actions | Where-Object { $_.moved }).Count) duplicate plugin copy/copies."
    } else {
        "Found $($actions.Count) duplicate plugin copy/copies that can be quarantined."
    }

    $resultReportRoot = $null
    if ($WriteReport) {
        $resultReportRoot = $reportRoot
    }
    $duplicateGroupArray = @($groups.ToArray())
    $actionArray = @($actions)
    $findingArray = @($findings.ToArray())
    $quarantineRootDisplay = ConvertTo-RelativeDisplayPath -Root $root -Path $quarantineRoot
    $applyValue = [bool] $Apply
    $checkedAtUtc = [DateTime]::UtcNow.ToString('o')

    $result = [pscustomobject]@{
        status = $status
        duplicateResolverState = $state
        deploymentRoot = $root
        reportRoot = $resultReportRoot
        jsonReportPath = $null
        textReportPath = $null
        latestJsonReportPath = $null
        latestTextReportPath = $null
        checkedAtUtc = $checkedAtUtc
        apply = $applyValue
        duplicateGroupCount = $duplicateGroupArray.Count
        quarantineCandidateCount = $actionArray.Count
        remainingDuplicateGroupCount = $remainingDuplicateGroupCount
        quarantineRoot = $quarantineRootDisplay
        duplicateGroups = $duplicateGroupArray
        actions = $actionArray
        summary = $summary
        findings = $findingArray
    }

    if ($WriteReport) {
        # Reports must not overwrite shared data either. Custom output locations
        # keep their existing contract, with their own deployment/link guard.
        $reportScope = Split-Path -Parent $reportRoot
        while (-not (Test-Path -LiteralPath $reportScope -PathType Container)) { $reportScope = Split-Path -Parent $reportScope }
        $reportGuard = if ((ConvertTo-RelativeDisplayPath $root $reportRoot) -ne $reportRoot.Replace('\','/')) { $vortexGuard } else { New-Object FoALoader.Integration.DeploymentGuard($reportScope) }
        $reportGuard.AssertTree($reportRoot)
        New-DirectorySafe $reportRoot
        $jsonReportPath = Join-Path $reportRoot "FoALoaderDuplicateResolver_$stamp.json"
        $textReportPath = Join-Path $reportRoot "FoALoaderDuplicateResolver_$stamp.txt"
        $latestJsonReportPath = Join-Path $reportRoot 'FoALoaderDuplicateResolver_latest.json'
        $latestTextReportPath = Join-Path $reportRoot 'FoALoaderDuplicateResolver_latest.txt'

        $result.jsonReportPath = $jsonReportPath
        $result.textReportPath = $textReportPath
        $result.latestJsonReportPath = $latestJsonReportPath
        $result.latestTextReportPath = $latestTextReportPath

        $jsonText = $result | ConvertTo-Json -Depth 18
        $summaryText = Format-ResolverSummary -Result $result
        Set-Content -LiteralPath $jsonReportPath -Value $jsonText -Encoding UTF8
        Set-Content -LiteralPath $latestJsonReportPath -Value $jsonText -Encoding UTF8
        Set-Content -LiteralPath $textReportPath -Value $summaryText -Encoding UTF8
        Set-Content -LiteralPath $latestTextReportPath -Value $summaryText -Encoding UTF8
    }
} catch {
    $fatalError = $_
    $rootText = if ([string]::IsNullOrWhiteSpace($DeploymentRoot)) { '<empty>' } else { $DeploymentRoot }
    $finding = New-Finding 'PLG-002' 'duplicate-resolution' 'Error' "Duplicate resolver failed: $($_.Exception.Message)" $rootText
    $result = [pscustomobject]@{
        status = 'FAIL'
        duplicateResolverState = 'RESOLVER_ERROR'
        deploymentRoot = $rootText
        reportRoot = $null
        jsonReportPath = $null
        textReportPath = $null
        latestJsonReportPath = $null
        latestTextReportPath = $null
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        apply = [bool] $Apply
        duplicateGroupCount = 0
        quarantineCandidateCount = 0
        remainingDuplicateGroupCount = $null
        quarantineRoot = $null
        duplicateGroups = @()
        actions = @()
        summary = $_.Exception.Message
        findings = @($finding)
    }
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 18
} else {
    Format-ResolverSummary -Result $result
}

if ($null -ne $fatalError -and -not $NoThrow) {
    throw $fatalError
}

if ($result.status -eq 'FAIL' -and -not $NoThrow) {
    throw "FoA Mono Loader duplicate resolver failed."
}
