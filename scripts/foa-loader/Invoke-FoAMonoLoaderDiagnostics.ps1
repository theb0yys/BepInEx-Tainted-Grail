[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $PackageRoot,

    [string] $HealthScriptPath,

    [string] $PluginInventoryScriptPath,

    [string] $ValidatorPath,

    [string] $SupportBundleScriptPath,

    [string] $OutputRoot,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

$DiagnosticsReportRootRelativePath = 'FoALoader\reports\diagnostics'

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
        $candidates += (Join-Path $package $ScriptName)
    }
    $candidates += (Join-Path $deployment $ScriptName)
    $candidates += (Join-Path $PSScriptRoot $ScriptName)

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Convert-JsonOutput {
    param(
        [object] $JsonText,
        [string] $ComponentName,
        [string] $ScriptPath
    )

    try {
        return (($JsonText | Out-String).Trim() | ConvertFrom-Json)
    } catch {
        $findings.Add((New-Finding 'DIA-001' 'diagnostics' 'Error' "$ComponentName did not return valid JSON: $($_.Exception.Message)" $ScriptPath))
        return $null
    }
}

function Invoke-Component {
    param(
        [string] $Name,
        [string] $ScriptName,
        [string] $ExplicitPath,
        [hashtable] $Parameters
    )

    $script = Resolve-ToolScript $ExplicitPath $ScriptName
    if ($null -eq $script) {
        $findings.Add((New-Finding 'DIA-001' 'diagnostics' 'Error' "$Name script was not found." $ScriptName))
        return [pscustomobject]@{
            name = $Name
            script = $ScriptName
            status = 'FAIL'
            state = 'NOT_RUN'
            parsed = $null
        }
    }

    try {
        $json = & $script @Parameters
        $parsed = Convert-JsonOutput $json $Name $script
        if ($null -eq $parsed) {
            return [pscustomobject]@{
                name = $Name
                script = $script
                status = 'FAIL'
                state = 'INVALID_JSON'
                parsed = $null
            }
        }

        foreach ($finding in @($parsed.findings)) {
            $findings.Add($finding)
        }

        $state = $parsed.healthState
        if ([string]::IsNullOrWhiteSpace($state)) {
            $state = $parsed.pluginState
        }
        if ([string]::IsNullOrWhiteSpace($state)) {
            $state = $parsed.bundleState
        }
        if ([string]::IsNullOrWhiteSpace($state)) {
            $state = $parsed.mode
        }

        [pscustomobject]@{
            name = $Name
            script = $script
            status = $parsed.status
            state = $state
            parsed = $parsed
        }
    } catch {
        $findings.Add((New-Finding 'DIA-001' 'diagnostics' 'Error' "$Name failed: $($_.Exception.Message)" $script))
        [pscustomobject]@{
            name = $Name
            script = $script
            status = 'FAIL'
            state = 'EXCEPTION'
            parsed = $null
        }
    }
}

function Get-ComponentStatus {
    param([object[]] $Components)

    $componentStatuses = @($Components | ForEach-Object { [string] $_.status })
    if (@($componentStatuses | Where-Object { $_ -eq 'FAIL' }).Count -gt 0) {
        return 'FAIL'
    }
    if (@($componentStatuses | Where-Object { $_ -eq 'WARN' }).Count -gt 0) {
        return 'WARN'
    }
    return 'PASS'
}

try {
    $deployment = (Resolve-Path -LiteralPath $DeploymentRoot).Path
} catch {
    $deployment = $DeploymentRoot
}

$package = if ([string]::IsNullOrWhiteSpace($PackageRoot)) { $PSScriptRoot } elseif (Test-Path -LiteralPath $PackageRoot -PathType Container) { (Resolve-Path -LiteralPath $PackageRoot).Path } else { $PackageRoot }
$reportRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) { Join-Path $deployment $DiagnosticsReportRootRelativePath } else { $OutputRoot }
$findings = New-Object System.Collections.Generic.List[object]
$components = New-Object System.Collections.Generic.List[object]

