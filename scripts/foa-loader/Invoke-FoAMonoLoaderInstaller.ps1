[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $PackageRoot,

    [ValidateSet('Check', 'Repair', 'Deploy', 'Unblock', 'OrganizeLogs')]
    [string] $Mode = 'Check',

    [string] $HealthScriptPath,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

$FoALogRootRelativePath = 'FoALoader\logs'
$InstallerLogRelativePath = 'FoALoader\logs\installer\FoALoader.installer.log'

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

function Get-UniqueLogDestination {
    param(
        [string] $Root,
        [string] $Category,
        [System.IO.FileInfo] $Source
    )

    $logDirectory = Join-Path (Join-Path $Root $FoALogRootRelativePath) $Category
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
        [pscustomobject]@{ Category = 'doorstop'; Filter = 'doorstop_*.log' },
        [pscustomobject]@{ Category = 'doorstop'; Filter = 'output_log.txt' }
    )

    foreach ($set in $knownLogSets) {
        $files = @(Get-ChildItem -LiteralPath $Root -Filter $set.Filter -File -ErrorAction SilentlyContinue)
        foreach ($file in $files) {
            $destination = Get-UniqueLogDestination -Root $Root -Category $set.Category -Source $file
            if ([string]::Equals($file.FullName, $destination, [StringComparison]::OrdinalIgnoreCase)) {
                continue
            }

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

function Copy-ManifestFiles {
    param(
        [string] $SourceRoot,
        [string] $TargetRoot,
        [object] $Manifest,
        [bool] $OnlyWhenMissingOrMismatched
    )

    $actions = New-Object System.Collections.Generic.List[object]
    $manifestSourcePath = Join-Path $SourceRoot 'FoALoader.manifest.json'
    $manifestTargetPath = Join-Path $TargetRoot 'FoALoader.manifest.json'

    if (Test-Path -LiteralPath $manifestSourcePath -PathType Leaf) {
        $manifestNeedsCopy = -not (Test-Path -LiteralPath $manifestTargetPath -PathType Leaf)
        if (-not $manifestNeedsCopy -and $OnlyWhenMissingOrMismatched) {
            $manifestNeedsCopy = (Get-Sha256 $manifestTargetPath) -ne (Get-Sha256 $manifestSourcePath)
        } elseif (-not $OnlyWhenMissingOrMismatched) {
            $manifestNeedsCopy = $true
        }

        if ($manifestNeedsCopy) {
            Copy-Item -LiteralPath $manifestSourcePath -Destination $manifestTargetPath -Force
        }

        $actions.Add([pscustomobject]@{
            action = if ($manifestNeedsCopy) { 'copied' } else { 'unchanged' }
            path = 'FoALoader.manifest.json'
            copied = $manifestNeedsCopy
        })
    } else {
        $actions.Add([pscustomobject]@{
            action = 'source-missing'
            path = 'FoALoader.manifest.json'
            copied = $false
        })
    }

    foreach ($entry in @($Manifest.directories)) {
        $relativePath = ([string] $entry.path).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
        $targetPath = Join-Path $TargetRoot $relativePath

        $needsCreate = -not (Test-Path -LiteralPath $targetPath -PathType Container)
        if ($needsCreate) {
            New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
        }

        $actions.Add([pscustomobject]@{
            action = if ($needsCreate) { 'created-directory' } else { 'unchanged-directory' }
            path = $entry.path
            copied = $needsCreate
        })
    }

    foreach ($entry in @($Manifest.files)) {
        $relativePath = ([string] $entry.path).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
        $sourcePath = Join-Path $SourceRoot $relativePath
        $targetPath = Join-Path $TargetRoot $relativePath

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $actions.Add([pscustomobject]@{
                action = 'source-missing'
                path = $entry.path
                copied = $false
            })
            continue
        }

        $needsCopy = -not (Test-Path -LiteralPath $targetPath -PathType Leaf)
        if (-not $needsCopy -and $OnlyWhenMissingOrMismatched) {
            $needsCopy = (Get-Sha256 $targetPath) -ne $entry.sha256
        } elseif (-not $OnlyWhenMissingOrMismatched) {
            $needsCopy = $true
        }

        if ($needsCopy) {
            $targetDirectory = Split-Path -Parent $targetPath
            if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
                New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
            }

            Copy-Item -LiteralPath $sourcePath -Destination $targetPath -Force
        }

        $actions.Add([pscustomobject]@{
            action = if ($needsCopy) { 'copied' } else { 'unchanged' }
            path = $entry.path
            copied = $needsCopy
        })
    }

    $actions.ToArray()
}

function Clear-ZoneIdentifierStreams {
    param([string] $Root)

    $actions = New-Object System.Collections.Generic.List[object]
    try {
        $streams = Get-ChildItem -LiteralPath $Root -Recurse -File |
            ForEach-Object {
                Get-Item -LiteralPath $_.FullName -Stream Zone.Identifier -ErrorAction SilentlyContinue
            }

        foreach ($stream in @($streams)) {
            if ($null -eq $stream) {
                continue
            }

            $relativePath = $stream.FileName.Substring($Root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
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

$package = $PSScriptRoot
if ($Mode -eq 'Repair' -or $Mode -eq 'Deploy') {
    if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
        $PackageRoot = $PSScriptRoot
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
$healthScript = Resolve-HealthScriptPath $deployment
$findings = New-Object System.Collections.Generic.List[object]
$actions = @()

$before = Invoke-DeploymentHealth $deployment $healthScript
Write-InstallerLog $deployment "mode=$Mode beforeStatus=$($before.status) beforeHealthState=$($before.healthState)" | Out-Null

if ($Mode -eq 'Repair' -or $Mode -eq 'Deploy') {
    try {
        $manifest = Read-PackageManifest $package
        $actions = @(Copy-ManifestFiles -SourceRoot $package -TargetRoot $deployment -Manifest $manifest -OnlyWhenMissingOrMismatched:($Mode -eq 'Repair'))
        Write-InstallerLog $deployment "mode=$Mode copied=$(@($actions | Where-Object { $_.copied }).Count) source=$package" | Out-Null
    } catch {
        $findings.Add((New-InstallerFinding 'PKG-001' 'installer-repair' 'Error' "Repair/redeploy failed: $($_.Exception.Message)" $package))
        Write-InstallerLog $deployment "mode=$Mode repairError=$($_.Exception.Message)" | Out-Null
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

$after = Invoke-DeploymentHealth $deployment $healthScript
Write-InstallerLog $deployment "mode=$Mode afterStatus=$($after.status) afterHealthState=$($after.healthState)" | Out-Null

foreach ($finding in @($after.findings)) {
    $findings.Add($finding)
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
    healthState = $after.healthState
    deploymentRoot = $deployment
    packageRoot = $package
    logPath = (Join-Path $deployment $InstallerLogRelativePath)
    logRoot = (Join-Path $deployment $FoALogRootRelativePath)
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    before = $before
    after = $after
    actions = @($actions)
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 10
} else {
    Write-Host "FoA Mono Loader installer $Mode status=$status healthState=$($after.healthState)"
    foreach ($finding in @($findings)) {
        Write-Host "[$($finding.severity)] $($finding.code) $($finding.stage) $($finding.path): $($finding.message)"
    }
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader installer $Mode failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
