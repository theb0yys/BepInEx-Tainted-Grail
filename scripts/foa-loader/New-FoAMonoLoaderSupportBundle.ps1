[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $PackageRoot,

    [string] $HealthScriptPath,

    [string] $PluginInventoryScriptPath,

    [string] $LogDiagnosticsScriptPath,

    [string] $ValidatorPath,

    [string] $QuarantineManagerScriptPath,

    [int] $MaxTextFileBytes = 2097152,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

$SupportBundleRootRelativePath = 'FoALoader\support-bundles'
$ToolScriptRootRelativePath = 'FoALoader\scripts'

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

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

$deployment = (Resolve-Path -LiteralPath $DeploymentRoot).Path
$findings = New-Object System.Collections.Generic.List[object]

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

$package = if ([string]::IsNullOrWhiteSpace($PackageRoot)) { Resolve-PackageRootFromScriptRoot } elseif (Test-Path -LiteralPath $PackageRoot -PathType Container) { (Resolve-Path -LiteralPath $PackageRoot).Path } else { $PackageRoot }

function Get-RelativeDeploymentPath {
    param([string] $Path)

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $fullPath.Substring($deployment.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

function Resolve-ToolScript {
    param(
        [string] $ExplicitPath,
        [string] $ScriptName
    )

    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        $candidates += $ExplicitPath
    }
    if (-not [string]::IsNullOrWhiteSpace($package) -and (Test-Path -LiteralPath $package -PathType Container)) {
        $candidates += (Join-Path (Join-Path $package $ToolScriptRootRelativePath) $ScriptName)
        $candidates += (Join-Path $package $ScriptName)
    }
    $candidates += (Join-Path (Join-Path $deployment $ToolScriptRootRelativePath) $ScriptName)
    $candidates += (Join-Path $deployment $ScriptName)
    $candidates += (Join-Path $PSScriptRoot $ScriptName)

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Redact-Text {
    param([string] $Text)

    if ($null -eq $Text) {
        return $null
    }

    $redactions = New-Object System.Collections.Generic.List[object]
    $redactions.Add([pscustomobject]@{ Value = $deployment; Replacement = '<DEPLOYMENT_ROOT>' })
    if (-not [string]::IsNullOrWhiteSpace($package)) {
        $redactions.Add([pscustomobject]@{ Value = $package; Replacement = '<PACKAGE_ROOT>' })
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $redactions.Add([pscustomobject]@{ Value = $env:USERPROFILE; Replacement = 'C:\Users\<USER>' })
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
        $redactions.Add([pscustomobject]@{ Value = $env:USERNAME; Replacement = '<USER>' })
    }

    $result = $Text
    foreach ($redaction in @($redactions | Sort-Object { ([string] $_.Value).Length } -Descending)) {
        if ([string]::IsNullOrWhiteSpace($redaction.Value)) {
            continue
        }

        $result = [regex]::Replace($result, [regex]::Escape([string] $redaction.Value), [string] $redaction.Replacement, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }

    $result
}

function New-DirectorySafe {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Write-RedactedText {
    param(
        [string] $RelativePath,
        [string] $Content
    )

    $target = Join-Path $stagingRoot $RelativePath
    New-DirectorySafe (Split-Path -Parent $target)
    Set-Content -LiteralPath $target -Value (Redact-Text $Content) -Encoding UTF8
}

function Read-TextFileTail {
    param([System.IO.FileInfo] $File)

    if ($File.Length -le $MaxTextFileBytes) {
        return Get-Content -LiteralPath $File.FullName -Raw -ErrorAction Stop
    }

    $bufferSize = [Math]::Max(1, $MaxTextFileBytes)
    $buffer = New-Object byte[] $bufferSize
    $stream = [System.IO.File]::Open($File.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $stream.Seek(-1 * $bufferSize, [System.IO.SeekOrigin]::End) | Out-Null
        $read = $stream.Read($buffer, 0, $bufferSize)
        $text = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $read)
        return "[FoA Loader support bundle truncated $($File.Length) byte file to last $bufferSize bytes]`r`n$text"
    } finally {
        $stream.Dispose()
    }
}

function Add-RedactedFile {
    param(
        [string] $SourcePath,
        [string] $BundleRelativePath
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        return
    }

    try {
        $file = Get-Item -LiteralPath $SourcePath
        if ($file.Length -gt $MaxTextFileBytes) {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Text file was truncated to $MaxTextFileBytes bytes in the support bundle." (Get-RelativeDeploymentPath $file.FullName)))
        }

        Write-RedactedText $BundleRelativePath (Read-TextFileTail $file)
    } catch {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Could not collect text file: $($_.Exception.Message)" $SourcePath))
    }
}

function Assert-PathInside {
    param(
        [string] $Child,
        [string] $Parent
    )

    $childPath = [System.IO.Path]::GetFullPath($Child).TrimEnd('\', '/')
    $parentPath = [System.IO.Path]::GetFullPath($Parent).TrimEnd('\', '/')
    $prefix = $parentPath + [System.IO.Path]::DirectorySeparatorChar
    if (-not $childPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove path outside support bundle root. Child: $childPath Parent: $parentPath"
    }
}

function Get-FileHashRows {
    $rows = New-Object System.Collections.Generic.List[object]

    $manifestPath = Join-Path $deployment 'FoALoader.manifest.json'
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        try {
            $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            foreach ($entry in @($manifest.files)) {
                $relativePath = ([string] $entry.path).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
                $fullPath = Join-Path $deployment $relativePath
                $exists = Test-Path -LiteralPath $fullPath -PathType Leaf
                $rows.Add([pscustomobject]@{
                    path = ([string] $entry.path).Replace('\', '/')
                    source = 'manifest'
                    exists = $exists
                    sha256 = if ($exists) { Get-Sha256 $fullPath } else { $null }
                    expectedSha256 = $entry.sha256
                })
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Could not read manifest for hash rows: $($_.Exception.Message)" 'FoALoader.manifest.json'))
        }
    }

    $pluginRoot = Join-Path $deployment 'BepInEx\plugins'
    if (Test-Path -LiteralPath $pluginRoot -PathType Container) {
        foreach ($dll in @(Get-ChildItem -LiteralPath $pluginRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue)) {
            $rows.Add([pscustomobject]@{
                path = Get-RelativeDeploymentPath $dll.FullName
                source = 'plugin'
                exists = $true
                sha256 = Get-Sha256 $dll.FullName
                expectedSha256 = $null
            })
        }
    }

    $rows.ToArray()
}

$supportRoot = Join-Path $deployment $SupportBundleRootRelativePath
New-DirectorySafe $supportRoot
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stagingRoot = Join-Path (Join-Path $supportRoot '_staging') $stamp
New-DirectorySafe $stagingRoot

$bundlePath = Join-Path $supportRoot "FoALoaderSupport_$stamp.zip"
$index = 1
while (Test-Path -LiteralPath $bundlePath) {
    $bundlePath = Join-Path $supportRoot "FoALoaderSupport_$stamp-$index.zip"
    $index++
}

try {
    Write-RedactedText 'README.txt' @"
FoA Mono Loader support bundle

This bundle is generated by FoA Mono Loader tooling.
It contains redacted text logs, manifest/config evidence, health JSON, plugin inventory JSON, and hashes.
It also collects FoALoader report JSON/CSV/TXT files when present.
It does not intentionally include raw plugin DLLs, saves, screenshots, or AppData.
"@

    $healthScript = Resolve-ToolScript $HealthScriptPath 'Test-FoAMonoLoaderDeployment.ps1'
    if ($null -ne $healthScript) {
        try {
            $healthJson = & $healthScript -DeploymentRoot $deployment -AsJson -NoThrow
            Write-RedactedText 'reports/deployment-health.json' (($healthJson | Out-String).Trim())
            $healthResult = $healthJson | ConvertFrom-Json
            foreach ($finding in @($healthResult.findings)) {
                $findings.Add($finding)
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Deployment health report failed: $($_.Exception.Message)" $healthScript))
        }
    } else {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' 'Deployment health script was not found.' 'Test-FoAMonoLoaderDeployment.ps1'))
    }

    $pluginScript = Resolve-ToolScript $PluginInventoryScriptPath 'Test-FoAMonoLoaderPlugins.ps1'
    if ($null -ne $pluginScript) {
        try {
            $pluginJson = & $pluginScript -DeploymentRoot $deployment -WriteReport -AsJson -NoThrow
            Write-RedactedText 'reports/plugin-inventory.json' (($pluginJson | Out-String).Trim())
            $pluginResult = $pluginJson | ConvertFrom-Json
            foreach ($finding in @($pluginResult.findings)) {
                $findings.Add($finding)
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Plugin inventory report failed: $($_.Exception.Message)" $pluginScript))
        }
    } else {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' 'Plugin inventory script was not found.' 'Test-FoAMonoLoaderPlugins.ps1'))
    }

    $logDiagnosticsScript = Resolve-ToolScript $LogDiagnosticsScriptPath 'Test-FoAMonoLoaderLogDiagnostics.ps1'
    if ($null -ne $logDiagnosticsScript) {
        try {
            $logDiagnosticsJson = & $logDiagnosticsScript -DeploymentRoot $deployment -WriteReport -AsJson -NoThrow
            Write-RedactedText 'reports/log-diagnostics.json' (($logDiagnosticsJson | Out-String).Trim())
            $logDiagnosticsResult = $logDiagnosticsJson | ConvertFrom-Json
            foreach ($finding in @($logDiagnosticsResult.findings)) {
                $findings.Add($finding)
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Log diagnostics report failed: $($_.Exception.Message)" $logDiagnosticsScript))
        }
    } else {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' 'Log diagnostics script was not found.' 'Test-FoAMonoLoaderLogDiagnostics.ps1'))
    }

    $validator = Resolve-ToolScript $ValidatorPath 'Verify-FoAMonoLoaderPackage.ps1'
    if ($null -ne $validator) {
        try {
            $packageJson = & $validator -PackageRoot $deployment -AllowRuntimeFiles -AsJson -NoThrow
            Write-RedactedText 'reports/package-verify.json' (($packageJson | Out-String).Trim())
            $packageResult = $packageJson | ConvertFrom-Json
            foreach ($finding in @($packageResult.findings)) {
                $findings.Add($finding)
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Package verification report failed: $($_.Exception.Message)" $validator))
        }
    } else {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' 'Package validator script was not found.' 'Verify-FoAMonoLoaderPackage.ps1'))
    }

    $quarantineManagerScript = Resolve-ToolScript $QuarantineManagerScriptPath 'Manage-FoAMonoLoaderPluginQuarantine.ps1'
    if ($null -ne $quarantineManagerScript) {
        try {
            $quarantineJson = & $quarantineManagerScript -DeploymentRoot $deployment -Mode List -WriteReport -AsJson -NoThrow
            Write-RedactedText 'reports/quarantine-manager.json' (($quarantineJson | Out-String).Trim())
            $quarantineResult = $quarantineJson | ConvertFrom-Json
            if ($null -ne $quarantineResult.duplicateResolutionEvidence) {
                Write-RedactedText 'reports/duplicate-resolution-evidence.json' ($quarantineResult.duplicateResolutionEvidence | ConvertTo-Json -Depth 14)
            }
            foreach ($finding in @($quarantineResult.findings)) {
                $findings.Add($finding)
            }
        } catch {
            $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' "Quarantine manager report failed: $($_.Exception.Message)" $quarantineManagerScript))
        }
    } else {
        $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Warning' 'Quarantine manager script was not found.' 'Manage-FoAMonoLoaderPluginQuarantine.ps1'))
    }

    Write-RedactedText 'reports/file-hashes.json' (Get-FileHashRows | ConvertTo-Json -Depth 8)

    foreach ($relativePath in @(
        'doorstop_config.ini',
        '.doorstop_version',
        'FoALoader.manifest.json',
        'FoALoader.vortex.contract.json',
        'BepInEx\config\BepInEx.cfg',
        'BepInEx\LogOutput.log'
    )) {
        $source = Join-Path $deployment $relativePath
        $bundleRelative = Join-Path 'files' ($relativePath.Replace('\', '/'))
        Add-RedactedFile $source $bundleRelative
    }

    $logRoot = Join-Path $deployment 'FoALoader\logs'
    if (Test-Path -LiteralPath $logRoot -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $logRoot -Recurse -File -Include '*.log', '*.txt', '*.json' -ErrorAction SilentlyContinue)) {
            Add-RedactedFile $file.FullName (Join-Path 'logs' (Get-RelativeDeploymentPath $file.FullName))
        }
    }

    $reportRoot = Join-Path $deployment 'FoALoader\reports'
    if (Test-Path -LiteralPath $reportRoot -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $reportRoot -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @('.json', '.txt', '.csv') })) {
            Add-RedactedFile $file.FullName (Join-Path 'collected-reports' (Get-RelativeDeploymentPath $file.FullName))
        }
    }

    foreach ($filter in @('FoALoader.installer.log', 'FoALoader.bootstrap.log', 'preloader_*.log', 'doorstop*.log', 'output_log*.txt')) {
        foreach ($file in @(Get-ChildItem -LiteralPath $deployment -Filter $filter -File -ErrorAction SilentlyContinue)) {
            Add-RedactedFile $file.FullName (Join-Path 'legacy-root-logs' $file.Name)
        }
    }

    $hasErrorsBeforeSummary = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
    $hasWarningsBeforeSummary = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0
    $summaryStatus = if ($hasErrorsBeforeSummary) { 'FAIL' } elseif ($hasWarningsBeforeSummary) { 'WARN' } else { 'PASS' }
    $summary = [pscustomobject]@{
        status = $summaryStatus
        bundleState = 'CREATED'
        deploymentRoot = '<DEPLOYMENT_ROOT>'
        packageRoot = if ([string]::IsNullOrWhiteSpace($package)) { $null } else { '<PACKAGE_ROOT>' }
        generatedAtUtc = [DateTime]::UtcNow.ToString('o')
        redaction = [pscustomobject]@{
            deploymentRoot = $true
            packageRoot = -not [string]::IsNullOrWhiteSpace($package)
            userProfile = -not [string]::IsNullOrWhiteSpace($env:USERPROFILE)
            username = -not [string]::IsNullOrWhiteSpace($env:USERNAME)
        }
        findings = $findings.ToArray()
    }
    Write-RedactedText 'support-summary.json' ($summary | ConvertTo-Json -Depth 12)

    Compress-Archive -Path (Join-Path $stagingRoot '*') -DestinationPath $bundlePath -Force
} catch {
    $findings.Add((New-Finding 'SUP-001' 'support-bundle' 'Error' "Support bundle creation failed: $($_.Exception.Message)" $supportRoot))
} finally {
    if (Test-Path -LiteralPath $stagingRoot -PathType Container) {
        Assert-PathInside $stagingRoot $supportRoot
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0
$status = if ($hasErrors) { 'FAIL' } elseif ($hasWarnings) { 'WARN' } else { 'PASS' }
$bundleState = if (Test-Path -LiteralPath $bundlePath -PathType Leaf) { 'CREATED' } else { 'FAILED' }

$result = [pscustomobject]@{
    status = $status
    bundleState = $bundleState
    deploymentRoot = $deployment
    packageRoot = $package
    supportRoot = $supportRoot
    bundlePath = if (Test-Path -LiteralPath $bundlePath -PathType Leaf) { $bundlePath } else { $null }
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if (($hasErrors -or $bundleState -ne 'CREATED') -and -not $NoThrow) {
    throw "FoA Mono Loader support bundle finished with status=$status bundleState=$bundleState."
}