if (-not (Test-Path -LiteralPath $deployment -PathType Container)) {
    $findings.Add((New-Finding 'FOA-001' 'diagnostics-input' 'Error' 'Deployment root does not exist.' $deployment))
} else {
    New-DirectorySafe $reportRoot

    $components.Add((Invoke-Component 'Deployment Health' 'Test-FoAMonoLoaderDeployment.ps1' $HealthScriptPath @{
        DeploymentRoot = $deployment
        AsJson = $true
        NoThrow = $true
    }))

    $components.Add((Invoke-Component 'Package Verification' 'Verify-FoAMonoLoaderPackage.ps1' $ValidatorPath @{
        PackageRoot = $deployment
        AllowRuntimeFiles = $true
        AsJson = $true
        NoThrow = $true
    }))

    $components.Add((Invoke-Component 'Plugin Inventory' 'Test-FoAMonoLoaderPlugins.ps1' $PluginInventoryScriptPath @{
        DeploymentRoot = $deployment
        WriteReport = $true
        AsJson = $true
        NoThrow = $true
    }))

    $preSupportStatus = Get-ComponentStatus -Components $components.ToArray()
    $preSupportState = if ($preSupportStatus -eq 'FAIL') { 'DIAGNOSTICS_FAILED' } elseif ($preSupportStatus -eq 'WARN') { 'DIAGNOSTICS_WARNING' } else { 'DIAGNOSTICS_READY' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $reportPath = Join-Path $reportRoot "FoALoaderDiagnostics_$stamp.json"
    $latestReportPath = Join-Path $reportRoot 'FoALoaderDiagnostics_latest.json'

    $preSupportResult = [pscustomobject]@{
        status = $preSupportStatus
        diagnosticsState = $preSupportState
        deploymentRoot = $deployment
        packageRoot = $package
        reportRoot = $reportRoot
        reportPath = $reportPath
        latestReportPath = $latestReportPath
        supportBundlePath = $null
        pluginJsonReportPath = $components | Where-Object { $_.name -eq 'Plugin Inventory' } | Select-Object -ExpandProperty parsed -ErrorAction SilentlyContinue | Select-Object -ExpandProperty jsonReportPath -ErrorAction SilentlyContinue
        pluginCsvReportPath = $components | Where-Object { $_.name -eq 'Plugin Inventory' } | Select-Object -ExpandProperty parsed -ErrorAction SilentlyContinue | Select-Object -ExpandProperty csvReportPath -ErrorAction SilentlyContinue
        checkedAtUtc = [DateTime]::UtcNow.ToString('o')
        components = $components.ToArray()
        findings = $findings.ToArray()
    }

    $preSupportJson = $preSupportResult | ConvertTo-Json -Depth 14
    Set-Content -LiteralPath $reportPath -Value $preSupportJson -Encoding UTF8
    Set-Content -LiteralPath $latestReportPath -Value $preSupportJson -Encoding UTF8

    $components.Add((Invoke-Component 'Support Bundle' 'New-FoAMonoLoaderSupportBundle.ps1' $SupportBundleScriptPath @{
        DeploymentRoot = $deployment
        PackageRoot = $package
        AsJson = $true
        NoThrow = $true
    }))
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0
$status = if ($hasErrors) { 'FAIL' } elseif ($hasWarnings) { 'WARN' } else { Get-ComponentStatus -Components $components.ToArray() }
$diagnosticsState = if ($status -eq 'FAIL') { 'DIAGNOSTICS_FAILED' } elseif ($status -eq 'WARN') { 'DIAGNOSTICS_WARNING' } else { 'DIAGNOSTICS_READY' }

if ([string]::IsNullOrWhiteSpace($reportPath) -and (Test-Path -LiteralPath $deployment -PathType Container)) {
    New-DirectorySafe $reportRoot
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $reportPath = Join-Path $reportRoot "FoALoaderDiagnostics_$stamp.json"
    $latestReportPath = Join-Path $reportRoot 'FoALoaderDiagnostics_latest.json'
}

$pluginComponent = $components | Where-Object { $_.name -eq 'Plugin Inventory' } | Select-Object -First 1
$supportComponent = $components | Where-Object { $_.name -eq 'Support Bundle' } | Select-Object -First 1

$result = [pscustomobject]@{
    status = $status
    diagnosticsState = $diagnosticsState
    deploymentRoot = $deployment
    packageRoot = $package
    reportRoot = if ([string]::IsNullOrWhiteSpace($reportRoot)) { $null } else { $reportRoot }
    reportPath = if ([string]::IsNullOrWhiteSpace($reportPath)) { $null } else { $reportPath }
    latestReportPath = if ([string]::IsNullOrWhiteSpace($latestReportPath)) { $null } else { $latestReportPath }
    supportBundlePath = if ($null -ne $supportComponent -and $null -ne $supportComponent.parsed) { $supportComponent.parsed.bundlePath } else { $null }
    pluginJsonReportPath = if ($null -ne $pluginComponent -and $null -ne $pluginComponent.parsed) { $pluginComponent.parsed.jsonReportPath } else { $null }
    pluginCsvReportPath = if ($null -ne $pluginComponent -and $null -ne $pluginComponent.parsed) { $pluginComponent.parsed.csvReportPath } else { $null }
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    components = $components.ToArray()
    findings = $findings.ToArray()
}

if (-not [string]::IsNullOrWhiteSpace($reportPath)) {
    $jsonText = $result | ConvertTo-Json -Depth 14
    Set-Content -LiteralPath $reportPath -Value $jsonText -Encoding UTF8
    Set-Content -LiteralPath $latestReportPath -Value $jsonText -Encoding UTF8
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 14
} else {
    $result
}

if (($status -eq 'FAIL') -and -not $NoThrow) {
    throw "FoA Mono Loader diagnostics failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
