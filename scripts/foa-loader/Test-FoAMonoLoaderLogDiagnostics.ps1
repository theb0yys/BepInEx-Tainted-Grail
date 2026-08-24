[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $OutputRoot,

    [int] $MaxLines = 8000,

    [switch] $WriteReport,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

$LogDiagnosticsReportRootRelativePath = 'FoALoader\reports\log-diagnostics'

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

function Read-TextFileShared {
    param([string] $Path)

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8, $true)
        try {
            return $reader.ReadToEnd()
        } finally {
            $reader.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
}

function Get-RelativeDeploymentPath {
    param([string] $Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $fullPath.Substring($root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

function Get-RuntimeEvidenceFiles {
    $evidence = New-Object System.Collections.Generic.List[string]
    foreach ($relativePath in @(
        'FoALoader.bootstrap.log',
        'output_log.txt'
    )) {
        $path = Join-Path $root $relativePath
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $evidence.Add((Get-RelativeDeploymentPath $path))
        }
    }

    foreach ($filter in @('doorstop_*.log', 'preloader_*.log')) {
        foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter $filter -File -ErrorAction SilentlyContinue)) {
            $evidence.Add((Get-RelativeDeploymentPath $file.FullName))
        }
    }

    foreach ($relativeRoot in @('FoALoader\logs\bootstrap', 'FoALoader\logs\doorstop')) {
        $logRoot = Join-Path $root $relativeRoot
        if (-not (Test-Path -LiteralPath $logRoot -PathType Container)) {
            continue
        }

        foreach ($file in @(Get-ChildItem -LiteralPath $logRoot -Recurse -File -Include '*.log', '*.txt' -ErrorAction SilentlyContinue)) {
            $evidence.Add((Get-RelativeDeploymentPath $file.FullName))
        }
    }

    $evidence.ToArray()
}

function Get-LogLines {
    param([string] $Text)

    $normalized = $Text -replace "`r`n", "`n" -replace "`r", "`n"
    $lines = @($normalized -split "`n")
    if ($MaxLines -gt 0 -and $lines.Count -gt $MaxLines) {
        return @($lines | Select-Object -Last $MaxLines)
    }

    $lines
}

function Add-RuleMatch {
    param(
        [string] $Code,
        [string] $Stage,
        [string] $Severity,
        [string] $Message,
        [string[]] $Patterns,
        [string[]] $Lines
    )

    $samples = New-Object System.Collections.Generic.List[string]
    foreach ($line in @($Lines)) {
        foreach ($pattern in $Patterns) {
            if ($line -match $pattern) {
                $trimmed = $line.Trim()
                if (-not [string]::IsNullOrWhiteSpace($trimmed) -and -not $samples.Contains($trimmed)) {
                    $samples.Add($trimmed)
                }
                break
            }
        }

        if ($samples.Count -ge 5) {
            break
        }
    }

    if ($samples.Count -eq 0) {
        return $null
    }

    $findingMessage = if ($samples.Count -eq 1) { "$Message Evidence: $($samples[0])" } else { "$Message Evidence samples: $($samples.Count)." }
    $findings.Add((New-Finding $Code $Stage $Severity $findingMessage 'BepInEx/LogOutput.log'))

    [pscustomobject]@{
        code = $Code
        stage = $Stage
        severity = $Severity
        message = $Message
        count = $samples.Count
        samples = $samples.ToArray()
    }
}

function Write-LogDiagnosticsSummary {
    param(
        [object] $Result,
        [string] $SummaryPath,
        [string] $LatestSummaryPath
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('FoA Mono Loader Log Diagnostics')
    $lines.Add('')
    $lines.Add("Status: $($Result.status)")
    $lines.Add("State: $($Result.logDiagnosticsState)")
    $lines.Add("Checked UTC: $($Result.checkedAtUtc)")
    $lines.Add("Deployment: $($Result.deploymentRoot)")
    $lines.Add("Log path: $($Result.logPath)")
    $lines.Add("Log present: $($Result.logPresent)")
    $lines.Add("Inspected lines: $($Result.inspectedLineCount)")
    $lines.Add('')
    $lines.Add('Checkpoints:')
    $lines.Add("- Preloader seen: $($Result.checkpoints.preloaderSeen)")
    $lines.Add("- Chainloader seen: $($Result.checkpoints.chainloaderSeen)")
    $lines.Add("- Plugin count: $($Result.checkpoints.pluginCount)")
    $lines.Add("- Runtime evidence files: $(@($Result.runtimeEvidenceFiles).Count)")
    if (@($Result.runtimeEvidenceFiles).Count -gt 0) {
        foreach ($evidence in @($Result.runtimeEvidenceFiles)) {
            $lines.Add("  - $evidence")
        }
    }

    $lines.Add('')
    $lines.Add('Rule matches:')
    if (@($Result.ruleMatches).Count -eq 0) {
        $lines.Add('- None')
    } else {
        foreach ($match in @($Result.ruleMatches)) {
            $lines.Add("- [$($match.severity)] $($match.code) $($match.stage) count=$($match.count) - $($match.message)")
            foreach ($sample in @($match.samples)) {
                $lines.Add("  > $sample")
            }
        }
    }

    $lines.Add('')
    $lines.Add('Findings:')
    if (@($Result.findings).Count -eq 0) {
        $lines.Add('- None')
    } else {
        foreach ($finding in @($Result.findings)) {
            $lines.Add("- [$($finding.severity)] $($finding.code) $($finding.stage) $($finding.path) - $($finding.message)")
        }
    }

    Set-Content -LiteralPath $SummaryPath -Value $lines.ToArray() -Encoding UTF8
    Set-Content -LiteralPath $LatestSummaryPath -Value $lines.ToArray() -Encoding UTF8
}

try {
    $root = (Resolve-Path -LiteralPath $DeploymentRoot).Path
} catch {
    $root = $DeploymentRoot
}

$findings = New-Object System.Collections.Generic.List[object]
$ruleMatches = New-Object System.Collections.Generic.List[object]
$reportRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) { Join-Path $root $LogDiagnosticsReportRootRelativePath } else { $OutputRoot }
$logPath = Join-Path $root 'BepInEx\LogOutput.log'
$relativeLogPath = 'BepInEx/LogOutput.log'
$runtimeEvidenceFiles = @()
$logPresent = $false
$inspectedLineCount = 0
$truncatedToLastLines = $false
$preloaderSeen = $false
$chainloaderSeen = $false
$pluginCount = $null

if (-not (Test-Path -LiteralPath $root -PathType Container)) {
    $findings.Add((New-Finding 'FOA-001' 'log-diagnostics-input' 'Error' 'Deployment root does not exist.' $root))
} else {
    $runtimeEvidenceFiles = @(Get-RuntimeEvidenceFiles)
    $logPresent = Test-Path -LiteralPath $logPath -PathType Leaf

    if (-not $logPresent) {
        if ($runtimeEvidenceFiles.Count -gt 0) {
            $findings.Add((New-Finding 'FOA-LDR-01' 'runtime-log' 'Error' 'Runtime bootstrap evidence exists, but BepInEx did not produce LogOutput.log.' $relativeLogPath))
        }
    } else {
        try {
            $text = Read-TextFileShared $logPath
            $lines = @(Get-LogLines $text)
            $inspectedLineCount = $lines.Count
            $totalLineCount = @(($text -replace "`r`n", "`n" -replace "`r", "`n") -split "`n").Count
            $truncatedToLastLines = $MaxLines -gt 0 -and $totalLineCount -gt $lines.Count

            $joined = $lines -join "`n"
            $preloaderSeen = $joined -match '(?im)(Preloader|FOA-BOOT-100|BepInEx\s+5\.4\.23\.5)'
            $chainloaderSeen = $joined -match '(?im)(Chainloader|plugins?\s+to\s+load|Loading\s+\[)'
            $pluginCountMatch = [regex]::Match($joined, '(?im)(\d+)\s+plugins?\s+to\s+load')
            if ($pluginCountMatch.Success) {
                $pluginCount = [int] $pluginCountMatch.Groups[1].Value
            }

            if (-not ($preloaderSeen -or $chainloaderSeen)) {
                $findings.Add((New-Finding 'FOA-LDR-01' 'runtime-log' 'Warning' 'BepInEx LogOutput.log exists, but it does not contain recognizable preloader or chainloader markers.' $relativeLogPath))
            }

            foreach ($match in @(
                (Add-RuleMatch 'FOA-PLG-04' 'runtime-log' 'Error' 'Runtime MissingMethodException suggests a plugin/game version mismatch.' @('MissingMethodException') $lines),
                (Add-RuleMatch 'FOA-PLG-05' 'runtime-log' 'Error' 'Type loading failed; the plugin may not match this game/runtime build.' @('ReflectionTypeLoadException', 'TypeLoadException') $lines),
                (Add-RuleMatch 'FOA-PLG-02' 'runtime-log' 'Error' 'A required assembly or hard dependency could not be loaded.' @('FileNotFoundException', 'FileLoadException', 'Could not load file or assembly', 'Could not load \[.*\] because it has missing dependencies') $lines),
                (Add-RuleMatch 'FOA-PLG-01' 'runtime-log' 'Warning' 'Duplicate plugin identity was reported by the chainloader.' @('Duplicate\s+(BepInPlugin\s+)?GUID', 'Duplicate\s+plugin', 'already loaded.*GUID') $lines),
                (Add-RuleMatch 'FOA-LOG-01' 'runtime-log' 'Error' 'Harmony patching failed at runtime.' @('\[Error\s*:\s*Harmony\]', 'Harmony.*failed', 'Failed\s+to\s+(apply\s+)?patch', 'Patch.*failed') $lines),
                (Add-RuleMatch 'FOA-ENV-02' 'runtime-log' 'Error' 'A file appears blocked by Windows Mark-of-the-Web or Zone.Identifier.' @('Zone\.Identifier', 'Mark-of-the-Web', 'blocked by Windows', 'blocked file') $lines),
                (Add-RuleMatch 'FOA-CFG-01' 'runtime-log' 'Warning' 'Configuration parsing reported a malformed or unreadable config file.' @('malformed.*config', 'config.*malformed', 'Config.*parse', 'Toml.*Exception', 'UnauthorizedAccessException') $lines)
            )) {
                if ($null -ne $match) {
                    $ruleMatches.Add($match)
                }
            }
        } catch {
            $findings.Add((New-Finding 'FOA-LDR-01' 'runtime-log' 'Error' "Could not read BepInEx LogOutput.log: $($_.Exception.Message)" $relativeLogPath))
        }
    }
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0
$status = if ($hasErrors) { 'FAIL' } elseif ($hasWarnings) { 'WARN' } else { 'PASS' }
$logDiagnosticsState = if ($hasErrors) {
    'LOG_ERRORS'
} elseif ($hasWarnings) {
    'LOG_WARNINGS'
} elseif (-not $logPresent) {
    'LOG_NOT_RUN'
} elseif ($chainloaderSeen) {
    'CHAINLOADER_LOG_HEALTHY'
} elseif ($preloaderSeen) {
    'PRELOADER_LOG_HEALTHY'
} else {
    'LOG_HEALTHY'
}

$jsonReportPath = $null
$textReportPath = $null
$latestJsonReportPath = $null
$latestTextReportPath = $null

if ($WriteReport -and (Test-Path -LiteralPath $root -PathType Container)) {
    New-DirectorySafe $reportRoot
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $jsonReportPath = Join-Path $reportRoot "FoALoaderLogDiagnostics_$stamp.json"
    $textReportPath = Join-Path $reportRoot "FoALoaderLogDiagnostics_$stamp.txt"
    $latestJsonReportPath = Join-Path $reportRoot 'FoALoaderLogDiagnostics_latest.json'
    $latestTextReportPath = Join-Path $reportRoot 'FoALoaderLogDiagnostics_latest.txt'
}

$result = [pscustomobject]@{
    status = $status
    logDiagnosticsState = $logDiagnosticsState
    deploymentRoot = $root
    reportRoot = if ($WriteReport) { $reportRoot } else { $null }
    jsonReportPath = $jsonReportPath
    textReportPath = $textReportPath
    latestJsonReportPath = $latestJsonReportPath
    latestTextReportPath = $latestTextReportPath
    logPath = if ($logPresent) { $logPath } else { $relativeLogPath }
    logPresent = $logPresent
    inspectedLineCount = $inspectedLineCount
    truncatedToLastLines = $truncatedToLastLines
    runtimeEvidenceFiles = $runtimeEvidenceFiles
    checkpoints = [pscustomobject]@{
        preloaderSeen = $preloaderSeen
        chainloaderSeen = $chainloaderSeen
        pluginCount = $pluginCount
    }
    ruleMatches = $ruleMatches.ToArray()
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    findings = $findings.ToArray()
}

if ($WriteReport -and -not [string]::IsNullOrWhiteSpace($jsonReportPath)) {
    $jsonText = $result | ConvertTo-Json -Depth 12
    Set-Content -LiteralPath $jsonReportPath -Value $jsonText -Encoding UTF8
    Set-Content -LiteralPath $latestJsonReportPath -Value $jsonText -Encoding UTF8
    Write-LogDiagnosticsSummary $result $textReportPath $latestTextReportPath
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if (($status -eq 'FAIL') -and -not $NoThrow) {
    throw "FoA Mono Loader log diagnostics failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
