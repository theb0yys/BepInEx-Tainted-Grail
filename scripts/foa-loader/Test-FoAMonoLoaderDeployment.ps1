[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $ValidatorPath,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'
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

function Resolve-ValidatorPath {
    param([string] $Root)

    if (-not [string]::IsNullOrWhiteSpace($ValidatorPath)) {
        return (Resolve-Path -LiteralPath $ValidatorPath).Path
    }

    $candidates = @(
        (Join-Path (Join-Path $Root $ToolScriptRootRelativePath) 'Verify-FoAMonoLoaderPackage.ps1'),
        (Join-Path $Root 'Verify-FoAMonoLoaderPackage.ps1'),
        (Join-Path $PSScriptRoot 'Verify-FoAMonoLoaderPackage.ps1')
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Read-OptionalFile {
    param([string] $Path)

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return Get-Content -LiteralPath $Path -Raw
    }

    return $null
}

$root = (Resolve-Path -LiteralPath $DeploymentRoot).Path

function Get-RelativeDeploymentPath {
    param([string] $Path)

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $fullPath.Substring($root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

$findings = New-Object System.Collections.Generic.List[object]
$validator = Resolve-ValidatorPath $root

function Get-UniqueLogFiles {
    param([object[]] $Files)

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    function Add-LogCandidate {
        param([object] $Candidate)

        if ($null -eq $Candidate) {
            return
        }

        if ($Candidate -is [System.Array]) {
            foreach ($item in $Candidate) {
                Add-LogCandidate $item
            }
            return
        }

        if ($Candidate -is [System.Collections.IEnumerable] -and -not ($Candidate -is [string]) -and -not ($Candidate -is [System.IO.FileInfo])) {
            foreach ($item in $Candidate) {
                Add-LogCandidate $item
            }
            return
        }

        $path = if ($Candidate -is [System.IO.FileInfo]) { $Candidate.FullName } else { [string] $Candidate }
        if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
            return
        }

        $fullPath = (Resolve-Path -LiteralPath $path).Path
        if ($seen.Add($fullPath)) {
            Get-Item -LiteralPath $fullPath
        }
    }

    foreach ($file in @($Files)) {
        Add-LogCandidate $file
    }
}

function Get-LogFiles {
    param(
        [string] $Root,
        [string] $RelativeDirectory,
        [string] $Filter
    )

    $directory = if ([string]::IsNullOrWhiteSpace($RelativeDirectory)) { $Root } else { Join-Path $Root $RelativeDirectory }
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        return @()
    }

    @(Get-ChildItem -LiteralPath $directory -Filter $Filter -File -ErrorAction SilentlyContinue)
}

if ([string]::IsNullOrWhiteSpace($validator)) {
    $findings.Add((New-Finding 'PKG-001' 'installer-contract' 'Error' 'FoA package validator could not be found.' 'Verify-FoAMonoLoaderPackage.ps1'))
} else {
    try {
        $packageJson = & $validator -PackageRoot $root -AsJson -NoThrow -AllowRuntimeFiles
        $packageResult = $packageJson | ConvertFrom-Json
        foreach ($finding in @($packageResult.findings)) {
            $findings.Add($finding)
        }
    } catch {
        $findings.Add((New-Finding 'PKG-001' 'installer-contract' 'Error' "FoA package validator could not run: $($_.Exception.Message)" $validator))
    }
}

$manifestPath = Join-Path $root 'FoALoader.manifest.json'
$installedStatePath = Join-Path $root 'FoALoader\state\FoALoader.installed-state.json'
$organizedLogRoot = Join-Path $root 'FoALoader\logs'
$bepInExLogPath = Join-Path $root 'BepInEx\LogOutput.log'
$bootstrapLogFiles = @(Get-UniqueLogFiles @(
    (Join-Path $root 'FoALoader.bootstrap.log'),
    (Get-LogFiles $root 'FoALoader\logs\bootstrap' 'FoALoader.bootstrap*.log')
))
$outputLogFiles = @(Get-UniqueLogFiles @(
    (Join-Path $root 'output_log.txt'),
    (Get-LogFiles $root 'FoALoader\logs\doorstop' 'output_log*.txt')
))
$nativeDoorstopLogs = @(Get-UniqueLogFiles @(
    (Get-LogFiles $root '' 'doorstop_*.log'),
    (Get-LogFiles $root 'FoALoader\logs\doorstop' 'doorstop_*.log')
))
$preloaderLogs = @(Get-UniqueLogFiles @(
    (Get-LogFiles $root '' 'preloader_*.log'),
    (Get-LogFiles $root 'FoALoader\logs\bootstrap' 'preloader_*.log')
))

$bootstrapLog = (@($bootstrapLogFiles) | ForEach-Object { Read-OptionalFile $_.FullName }) -join [Environment]::NewLine
$installedStateValid = $false
if (Test-Path -LiteralPath $installedStatePath -PathType Leaf) {
    try {
        $installedState = Get-Content -LiteralPath $installedStatePath -Raw | ConvertFrom-Json
        $installedStateValid = $installedState.schemaVersion -eq 'foa-loader-installed-state-v1'
        if (-not $installedStateValid) {
            $findings.Add((New-Finding 'OWN-001' 'ownership-state' 'Warning' 'Installed-state ownership record schema is not recognized.' 'FoALoader/state/FoALoader.installed-state.json'))
        }
    } catch {
        $findings.Add((New-Finding 'OWN-001' 'ownership-state' 'Warning' "Installed-state ownership record could not be parsed: $($_.Exception.Message)" 'FoALoader/state/FoALoader.installed-state.json'))
    }
}
$hasBootstrapError = $false
$hasBootstrapStarted = $false
$hasPreloaderStarted = $false
$hasPreloaderFinished = $false
$nativeDoorstopLatestPath = $null
$hasNativeDoorstopError = $false
$hasNativeDoorstopEnabled = $false
$hasNativeDoorstopManagedInvoke = $false

if ($nativeDoorstopLogs.Count -gt 0) {
    $nativeDoorstopLatest = $nativeDoorstopLogs | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    $nativeDoorstopLatestPath = $nativeDoorstopLatest.FullName
    $nativeDoorstopLog = Get-Content -LiteralPath $nativeDoorstopLatest.FullName -Raw
    $hasNativeDoorstopError = $nativeDoorstopLog -match 'DOORSTOP_DISABLE is set' -or
        $nativeDoorstopLog -match 'Doorstop disabled!' -or
        $nativeDoorstopLog -match 'Could not find target assembly' -or
        $nativeDoorstopLog -match 'Failed to install IAT hook' -or
        $nativeDoorstopLog -match 'Failed to open assembly' -or
        $nativeDoorstopLog -match 'Failed to load assembly' -or
        $nativeDoorstopLog -match 'Failed to load assembly image' -or
        $nativeDoorstopLog -match 'Failed to find method Doorstop\.Entrypoint:Start' -or
        $nativeDoorstopLog -match 'Error invoking code'
    $hasNativeDoorstopEnabled = $nativeDoorstopLog -match 'Doorstop enabled!' -or $nativeDoorstopLog -match 'Hooks installed'
    $hasNativeDoorstopManagedInvoke = $nativeDoorstopLog -match 'Invoking method' -or $nativeDoorstopLog -match 'Done'
}

if ($null -ne $bootstrapLog) {
    $hasBootstrapError = $bootstrapLog -match 'severity=ERROR' -or $bootstrapLog -match 'code=BEP-002'
    $hasBootstrapStarted = $bootstrapLog -match 'code=FOA-BOOT-001'
    $hasPreloaderStarted = $bootstrapLog -match 'code=FOA-BOOT-100'
    $hasPreloaderFinished = $bootstrapLog -match 'code=FOA-BOOT-199'
}

if ($hasBootstrapError) {
    $bootstrapFindingPath = if ($bootstrapLogFiles.Count -gt 0) { Get-RelativeDeploymentPath (($bootstrapLogFiles | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName) } else { 'FoALoader/logs/bootstrap/FoALoader.bootstrap.log' }
    $findings.Add((New-Finding 'BEP-002' 'runtime-health' 'Error' 'Bootstrap diagnostics reported an early preloader error.' $bootstrapFindingPath))
}

if ($hasNativeDoorstopError) {
    $findings.Add((New-Finding 'MON-002' 'native-bootstrap' 'Error' 'UnityDoorstop native diagnostics reported a bootstrap failure before or during managed preloader invocation.' (Get-RelativeDeploymentPath $nativeDoorstopLatestPath)))
} elseif ($nativeDoorstopLogs.Count -gt 0 -and -not $hasBootstrapStarted -and -not (Test-Path -LiteralPath $bepInExLogPath -PathType Leaf)) {
    $findings.Add((New-Finding 'MON-002' 'native-bootstrap' 'Warning' 'UnityDoorstop native diagnostics exist, but no managed FoA bootstrap or BepInEx chainloader log is present yet.' (Get-RelativeDeploymentPath $nativeDoorstopLatestPath)))
}

if ($preloaderLogs.Count -gt 0) {
    $preloaderFindingPath = Get-RelativeDeploymentPath (($preloaderLogs | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName)
    $findings.Add((New-Finding 'BEP-002' 'runtime-health' 'Error' 'preloader_*.log exists, indicating a preloader exception path was used.' $preloaderFindingPath))
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0

$healthState = 'DEPLOYED_VERIFIED'
if ($hasErrors) {
    $healthState = 'DEPLOYMENT_INVALID'
    if ($hasNativeDoorstopError) {
        $healthState = 'NATIVE_BOOTSTRAP_REPORTED_ERROR'
    } elseif ($hasBootstrapError -or $preloaderLogs.Count -gt 0) {
        $healthState = 'BOOTSTRAP_REPORTED_ERROR'
    }
} elseif (Test-Path -LiteralPath $bepInExLogPath -PathType Leaf) {
    $healthState = 'CHAINLOADER_LOG_PRESENT'
} elseif ($hasPreloaderFinished) {
    $healthState = 'PRELOADER_FINISHED'
} elseif ($hasPreloaderStarted -or $hasBootstrapStarted) {
    $healthState = 'PRELOADER_STARTED'
} elseif ($nativeDoorstopLogs.Count -gt 0) {
    $healthState = 'NATIVE_PROXY_ONLY'
}

$status = 'PASS'
if ($hasErrors) {
    $status = 'FAIL'
} elseif ($hasWarnings) {
    $status = 'WARN'
}

$result = [pscustomobject]@{
    status = $status
    healthState = $healthState
    deploymentRoot = $root
    manifestPath = $manifestPath
    logRoot = $organizedLogRoot
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    signals = [pscustomobject]@{
        manifestPresent = (Test-Path -LiteralPath $manifestPath -PathType Leaf)
        installedStatePresent = (Test-Path -LiteralPath $installedStatePath -PathType Leaf)
        installedStateValid = $installedStateValid
        localProxyPresent = (Test-Path -LiteralPath (Join-Path $root 'winhttp.dll') -PathType Leaf)
        organizedLogRootPresent = (Test-Path -LiteralPath $organizedLogRoot -PathType Container)
        nativeDoorstopLogCount = $nativeDoorstopLogs.Count
        nativeDoorstopLatestLog = if ($null -ne $nativeDoorstopLatestPath) { Get-RelativeDeploymentPath $nativeDoorstopLatestPath } else { $null }
        nativeDoorstopLatestHasError = $hasNativeDoorstopError
        nativeDoorstopEnabled = $hasNativeDoorstopEnabled
        nativeDoorstopManagedInvoke = $hasNativeDoorstopManagedInvoke
        bootstrapLogPresent = $bootstrapLogFiles.Count -gt 0
        outputLogPresent = $outputLogFiles.Count -gt 0
        bepinexLogPresent = (Test-Path -LiteralPath $bepInExLogPath -PathType Leaf)
        preloaderLogCount = $preloaderLogs.Count
    }
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader deployment health failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
