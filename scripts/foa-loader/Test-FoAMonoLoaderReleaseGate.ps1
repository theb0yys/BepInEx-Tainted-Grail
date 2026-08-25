[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot,
    [string] $ArtifactPath,
    [string] $WorkRoot,
    [switch] $SkipDesktopToolStartupSmoke,
    [switch] $SkipDesktopToolScreenshotRegression,
    [switch] $SkipNexusReputationLock,
    [switch] $AllowNexusReputationReset,
    [switch] $AsJson,
    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
} else {
    $RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
}

if ([string]::IsNullOrWhiteSpace($PackageRoot)) {
    $PackageRoot = Join-Path $RepositoryRoot 'bin\dist\win_x64'
}
$PackageRoot = (Resolve-Path -LiteralPath $PackageRoot).Path

if ([string]::IsNullOrWhiteSpace($ArtifactPath)) {
    $artifactCandidates = @(Get-ChildItem -LiteralPath (Join-Path $RepositoryRoot 'bin\dist') -Filter 'FoA_Mono_Loader_win_x64_v*_BepInEx_*.zip' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending)
    if ($artifactCandidates.Count -gt 0) {
        $ArtifactPath = $artifactCandidates[0].FullName
    }
}

if (-not [string]::IsNullOrWhiteSpace($ArtifactPath)) {
    $ArtifactPath = (Resolve-Path -LiteralPath $ArtifactPath).Path
}

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $RepositoryRoot 'bin\foa-loader-release-gate'
}
$WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)

$binRoot = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin'))
$binPrefix = $binRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "WorkRoot must stay under the repository bin directory. WorkRoot: $WorkRoot"
}

if (Test-Path -LiteralPath $WorkRoot) {
    Remove-Item -LiteralPath $WorkRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null

$evidenceRoot = Join-Path $WorkRoot 'evidence'
New-Item -ItemType Directory -Path $evidenceRoot -Force | Out-Null

$findings = New-Object System.Collections.Generic.List[object]
$caseResults = New-Object System.Collections.Generic.List[object]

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

function Add-Finding {
    param(
        [string] $Code,
        [string] $Stage,
        [string] $Severity,
        [string] $Message,
        [string] $Path
    )

    $findings.Add((New-Finding $Code $Stage $Severity $Message $Path))
}

function Assert-Gate {
    param(
        [bool] $Condition,
        [string] $Message,
        [string] $Path = ''
    )

    if (-not $Condition) {
        Add-Finding 'REL-001' 'release-gate' 'Error' $Message $Path
    }
}

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Get-SafeEvidenceName {
    param([string] $Name)
    $Name -replace '[^A-Za-z0-9_.-]', '_'
}

function Write-EvidenceText {
    param(
        [string] $CaseName,
        [string] $Suffix,
        [string] $Content
    )

    $safeName = Get-SafeEvidenceName $CaseName
    $path = Join-Path $evidenceRoot "$safeName.$Suffix"
    Set-Content -LiteralPath $path -Value $Content
    $path
}

function Read-PackageManifest {
    $manifestPath = Join-Path $PackageRoot 'FoALoader.manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "FoALoader.manifest.json is missing from package root: $PackageRoot"
    }

    Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
}

function Get-ManifestEntry {
    param(
        [object] $Manifest,
        [string] $RelativePath
    )

    @($Manifest.files) |
        Where-Object { ([string] $_.path).Replace('\', '/') -eq $RelativePath.Replace('\', '/') } |
        Select-Object -First 1
}

function Assert-ManifestFileHashes {
    param(
        [object] $Manifest,
        [string] $DeploymentRoot,
        [string] $CaseName
    )

    foreach ($entry in @($Manifest.files)) {
        $relativePath = ([string] $entry.path).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
        $deployedPath = Join-Path $DeploymentRoot $relativePath
        if (-not (Test-Path -LiteralPath $deployedPath -PathType Leaf)) {
            Add-Finding 'PKG-001' $CaseName 'Error' 'Manifest file was not deployed.' $entry.path
            continue
        }

        $actualHash = Get-Sha256 $deployedPath
        if ($actualHash -ne $entry.sha256) {
            Add-Finding 'PKG-001' $CaseName 'Error' "Manifest hash mismatch after installer action. Expected $($entry.sha256), found $actualHash." $entry.path
        }
    }
}

function Assert-ManifestDirectories {
    param(
        [object] $Manifest,
        [string] $DeploymentRoot,
        [string] $CaseName
    )

    foreach ($entry in @($Manifest.directories)) {
        $relativePath = ([string] $entry.path).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
        $deployedPath = Join-Path $DeploymentRoot $relativePath
        if (-not (Test-Path -LiteralPath $deployedPath -PathType Container)) {
            Add-Finding 'PKG-001' $CaseName 'Error' 'Manifest directory was not deployed.' $entry.path
        }
    }
}

function Assert-ArchiveContainsDeploymentDirectories {
    param([string] $ZipPath)

    Assert-Gate (-not [string]::IsNullOrWhiteSpace($ZipPath)) 'Release artifact zip was not found for archive deployment-directory proof.' 'bin/dist'
    if ([string]::IsNullOrWhiteSpace($ZipPath)) {
        return
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $entryNames = @($zip.Entries | ForEach-Object { $_.FullName })
    } finally {
        $zip.Dispose()
    }

    foreach ($requiredPrefix in @('BepInEx/plugins/', 'BepInEx/patchers/')) {
        $hasEntry = @($entryNames | Where-Object {
            $_.Equals($requiredPrefix, [StringComparison]::OrdinalIgnoreCase) -or
            $_.StartsWith($requiredPrefix, [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0

        Assert-Gate $hasEntry "Release artifact does not preserve extractable path '$requiredPrefix'." $ZipPath
    }
}

function Invoke-ArchiveDesktopToolExtractionSmoke {
    param(
        [string] $CaseName,
        [string] $ZipPath,
        [string] $Executable
    )

    $extractRoot = Join-Path $WorkRoot $CaseName
    $screenshotPath = Join-Path $evidenceRoot "$CaseName.png"
    $captureTempPath = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}.archive-smoke.png" -f ([Guid]::NewGuid().ToString('N')))
    $startedAt = [DateTime]::UtcNow
    $exitCode = $null
    $errorText = ''
    $exePath = Join-Path $extractRoot $Executable
    $screenshotExists = $false

    try {
        if (Test-Path -LiteralPath $extractRoot) {
            Remove-Item -LiteralPath $extractRoot -Recurse -Force
        }
        New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
        Expand-Archive -LiteralPath $ZipPath -DestinationPath $extractRoot -Force

        if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw "Extracted desktop executable is missing: $exePath"
        }

        $process = Start-Process -FilePath $exePath -WorkingDirectory $extractRoot -ArgumentList @('--capture-ui-screenshot', $captureTempPath) -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
        if (Test-Path -LiteralPath $captureTempPath -PathType Leaf) {
            Copy-Item -LiteralPath $captureTempPath -Destination $screenshotPath -Force
            Remove-Item -LiteralPath $captureTempPath -Force -ErrorAction SilentlyContinue
        }
        $screenshotExists = Test-Path -LiteralPath $screenshotPath -PathType Leaf
    } catch {
        $errorText = $_.Exception.ToString()
    }

    $evidence = [pscustomobject]@{
        case = $CaseName
        archive = $ZipPath
        extractRoot = $extractRoot
        executable = $exePath
        startedAtUtc = $startedAt.ToString('o')
        exitCode = $exitCode
        captureTempPath = $captureTempPath
        screenshotPath = $screenshotPath
        screenshotExists = $screenshotExists
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'archive-desktop-smoke.json' ($evidence | ConvertTo-Json -Depth 6)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @('--capture-ui-screenshot', $captureTempPath)
        workingDirectory = $extractRoot
        exitCode = $exitCode
        uiOutputPath = $evidencePath
        parsed = $evidence
        screenshotPath = $screenshotPath
    }
}

function Get-ZipEntries {
    param([string] $ZipPath)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        @($zip.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
    } finally {
        $zip.Dispose()
    }
}

function Get-ZipEntryText {
    param(
        [string] $ZipPath,
        [string] $EntryName
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $normalizedEntryName = $EntryName.Replace('\', '/')
        $entry = $zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $normalizedEntryName } | Select-Object -First 1
        if ($null -eq $entry) {
            return $null
        }

        $reader = New-Object System.IO.StreamReader($entry.Open())
        try {
            return $reader.ReadToEnd()
        } finally {
            $reader.Dispose()
        }
    } finally {
        $zip.Dispose()
    }
}

function Set-ZoneIdentifier {
    param([string] $Path)

    Set-Content -LiteralPath $Path -Stream Zone.Identifier -Value "[ZoneTransfer]`nZoneId=3"
}

function Test-ZoneIdentifier {
    param([string] $Path)

    $null -ne (Get-Item -LiteralPath $Path -Stream Zone.Identifier -ErrorAction SilentlyContinue)
}

function Assert-ReleaseProvenance {
    param(
        [object] $Manifest,
        [object] $Contract,
        [string] $ZipPath
    )

    Assert-Gate ($Manifest.version -eq $Contract.version) "Manifest version '$($Manifest.version)' does not match contract version '$($Contract.version)'." 'FoALoader.vortex.contract.json'
    Assert-Gate (-not [string]::IsNullOrWhiteSpace($ZipPath)) 'Release artifact zip was not found for provenance proof.' 'bin/dist'
    if ([string]::IsNullOrWhiteSpace($ZipPath)) {
        return
    }

    $artifactName = Split-Path -Leaf $ZipPath
    $expectedArtifactName = "FoA_Mono_Loader_win_x64_v$($Manifest.version)_BepInEx_$($Manifest.components.BepInEx).zip"
    Assert-Gate ($artifactName -eq $expectedArtifactName) "Release artifact name '$artifactName' does not match manifest version/components '$expectedArtifactName'." $ZipPath

    $artifactHash = Get-Sha256 $ZipPath
    $shaPath = "$ZipPath.sha256"
    Assert-Gate (Test-Path -LiteralPath $shaPath -PathType Leaf) 'Release artifact SHA-256 sidecar is missing.' $shaPath
    if (Test-Path -LiteralPath $shaPath -PathType Leaf) {
        $shaText = Get-Content -LiteralPath $shaPath -Raw
        Assert-Gate ($shaText -match [regex]::Escape($artifactHash)) 'Release artifact SHA-256 sidecar does not contain the artifact hash.' $shaPath
        Assert-Gate ($shaText -match [regex]::Escape($artifactName)) 'Release artifact SHA-256 sidecar does not contain the artifact filename.' $shaPath
    }

    $attestationPath = "$ZipPath.attestation.json"
    Assert-Gate (Test-Path -LiteralPath $attestationPath -PathType Leaf) 'Release artifact attestation is missing.' $attestationPath
    if (Test-Path -LiteralPath $attestationPath -PathType Leaf) {
        try {
            $attestation = Get-Content -LiteralPath $attestationPath -Raw | ConvertFrom-Json
            Assert-Gate ($attestation.schemaVersion -eq 'foa-loader-package-attestation-v1') 'Release attestation schema is wrong.' $attestationPath
            Assert-Gate ($attestation.version -eq $Manifest.version) "Release attestation version '$($attestation.version)' does not match manifest version '$($Manifest.version)'." $attestationPath
            Assert-Gate ($attestation.artifact -eq $artifactName) "Release attestation artifact '$($attestation.artifact)' does not match zip filename '$artifactName'." $attestationPath
            Assert-Gate ($attestation.sha256 -eq $artifactHash) 'Release attestation hash does not match the artifact hash.' $attestationPath
            Assert-Gate ($attestation.sourceCommit -eq $Manifest.sourceCommit) 'Release attestation source commit does not match the manifest source commit.' $attestationPath
            Assert-Gate ($attestation.components.BepInEx -eq $Manifest.components.BepInEx) 'Release attestation BepInEx version does not match the manifest.' $attestationPath
            Assert-Gate ($attestation.components.UnityDoorstop -eq $Manifest.components.UnityDoorstop) 'Release attestation UnityDoorstop version does not match the manifest.' $attestationPath
            Assert-Gate ($attestation.components.UnityDoorstopWindowsFlavor -eq $Manifest.components.UnityDoorstopWindowsFlavor) 'Release attestation Doorstop Windows flavor does not match the manifest.' $attestationPath
        } catch {
            Add-Finding 'REL-001' 'release-provenance' 'Error' "Release attestation could not be parsed: $($_.Exception.Message)" $attestationPath
        }
    }
}

function New-DeploymentFromPackage {
    param([string] $Name)

    $deploymentRoot = Join-Path $WorkRoot $Name
    if (Test-Path -LiteralPath $deploymentRoot) {
        Remove-Item -LiteralPath $deploymentRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $deploymentRoot -Force | Out-Null
    Get-ChildItem -LiteralPath $PackageRoot -Force | Copy-Item -Destination $deploymentRoot -Recurse -Force
    $deploymentRoot
}

function New-EmptyDeployment {
    param([string] $Name)

    $deploymentRoot = Join-Path $WorkRoot $Name
    if (Test-Path -LiteralPath $deploymentRoot) {
        Remove-Item -LiteralPath $deploymentRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $deploymentRoot -Force | Out-Null
    $deploymentRoot
}

function Resolve-ContractArguments {
    param(
        [object[]] $Arguments,
        [string] $DeploymentRoot,
        [hashtable] $Tokens = @{}
    )

    @($Arguments) | ForEach-Object {
        $resolved = ([string] $_).
            Replace('{gameRoot}', $DeploymentRoot).
            Replace('{packageRoot}', $PackageRoot)
        foreach ($key in @($Tokens.Keys)) {
            $resolved = $resolved.Replace("{$key}", [string] $Tokens[$key])
        }

        $resolved
    }
}

function Invoke-ContractCommand {
    param(
        [string] $CaseName,
        [string] $Command,
        [object[]] $Arguments,
        [string] $DeploymentRoot,
        [string] $LogFileName,
        [hashtable] $Tokens = @{}
    )

    $resolvedArguments = @(Resolve-ContractArguments $Arguments $DeploymentRoot $Tokens)
    $rawObjects = @()
    $exitCode = 0

    Push-Location -LiteralPath $PackageRoot
    try {
        $rawObjects = & $Command @resolvedArguments 2>&1
        $exitCode = $LASTEXITCODE
    } catch {
        $rawObjects = @($_.Exception.ToString())
        $exitCode = 1
    } finally {
        Pop-Location
    }

    if ($null -eq $exitCode) {
        $exitCode = 0
    }

    $rawText = (@($rawObjects) | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
    $uiOutputPath = Write-EvidenceText $CaseName 'ui.json' $rawText
    $parsed = $null

    try {
        if (-not [string]::IsNullOrWhiteSpace($rawText)) {
            $parsed = $rawText | ConvertFrom-Json
        }
    } catch {
        Add-Finding 'REL-001' $CaseName 'Error' "Installer UI output was not valid JSON: $($_.Exception.Message)" $uiOutputPath
    }

    $installerLogPath = $null
    $installerLogEvidencePath = $null
    if (-not [string]::IsNullOrWhiteSpace($LogFileName)) {
        $installerLogPath = Join-Path $DeploymentRoot $LogFileName
        if (Test-Path -LiteralPath $installerLogPath -PathType Leaf) {
            $installerLogText = Get-Content -LiteralPath $installerLogPath -Raw
            $installerLogEvidencePath = Write-EvidenceText $CaseName 'installer.log' $installerLogText
        }
    }

    [pscustomobject]@{
        case = $CaseName
        command = $Command
        arguments = $resolvedArguments
        workingDirectory = $PackageRoot
        deploymentRoot = $DeploymentRoot
        exitCode = $exitCode
        uiOutputPath = $uiOutputPath
        installerLogPath = $installerLogPath
        installerLogEvidencePath = $installerLogEvidencePath
        parsed = $parsed
    }
}

function Invoke-DesktopToolStartupSmoke {
    param(
        [string] $CaseName,
        [string] $Executable
    )

    $exePath = Join-Path $PackageRoot $Executable
    $startedAt = [DateTime]::UtcNow
    $processId = $null
    $stillRunningAfterDelay = $false
    $exitCode = $null
    $errorText = ''
    $closedByGate = $false

    try {
        $process = Start-Process -FilePath $exePath -WorkingDirectory $PackageRoot -WindowStyle Hidden -PassThru -ErrorAction Stop
        $processId = $process.Id
        Start-Sleep -Seconds 3
        $process.Refresh()
        $stillRunningAfterDelay = -not $process.HasExited

        if ($stillRunningAfterDelay) {
            $closed = $process.CloseMainWindow()
            Start-Sleep -Milliseconds 500
            $process.Refresh()
            if (-not $process.HasExited) {
                Stop-Process -Id $process.Id -Force
                $closedByGate = $true
            } else {
                $closedByGate = $closed
            }

            $exitCode = 'closed-by-release-gate'
        } else {
            $exitCode = $process.ExitCode
        }
    } catch {
        $errorText = $_.Exception.ToString()
    }

    $evidence = [pscustomobject]@{
        case = $CaseName
        executable = $exePath
        startedAtUtc = $startedAt.ToString('o')
        processId = $processId
        stillRunningAfterDelay = $stillRunningAfterDelay
        exitCode = $exitCode
        closedByGate = $closedByGate
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'desktop-startup.json' ($evidence | ConvertTo-Json -Depth 6)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @()
        workingDirectory = $PackageRoot
        exitCode = $exitCode
        uiOutputPath = $evidencePath
        parsed = $evidence
    }
}

function Invoke-DesktopToolTinyPaintRegression {
    param(
        [string] $CaseName,
        [string] $Executable,
        [string] $Mode
    )

    $exePath = Join-Path $PackageRoot $Executable
    $outputTempPath = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}.tiny-paint.txt" -f ([Guid]::NewGuid().ToString('N')))
    $outputPath = Join-Path $evidenceRoot "$CaseName.txt"
    $startedAt = [DateTime]::UtcNow
    $exitCode = $null
    $errorText = ''
    $outputExists = $false

    try {
        $process = Start-Process -FilePath $exePath -WorkingDirectory $PackageRoot -ArgumentList @($Mode, $outputTempPath) -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
        if (Test-Path -LiteralPath $outputTempPath -PathType Leaf) {
            Copy-Item -LiteralPath $outputTempPath -Destination $outputPath -Force
            Remove-Item -LiteralPath $outputTempPath -Force -ErrorAction SilentlyContinue
        }
        $outputExists = Test-Path -LiteralPath $outputPath -PathType Leaf
    } catch {
        $errorText = $_.Exception.ToString()
    }

    $evidence = [pscustomobject]@{
        case = $CaseName
        executable = $exePath
        mode = $Mode
        startedAtUtc = $startedAt.ToString('o')
        exitCode = $exitCode
        outputPath = $outputPath
        outputExists = $outputExists
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'tiny-paint-regression.json' ($evidence | ConvertTo-Json -Depth 6)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @($Mode, $outputTempPath)
        workingDirectory = $PackageRoot
        exitCode = $exitCode
        uiOutputPath = $evidencePath
        parsed = $evidence
        outputPath = $outputPath
    }
}

function Invoke-ReportPageNavigationRegression {
    param(
        [string] $CaseName,
        [string] $Executable,
        [string] $Mode
    )

    $exePath = Join-Path $PackageRoot $Executable
    $outputTempPath = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}.report-pages.json" -f ([Guid]::NewGuid().ToString('N')))
    $outputPath = Join-Path $evidenceRoot "$CaseName.json"
    $startedAt = [DateTime]::UtcNow
    $exitCode = $null
    $errorText = ''
    $outputExists = $false
    $parsed = $null
    $copiedScreenshotRoot = Join-Path $evidenceRoot "$CaseName.pages"

    try {
        $process = Start-Process -FilePath $exePath -WorkingDirectory $PackageRoot -ArgumentList @($Mode, $outputTempPath) -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
        if (Test-Path -LiteralPath $outputTempPath -PathType Leaf) {
            Copy-Item -LiteralPath $outputTempPath -Destination $outputPath -Force
            Remove-Item -LiteralPath $outputTempPath -Force -ErrorAction SilentlyContinue
            $outputExists = $true
            $parsed = Get-Content -LiteralPath $outputPath -Raw | ConvertFrom-Json
            if ($parsed -and (Test-Path -LiteralPath $parsed.screenshotRoot -PathType Container)) {
                if (Test-Path -LiteralPath $copiedScreenshotRoot) {
                    Remove-Item -LiteralPath $copiedScreenshotRoot -Recurse -Force
                }
                Copy-Item -LiteralPath $parsed.screenshotRoot -Destination $copiedScreenshotRoot -Recurse -Force
            }
        }
    } catch {
        $errorText = $_.Exception.ToString()
    }

    $evidence = [pscustomobject]@{
        case = $CaseName
        executable = $exePath
        mode = $Mode
        startedAtUtc = $startedAt.ToString('o')
        exitCode = $exitCode
        outputPath = $outputPath
        outputExists = $outputExists
        parsedStatus = if ($parsed) { $parsed.status } else { $null }
        pageCount = if ($parsed) { $parsed.pageCount } else { 0 }
        screenshotRoot = if ($parsed) { $parsed.screenshotRoot } else { $null }
        copiedScreenshotRoot = $copiedScreenshotRoot
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'report-page-navigation-regression.json' ($evidence | ConvertTo-Json -Depth 8)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @($Mode, $outputTempPath)
        workingDirectory = $PackageRoot
        exitCode = $exitCode
        uiOutputPath = $evidencePath
        parsed = $evidence
        toolOutputPath = $outputPath
        toolParsed = $parsed
    }
}

function Invoke-StartupSelfRepairRegression {
    param(
        [string] $CaseName,
        [string] $Executable,
        [string] $Mode
    )

    $caseRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}-{1}" -f $CaseName, ([Guid]::NewGuid().ToString('N')))
    New-Item -ItemType Directory -Path $caseRoot -Force | Out-Null
    Get-ChildItem -LiteralPath $PackageRoot -Force | Copy-Item -Destination $caseRoot -Recurse -Force

    $pluginReportDir = Join-Path $caseRoot 'FoALoader\reports\plugin-inventory'
    $duplicateResolverReportDir = Join-Path $caseRoot 'FoALoader\reports\duplicate-resolver'
    $quarantineManagerReportDir = Join-Path $caseRoot 'FoALoader\reports\quarantine-manager'
    $diagnosticsReportDir = Join-Path $caseRoot 'FoALoader\reports\diagnostics'
    New-Item -ItemType Directory -Path $pluginReportDir -Force | Out-Null
    New-Item -ItemType Directory -Path $duplicateResolverReportDir -Force | Out-Null
    New-Item -ItemType Directory -Path $quarantineManagerReportDir -Force | Out-Null
    New-Item -ItemType Directory -Path $diagnosticsReportDir -Force | Out-Null

    $pluginReportPath = Join-Path $pluginReportDir 'FoALoaderPluginInventory_latest.json'
    $duplicateResolverReportPath = Join-Path $duplicateResolverReportDir 'FoALoaderDuplicateResolver_latest.json'
    $quarantineManagerReportPath = Join-Path $quarantineManagerReportDir 'FoALoaderQuarantineManager_latest.json'
    $diagnosticsReportPath = Join-Path $diagnosticsReportDir 'FoALoaderDiagnostics_latest.json'
    Set-Content -LiteralPath $pluginReportPath -Value '{ malformed plugin inventory' -NoNewline
    Set-Content -LiteralPath $duplicateResolverReportPath -Value '{}'
    Set-Content -LiteralPath $quarantineManagerReportPath -Value '{}'
    Set-Content -LiteralPath $diagnosticsReportPath -Value '"old scalar diagnostics report"' -NoNewline

    $exePath = Join-Path $caseRoot $Executable
    $outputTempPath = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}.startup-self-repair.json" -f ([Guid]::NewGuid().ToString('N')))
    $outputPath = Join-Path $evidenceRoot "$CaseName.json"
    $startedAt = [DateTime]::UtcNow
    $exitCode = $null
    $errorText = ''
    $outputExists = $false
    $parsed = $null

    try {
        $process = Start-Process -FilePath $exePath -WorkingDirectory $caseRoot -ArgumentList @($Mode, $caseRoot, $outputTempPath) -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
        if (Test-Path -LiteralPath $outputTempPath -PathType Leaf) {
            Copy-Item -LiteralPath $outputTempPath -Destination $outputPath -Force
            Remove-Item -LiteralPath $outputTempPath -Force -ErrorAction SilentlyContinue
            $outputExists = $true
            $parsed = Get-Content -LiteralPath $outputPath -Raw | ConvertFrom-Json
        }
    } catch {
        $errorText = $_.Exception.ToString()
    }

    $quarantineRoot = Join-Path $caseRoot 'FoALoader\reports\quarantine'
    $quarantinedJsonCount = 0
    if (Test-Path -LiteralPath $quarantineRoot -PathType Container) {
        $quarantinedJsonCount = @(
            Get-ChildItem -LiteralPath $quarantineRoot -Filter '*.json' -File -Recurse -ErrorAction SilentlyContinue
        ).Count
    }

    $evidence = [pscustomobject]@{
        case = $CaseName
        executable = $exePath
        mode = $Mode
        caseRoot = $caseRoot
        startedAtUtc = $startedAt.ToString('o')
        exitCode = $exitCode
        outputPath = $outputPath
        outputExists = $outputExists
        parsedStatus = if ($parsed) { $parsed.status } else { $null }
        originalPluginReportExists = Test-Path -LiteralPath $pluginReportPath -PathType Leaf
        originalDuplicateResolverReportExists = Test-Path -LiteralPath $duplicateResolverReportPath -PathType Leaf
        originalQuarantineManagerReportExists = Test-Path -LiteralPath $quarantineManagerReportPath -PathType Leaf
        originalDiagnosticsReportExists = Test-Path -LiteralPath $diagnosticsReportPath -PathType Leaf
        quarantineRoot = $quarantineRoot
        quarantinedJsonCount = $quarantinedJsonCount
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'startup-self-repair-regression.json' ($evidence | ConvertTo-Json -Depth 8)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @($Mode, $caseRoot, $outputTempPath)
        workingDirectory = $caseRoot
        exitCode = $exitCode
        uiOutputPath = $evidencePath
        parsed = $evidence
        toolOutputPath = $outputPath
        toolParsed = $parsed
    }
}

function Invoke-SigningReadiness {
    param(
        [string] $CaseName,
        [string] $ScriptPath
    )

    $rawObjects = $null
    $exitCode = 0
    try {
        $rawObjects = & powershell -NoProfile -ExecutionPolicy Bypass -File $ScriptPath -PackageRoot $PackageRoot -ExpectedState UnsignedDev -AsJson -NoThrow 2>&1
        $exitCode = $LASTEXITCODE
    } catch {
        $rawObjects = $_.Exception.ToString()
        $exitCode = 1
    }

    if ($null -eq $exitCode) {
        $exitCode = 0
    }

    $rawText = (@($rawObjects) | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
    $uiOutputPath = Write-EvidenceText $CaseName 'signing-readiness.json' $rawText
    $parsed = $null

    try {
        if (-not [string]::IsNullOrWhiteSpace($rawText)) {
            $parsed = $rawText | ConvertFrom-Json
        }
    } catch {
        Add-Finding 'SIG-001' $CaseName 'Error' "Signing readiness output was not valid JSON: $($_.Exception.Message)" $uiOutputPath
    }

    [pscustomobject]@{
        case = $CaseName
        command = 'powershell'
        arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath, '-PackageRoot', $PackageRoot, '-ExpectedState', 'UnsignedDev', '-AsJson', '-NoThrow')
        workingDirectory = $PackageRoot
        exitCode = $exitCode
        uiOutputPath = $uiOutputPath
        parsed = $parsed
    }
}

function Invoke-NexusReputationLock {
    param([string] $CaseName)

    $scriptPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoALoaderNexusReputationLock.ps1'
    Assert-Gate (Test-Path -LiteralPath $scriptPath -PathType Leaf) 'Nexus reputation lock script is missing.' $scriptPath
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        return [pscustomobject]@{
            case = $CaseName
            command = $scriptPath
            arguments = @()
            workingDirectory = $RepositoryRoot
            exitCode = 1
            uiOutputPath = ''
            parsed = $null
        }
    }

    $args = New-Object System.Collections.Generic.List[string]
    foreach ($argument in @(
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        $scriptPath,
        '-RepositoryRoot',
        $RepositoryRoot,
        '-PackageRoot',
        $PackageRoot,
        '-ArtifactPath',
        $ArtifactPath,
        '-AsJson',
        '-NoThrow'
    )) {
        $args.Add($argument)
    }
    if ($AllowNexusReputationReset) {
        $args.Add('-AllowReputationReset')
    }

    $rawObjects = & powershell @args 2>&1
    $exitCode = $LASTEXITCODE
    if ($null -eq $exitCode) {
        $exitCode = 0
    }

    $rawText = ($rawObjects | Out-String).Trim()
    $uiOutputPath = Write-EvidenceText $CaseName 'nexus-reputation-lock.json' $rawText
    $parsed = $null
    if (-not [string]::IsNullOrWhiteSpace($rawText)) {
        try {
            $parsed = $rawText | ConvertFrom-Json
        } catch {
            Add-Finding 'NEXUS-000' 'reputation-lock' 'Error' "Nexus reputation lock output was not parseable JSON: $($_.Exception.Message)" $uiOutputPath
        }
    }

    [pscustomobject]@{
        case = $CaseName
        command = 'powershell'
        arguments = @($args)
        workingDirectory = $RepositoryRoot
        exitCode = $exitCode
        uiOutputPath = $uiOutputPath
        parsed = $parsed
    }
}

function Measure-UiBitmapSamples {
    param(
        [System.Drawing.Bitmap] $Bitmap
    )

    $sampleCount = 0
    $darkSampleCount = 0
    $whiteSampleCount = 0
    $goldSampleCount = 0
    $colors = New-Object 'System.Collections.Generic.HashSet[string]'
    $stepX = [Math]::Max(1, [int] [Math]::Floor($Bitmap.Width / 120))
    $stepY = [Math]::Max(1, [int] [Math]::Floor($Bitmap.Height / 80))

    for ($x = 0; $x -lt $Bitmap.Width; $x += $stepX) {
        for ($y = 0; $y -lt $Bitmap.Height; $y += $stepY) {
            $color = $Bitmap.GetPixel($x, $y)
            $sampleCount++
            $null = $colors.Add(('{0:X2}{1:X2}{2:X2}' -f $color.R, $color.G, $color.B))
            if ($color.R -lt 70 -and $color.G -lt 65 -and $color.B -lt 70) {
                $darkSampleCount++
            }
            if ($color.R -gt 240 -and $color.G -gt 240 -and $color.B -gt 240) {
                $whiteSampleCount++
            }
            if ($color.R -gt 150 -and $color.G -gt 95 -and $color.G -lt 210 -and $color.B -lt 125 -and $color.R -gt $color.B) {
                $goldSampleCount++
            }
        }
    }

    [pscustomobject]@{
        sampleCount = $sampleCount
        uniqueSampleColors = $colors.Count
        darkSampleRatio = if ($sampleCount -gt 0) { [Math]::Round($darkSampleCount / [double] $sampleCount, 4) } else { 0 }
        whiteSampleRatio = if ($sampleCount -gt 0) { [Math]::Round($whiteSampleCount / [double] $sampleCount, 4) } else { 0 }
        goldSampleCount = $goldSampleCount
    }
}

function Invoke-DesktopToolScreenshotRegression {
    param(
        [string] $CaseName,
        [string] $Executable
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    if (-not ('FoaUiWindowCapture' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class FoaUiWindowCapture
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
}
'@
    }

    $exePath = Join-Path $PackageRoot $Executable
    $startedAt = [DateTime]::UtcNow
    $processId = $null
    $windowHandleFound = $false
    $closedByGate = $false
    $errorText = ''
    $width = 0
    $height = 0
    $sampleCount = 0
    $darkSampleCount = 0
    $whiteSampleCount = 0
    $goldSampleCount = 0
    $uniqueSampleColors = 0
    $safeName = Get-SafeEvidenceName $CaseName
    $screenshotPath = Join-Path $evidenceRoot "$safeName.png"
    $layoutScreenshotPath = Join-Path $evidenceRoot "$safeName.full-layout.png"
    $layoutExitCode = $null
    $layoutWidth = 0
    $layoutHeight = 0
    $layoutSampleCount = 0
    $layoutUniqueSampleColors = 0
    $layoutDarkSampleRatio = 0
    $layoutWhiteSampleRatio = 0
    $layoutGoldSampleCount = 0

    try {
        $process = Start-Process -FilePath $exePath -WorkingDirectory $PackageRoot -WindowStyle Normal -PassThru -ErrorAction Stop
        $processId = $process.Id

        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            $process.Refresh()
            if ($process.HasExited) {
                break
            }
            if ($process.MainWindowHandle -ne [IntPtr]::Zero) {
                $windowHandleFound = $true
                break
            }
        }

        if ($windowHandleFound) {
            [FoaUiWindowCapture]::ShowWindow($process.MainWindowHandle, 5) | Out-Null
            [FoaUiWindowCapture]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
            Start-Sleep -Milliseconds 800
            $rect = New-Object FoaUiWindowCapture+RECT
            if ([FoaUiWindowCapture]::GetWindowRect($process.MainWindowHandle, [ref] $rect)) {
                $width = [Math]::Max(0, $rect.Right - $rect.Left)
                $height = [Math]::Max(0, $rect.Bottom - $rect.Top)
            }
        }

        $layoutCaptureTempPath = Join-Path ([System.IO.Path]::GetTempPath()) ("foa-loader-{0}.full-layout.png" -f ([Guid]::NewGuid().ToString('N')))
        $layoutProcess = Start-Process -FilePath $exePath -WorkingDirectory $PackageRoot -ArgumentList @('--capture-ui-screenshot', $layoutCaptureTempPath) -Wait -PassThru -ErrorAction Stop
        $layoutExitCode = $layoutProcess.ExitCode
        if (Test-Path -LiteralPath $layoutCaptureTempPath -PathType Leaf) {
            Copy-Item -LiteralPath $layoutCaptureTempPath -Destination $layoutScreenshotPath -Force
            Remove-Item -LiteralPath $layoutCaptureTempPath -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $layoutScreenshotPath -PathType Leaf) {
            $layoutBitmap = [System.Drawing.Bitmap]::FromFile($layoutScreenshotPath)
            try {
                $layoutWidth = $layoutBitmap.Width
                $layoutHeight = $layoutBitmap.Height
                $layoutSamples = Measure-UiBitmapSamples $layoutBitmap
                $layoutSampleCount = $layoutSamples.sampleCount
                $layoutUniqueSampleColors = $layoutSamples.uniqueSampleColors
                $layoutDarkSampleRatio = $layoutSamples.darkSampleRatio
                $layoutWhiteSampleRatio = $layoutSamples.whiteSampleRatio
                $layoutGoldSampleCount = $layoutSamples.goldSampleCount

                if ($windowHandleFound -and -not (Test-Path -LiteralPath $screenshotPath -PathType Leaf)) {
                    Copy-Item -LiteralPath $layoutScreenshotPath -Destination $screenshotPath -Force
                    $sampleCount = $layoutSampleCount
                    $uniqueSampleColors = $layoutUniqueSampleColors
                    $darkSampleCount = [int] [Math]::Round($layoutDarkSampleRatio * $layoutSampleCount)
                    $whiteSampleCount = [int] [Math]::Round($layoutWhiteSampleRatio * $layoutSampleCount)
                    $goldSampleCount = $layoutGoldSampleCount
                }
            } finally {
                $layoutBitmap.Dispose()
            }
        }
    } catch {
        $errorText = $_.Exception.ToString()
    } finally {
        if ($null -ne $process) {
            try {
                $process.Refresh()
                if (-not $process.HasExited) {
                    $closed = $process.CloseMainWindow()
                    Start-Sleep -Milliseconds 500
                    $process.Refresh()
                    if (-not $process.HasExited) {
                        Stop-Process -Id $process.Id -Force
                        $closedByGate = $true
                    } else {
                        $closedByGate = $closed
                    }
                }
            } catch {
                if ([string]::IsNullOrWhiteSpace($errorText)) {
                    $errorText = $_.Exception.ToString()
                }
            }
        }
    }

    $darkSampleRatio = if ($sampleCount -gt 0) { [Math]::Round($darkSampleCount / [double] $sampleCount, 4) } else { 0 }
    $whiteSampleRatio = if ($sampleCount -gt 0) { [Math]::Round($whiteSampleCount / [double] $sampleCount, 4) } else { 0 }
    $evidence = [pscustomobject]@{
        case = $CaseName
        executable = $exePath
        startedAtUtc = $startedAt.ToString('o')
        processId = $processId
        windowHandleFound = $windowHandleFound
        width = $width
        height = $height
        screenshotPath = $screenshotPath
        layoutScreenshotPath = $layoutScreenshotPath
        layoutExitCode = $layoutExitCode
        layoutWidth = $layoutWidth
        layoutHeight = $layoutHeight
        layoutSampleCount = $layoutSampleCount
        layoutUniqueSampleColors = $layoutUniqueSampleColors
        layoutDarkSampleRatio = $layoutDarkSampleRatio
        layoutWhiteSampleRatio = $layoutWhiteSampleRatio
        layoutGoldSampleCount = $layoutGoldSampleCount
        sampleCount = $sampleCount
        uniqueSampleColors = $uniqueSampleColors
        darkSampleRatio = $darkSampleRatio
        whiteSampleRatio = $whiteSampleRatio
        goldSampleCount = $goldSampleCount
        closedByGate = $closedByGate
        error = $errorText
    }
    $evidencePath = Write-EvidenceText $CaseName 'screenshot-regression.json' ($evidence | ConvertTo-Json -Depth 6)

    [pscustomobject]@{
        case = $CaseName
        command = $exePath
        arguments = @()
        workingDirectory = $PackageRoot
        exitCode = 'closed-by-release-gate'
        uiOutputPath = $evidencePath
        screenshotPath = $screenshotPath
        layoutScreenshotPath = $layoutScreenshotPath
        parsed = $evidence
    }
}

$manifest = Read-PackageManifest
Assert-Gate (@($manifest.directories).Count -gt 0) 'Manifest does not attest required package directories.' 'FoALoader.manifest.json'
Assert-Gate ($manifest.components.desktopEmbeddedReportStrip -eq $false) 'Packaged manifest must disable the embedded report strip.' 'FoALoader.manifest.json'
Assert-Gate ($manifest.components.desktopReportPageLauncher -eq $true) 'Packaged manifest must attest the report page launcher.' 'FoALoader.manifest.json'
Assert-Gate ($manifest.components.desktopReportPageNavigationRegressionGate -eq $true) 'Packaged manifest must attest the report-page navigation screenshot regression gate.' 'FoALoader.manifest.json'
Assert-Gate ($manifest.components.desktopLatestGateEvidenceShortcut -eq $true) 'Packaged manifest must attest the latest gate-evidence shortcut.' 'FoALoader.manifest.json'
Assert-ArchiveContainsDeploymentDirectories $ArtifactPath
$contractPath = Join-Path $PackageRoot 'FoALoader.vortex.contract.json'
if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
    throw "FoALoader.vortex.contract.json is missing from package root: $PackageRoot"
}
$contract = Get-Content -LiteralPath $contractPath -Raw | ConvertFrom-Json

Assert-Gate ($contract.schemaVersion -eq 'foa-loader-vortex-contract-v1') 'Packaged Vortex/installer contract schema is wrong.' 'FoALoader.vortex.contract.json'
Assert-ReleaseProvenance $manifest $contract $ArtifactPath
if (-not $SkipNexusReputationLock) {
    $nexusReputationResult = Invoke-NexusReputationLock 'nexus-reputation-lock'
    $caseResults.Add($nexusReputationResult)
    Assert-Gate ($nexusReputationResult.exitCode -eq 0) "Nexus reputation lock exited with code '$($nexusReputationResult.exitCode)'." $nexusReputationResult.uiOutputPath
    Assert-Gate ($null -ne $nexusReputationResult.parsed) 'Nexus reputation lock did not emit parseable JSON.' $nexusReputationResult.uiOutputPath
    if ($null -ne $nexusReputationResult.parsed) {
        Assert-Gate ($nexusReputationResult.parsed.status -ne 'FAIL') "Nexus reputation lock blocked this upload candidate: $($nexusReputationResult.parsed.summary)" $nexusReputationResult.uiOutputPath
    }
}
Assert-Gate (@($contract.requiredSignals) -contains 'diagnostics-summary-text') 'Packaged contract must require diagnostics summary text output.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'duplicate-plugin-resolver') 'Packaged contract must require duplicate plugin resolver support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'duplicate-resolver-report-files') 'Packaged contract must require duplicate resolver report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'duplicate-plugin-quarantine') 'Packaged contract must require duplicate plugin quarantine support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'plugin-quarantine-manager') 'Packaged contract must require plugin quarantine manager support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'plugin-quarantine-safe-restore') 'Packaged contract must require safe quarantine restore support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'quarantine-manager-report-files') 'Packaged contract must require quarantine manager report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'duplicate-resolution-evidence-export') 'Packaged contract must require duplicate-resolution evidence export.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'report-folder-shortcuts') 'Packaged contract must require report/support folder shortcuts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'in-app-report-viewer') 'Packaged contract must require in-app report viewer support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'top-level-health-dashboard') 'Packaged contract must require top-level health dashboard support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'ui-screenshot-regression') 'Packaged contract must require UI screenshot regression evidence.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'report-page-navigation-screenshot-regression') 'Packaged contract must require report-page navigation screenshot regression evidence.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'latest-gate-evidence-shortcut') 'Packaged contract must require latest gate-evidence shortcut support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'copy-support-bundle-path') 'Packaged contract must require copy support bundle path support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'scanner-friendly-desktop-packaging') 'Packaged contract must require scanner-friendly desktop packaging.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'desktop-tiny-paint-regression') 'Packaged contract must require desktop tiny paint regression.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'signing-readiness-report') 'Packaged contract must require signing readiness evidence.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'proxy-dll-upload-checklist') 'Packaged contract must require proxy DLL upload checklist evidence.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'desktop-crash-log') 'Packaged contract must require desktop crash log support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'startup-self-repair') 'Packaged contract must require startup self-repair support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'report-quarantine') 'Packaged contract must require report quarantine support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'run-game-loader-check') 'Packaged contract must require run-game loader check support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'clean-diagnostic-state') 'Packaged contract must require clean diagnostic state support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'plugin-compatibility-summary') 'Packaged contract must require plugin compatibility summary support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'signed-release-readiness-tab') 'Packaged contract must require signed-release readiness tab support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'log-diagnostic-rules') 'Packaged contract must require deterministic log diagnostic rules.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'log-diagnostics-report-files') 'Packaged contract must require log diagnostics report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'transactional-deploy-repair') 'Packaged contract must require transactional deploy/repair support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'installed-state-ownership') 'Packaged contract must require installed-state ownership support.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.requiredSignals) -contains 'safe-uninstall') 'Packaged contract must require safe uninstall support.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.command -eq 'powershell') 'Packaged installer wrapper command must be powershell.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.healthCheck.arguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderDeployment.ps1') 'Packaged health-check path must invoke deployment health from FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.scriptRoot -eq 'FoALoader\scripts') 'Packaged installer wrapper must expose FoALoader\scripts as scriptRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.checkArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1') 'Packaged check path must invoke the installer wrapper from FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.repairArguments) -contains 'Repair') 'Packaged repair path must expose Repair mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.deployArguments) -contains 'Deploy') 'Packaged deploy path must expose Deploy mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.unblockArguments) -contains 'Unblock') 'Packaged unblock path must expose Unblock mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.organizeLogsArguments) -contains 'OrganizeLogs') 'Packaged organize-logs path must expose OrganizeLogs mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.cleanDiagnosticsArguments) -contains 'CleanDiagnostics') 'Packaged clean-diagnostics path must expose CleanDiagnostics mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.uninstallArguments) -contains 'Uninstall') 'Packaged uninstall path must expose Uninstall mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.diagnosticsArguments) -contains 'FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1') 'Packaged full-diagnostics path must expose Invoke-FoAMonoLoaderDiagnostics.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.pluginInventoryArguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1') 'Packaged plugin-inventory path must expose Test-FoAMonoLoaderPlugins.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.pluginInventoryArguments) -contains '-WriteReport') 'Packaged plugin-inventory path must write report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.duplicateResolverArguments) -contains 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') 'Packaged duplicate resolver preview path must expose Resolve-FoAMonoLoaderDuplicatePlugins.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.duplicateResolverArguments) -contains '-WriteReport') 'Packaged duplicate resolver preview path must write report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.duplicateResolverApplyArguments) -contains 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') 'Packaged duplicate resolver apply path must expose Resolve-FoAMonoLoaderDuplicatePlugins.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.duplicateResolverApplyArguments) -contains '-Apply') 'Packaged duplicate resolver apply path must require the explicit Apply switch.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.quarantineManagerArguments) -contains 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') 'Packaged quarantine manager list path must expose Manage-FoAMonoLoaderPluginQuarantine.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.quarantineManagerArguments) -contains 'List') 'Packaged quarantine manager list path must expose List mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') 'Packaged quarantine manager restore path must expose Manage-FoAMonoLoaderPluginQuarantine.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains 'Restore') 'Packaged quarantine manager restore path must expose Restore mode.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.quarantineManagerRestoreArguments) -contains '{quarantinePath}') 'Packaged quarantine manager restore path must include a selected quarantine path token.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.logDiagnosticsArguments) -contains 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1') 'Packaged log-diagnostics path must expose Test-FoAMonoLoaderLogDiagnostics.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.logDiagnosticsArguments) -contains '-WriteReport') 'Packaged log-diagnostics path must write report files.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.installerWrapper.supportBundleArguments) -contains 'FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1') 'Packaged support-bundle path must expose New-FoAMonoLoaderSupportBundle.ps1 under FoALoader\scripts.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.log -eq 'FoALoader\logs\installer\FoALoader.installer.log') 'Packaged installer wrapper log must use the organized installer log path.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.logRoot -eq 'FoALoader\logs') 'Packaged installer wrapper must expose FoALoader\logs as logRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.reportRoot -eq 'FoALoader\reports') 'Packaged installer wrapper must expose FoALoader\reports as reportRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.pluginInventoryReportRoot -eq 'FoALoader\reports\plugin-inventory') 'Packaged installer wrapper must expose the plugin inventory report root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.duplicateResolverReportRoot -eq 'FoALoader\reports\duplicate-resolver') 'Packaged installer wrapper must expose the duplicate resolver report root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.quarantineManagerReportRoot -eq 'FoALoader\reports\quarantine-manager') 'Packaged installer wrapper must expose the quarantine manager report root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.logDiagnosticsReportRoot -eq 'FoALoader\reports\log-diagnostics') 'Packaged installer wrapper must expose the log diagnostics report root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.diagnosticsReportRoot -eq 'FoALoader\reports\diagnostics') 'Packaged installer wrapper must expose the diagnostics report root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.diagnosticsSummary -eq 'FoALoader\reports\diagnostics\FoALoaderDiagnostics_latest.txt') 'Packaged installer wrapper must expose the latest diagnostics summary path.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.supportBundleRoot -eq 'FoALoader\support-bundles') 'Packaged installer wrapper must expose FoALoader\support-bundles as supportBundleRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.diagnosticArchiveRoot -eq 'FoALoader\archives\diagnostics') 'Packaged installer wrapper must expose FoALoader\archives\diagnostics as diagnosticArchiveRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.installerWrapper.pluginQuarantineRoot -eq 'FoALoader\quarantine\plugins') 'Packaged installer wrapper must expose FoALoader\quarantine\plugins as pluginQuarantineRoot.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.executable -eq 'FoALoader.Tools.exe') 'Packaged contract must expose FoALoader.Tools.exe.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.assembly -eq 'FoALoader.Tools.dll') 'Packaged contract must expose the framework-dependent desktop tool assembly.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.deps -eq 'FoALoader.Tools.deps.json') 'Packaged contract must expose the desktop tool deps manifest.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.runtimeConfig -eq 'FoALoader.Tools.runtimeconfig.json') 'Packaged contract must expose the desktop tool runtime config.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.targetFramework -eq 'net8.0-windows') 'Packaged desktop tool must target net8.0-windows.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.runtime -eq 'Microsoft.WindowsDesktop.App 8') 'Packaged desktop tool must use the installed Microsoft Windows Desktop runtime 8 lane.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.packaging -eq 'framework-dependent-multi-file') 'Packaged desktop tool must use scanner-friendly framework-dependent multi-file packaging.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.signingState -eq 'unsigned-dev-build') 'Packaged desktop tool must declare unsigned development signing state.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.tinyPaintRegression -eq '--paint-tiny-regression') 'Packaged desktop tool must expose the tiny paint regression mode.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.reportPageNavigationRegression -eq '--report-page-navigation-regression') 'Packaged desktop tool must expose the report-page navigation regression mode.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.startupSelfRepair -eq '--startup-self-repair') 'Packaged desktop tool must expose startup self-repair mode.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.crashLog -eq 'FoALoader\logs\tools\FoALoader.Tools.crash.log') 'Packaged desktop tool must expose crash log path.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.reportQuarantineRoot -eq 'FoALoader\reports\quarantine') 'Packaged desktop tool must expose report quarantine root.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.uiAssets.storage -eq 'embedded-resource') 'Packaged desktop tool must declare embedded-resource UI assets.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.desktopTool.uiAssets.assembly -eq 'FoALoader.Tools.dll') 'Packaged desktop tool must declare UI assets embedded in FoALoader.Tools.dll.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.signing.readinessScript -eq 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1') 'Packaged contract must expose signing readiness script.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.signing.publicReleaseExpectedState -eq 'SignedRelease') 'Packaged contract must document signed public release state.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.signing.visibleReadinessTab -eq $true) 'Packaged contract must expose the visible signing readiness tab.' 'FoALoader.vortex.contract.json'
Assert-Gate ($contract.signing.uploadChecklist -eq 'FoALoader.upload-checklist.txt') 'Packaged contract must expose the upload checklist.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'OrganizeLogs') 'Packaged desktop tool modes must include OrganizeLogs.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'FullDiagnostics') 'Packaged desktop tool modes must include FullDiagnostics.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'PluginInventory') 'Packaged desktop tool modes must include PluginInventory.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'ResolveDuplicatePlugins') 'Packaged desktop tool modes must include ResolveDuplicatePlugins.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'PluginQuarantineManager') 'Packaged desktop tool modes must include PluginQuarantineManager.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'LogDiagnostics') 'Packaged desktop tool modes must include LogDiagnostics.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'SupportBundle') 'Packaged desktop tool modes must include SupportBundle.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'OpenLogs') 'Packaged desktop tool modes must include OpenLogs.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'OpenReports') 'Packaged desktop tool modes must include OpenReports.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'OpenSupportBundles') 'Packaged desktop tool modes must include OpenSupportBundles.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'RefreshReports') 'Packaged desktop tool modes must include RefreshReports.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'ReportPageLauncher') 'Packaged desktop tool modes must include ReportPageLauncher.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'ViewLatestGateEvidence') 'Packaged desktop tool modes must include ViewLatestGateEvidence.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'CopySupportBundlePath') 'Packaged desktop tool modes must include CopySupportBundlePath.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'HealthDashboard') 'Packaged desktop tool modes must include HealthDashboard.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'RunGameLoaderCheck') 'Packaged desktop tool modes must include RunGameLoaderCheck.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'CleanDiagnostics') 'Packaged desktop tool modes must include CleanDiagnostics.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'PluginCompatibilitySummary') 'Packaged desktop tool modes must include PluginCompatibilitySummary.' 'FoALoader.vortex.contract.json'
Assert-Gate (@($contract.desktopTool.modes) -contains 'SigningStatus') 'Packaged desktop tool modes must include SigningStatus.' 'FoALoader.vortex.contract.json'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.exe') -PathType Leaf) 'Packaged desktop repair/validation executable is missing.' 'FoALoader.Tools.exe'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.dll') -PathType Leaf) 'Packaged framework-dependent desktop tool assembly is missing.' 'FoALoader.Tools.dll'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.deps.json') -PathType Leaf) 'Packaged desktop tool deps manifest is missing.' 'FoALoader.Tools.deps.json'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.runtimeconfig.json') -PathType Leaf) 'Packaged desktop tool runtime config is missing.' 'FoALoader.Tools.runtimeconfig.json'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.security-notes.txt') -PathType Leaf) 'Packaged security notes are missing.' 'FoALoader.security-notes.txt'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.upload-checklist.txt') -PathType Leaf) 'Packaged upload checklist is missing.' 'FoALoader.upload-checklist.txt'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'README_FIRST_EXTRACT_ALL.txt') -PathType Leaf) 'Packaged desktop launch layout readme is missing.' 'README_FIRST_EXTRACT_ALL.txt'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1') -PathType Leaf) 'Packaged signing readiness script is missing.' 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1') -PathType Leaf) 'Packaged log diagnostics script is missing.' 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') -PathType Leaf) 'Packaged duplicate plugin resolver script is missing.' 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') -PathType Leaf) 'Packaged quarantine manager script is missing.' 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader.Tools.assets'))) 'Packaged desktop tool must not leave raw FoALoader.Tools.assets files beside the executable.' 'FoALoader.Tools.assets'
Assert-Gate (Test-Path -LiteralPath (Join-Path $PackageRoot 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1') -PathType Leaf) 'Packaged helper scripts must live under FoALoader\scripts.' 'FoALoader\scripts'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $PackageRoot 'Invoke-FoAMonoLoaderInstaller.ps1') -PathType Leaf)) 'Packaged helper scripts must not be dumped into the package root.' 'Invoke-FoAMonoLoaderInstaller.ps1'

if (-not [string]::IsNullOrWhiteSpace($ArtifactPath)) {
    $archiveDesktopResult = Invoke-ArchiveDesktopToolExtractionSmoke 'archive-extract-desktop-tool-smoke' $ArtifactPath $contract.desktopTool.executable
    Assert-Gate ($archiveDesktopResult.exitCode -eq 0) "Extracted release archive desktop tool screenshot smoke exited with code '$($archiveDesktopResult.exitCode)'." $archiveDesktopResult.uiOutputPath
    Assert-Gate ([string]::IsNullOrWhiteSpace($archiveDesktopResult.parsed.error)) "Extracted release archive desktop tool smoke failed: $($archiveDesktopResult.parsed.error)" $archiveDesktopResult.uiOutputPath
    Assert-Gate ($archiveDesktopResult.parsed.screenshotExists -eq $true) 'Extracted release archive desktop tool did not write a screenshot.' $archiveDesktopResult.uiOutputPath
    $caseResults.Add($archiveDesktopResult)
}

$tinyPaintResult = Invoke-DesktopToolTinyPaintRegression 'desktop-tool-tiny-paint-regression' $contract.desktopTool.executable $contract.desktopTool.tinyPaintRegression
Assert-Gate ($tinyPaintResult.exitCode -eq 0) "Packaged desktop tiny paint regression exited with code '$($tinyPaintResult.exitCode)'." $tinyPaintResult.uiOutputPath
Assert-Gate ([string]::IsNullOrWhiteSpace($tinyPaintResult.parsed.error)) "Packaged desktop tiny paint regression failed: $($tinyPaintResult.parsed.error)" $tinyPaintResult.uiOutputPath
Assert-Gate ($tinyPaintResult.parsed.outputExists -eq $true) 'Packaged desktop tiny paint regression did not write output evidence.' $tinyPaintResult.uiOutputPath
$caseResults.Add($tinyPaintResult)

if (-not $SkipDesktopToolScreenshotRegression) {
    $reportPageNavigationResult = Invoke-ReportPageNavigationRegression 'desktop-tool-report-page-navigation-regression' $contract.desktopTool.executable $contract.desktopTool.reportPageNavigationRegression
    Assert-Gate ($reportPageNavigationResult.exitCode -eq 0) "Packaged desktop report-page navigation regression exited with code '$($reportPageNavigationResult.exitCode)'." $reportPageNavigationResult.uiOutputPath
    Assert-Gate ([string]::IsNullOrWhiteSpace($reportPageNavigationResult.parsed.error)) "Packaged desktop report-page navigation regression failed: $($reportPageNavigationResult.parsed.error)" $reportPageNavigationResult.uiOutputPath
    Assert-Gate ($reportPageNavigationResult.parsed.outputExists -eq $true) 'Packaged desktop report-page navigation regression did not write output evidence.' $reportPageNavigationResult.uiOutputPath
    Assert-Gate ($reportPageNavigationResult.toolParsed.status -eq 'PASS') "Packaged desktop report-page navigation regression expected PASS, got '$($reportPageNavigationResult.toolParsed.status)'." $reportPageNavigationResult.toolOutputPath
    Assert-Gate ($reportPageNavigationResult.toolParsed.pageCount -ge 10) "Packaged desktop report-page navigation regression only checked '$($reportPageNavigationResult.toolParsed.pageCount)' pages." $reportPageNavigationResult.toolOutputPath
    Assert-Gate (Test-Path -LiteralPath $reportPageNavigationResult.parsed.copiedScreenshotRoot -PathType Container) 'Report-page navigation screenshots were not copied into release-gate evidence.' $reportPageNavigationResult.uiOutputPath

    foreach ($page in @($reportPageNavigationResult.toolParsed.pages)) {
        Assert-Gate ($page.titleMatched -eq $true) "Report-page button '$($page.launcherButton)' did not land on its matching selected title '$($page.selectedTitle)'." $reportPageNavigationResult.toolOutputPath
        Assert-Gate ($page.reportTextMatched -eq $true) "Report page '$($page.launcherButton)' did not expose matching readable report text." $reportPageNavigationResult.toolOutputPath
        Assert-Gate ($page.screenshotExists -eq $true) "Report page '$($page.launcherButton)' did not write screenshot evidence." $reportPageNavigationResult.toolOutputPath
        Assert-Gate (Test-Path -LiteralPath $page.screenshotPath -PathType Leaf) "Report page '$($page.launcherButton)' screenshot file is missing." $reportPageNavigationResult.toolOutputPath
        Assert-Gate ([int64] $page.screenshotBytes -gt 4096) "Report page '$($page.launcherButton)' screenshot is too small to prove readable rendering." $reportPageNavigationResult.toolOutputPath
        Assert-Gate ([int] $page.width -ge 1120) "Report page '$($page.launcherButton)' width '$($page.width)' is below the full-size report minimum." $reportPageNavigationResult.toolOutputPath
        Assert-Gate ([int] $page.height -ge 720) "Report page '$($page.launcherButton)' height '$($page.height)' is below the full-size report minimum." $reportPageNavigationResult.toolOutputPath
    }

    $caseResults.Add($reportPageNavigationResult)
}

$startupSelfRepairResult = Invoke-StartupSelfRepairRegression 'desktop-tool-startup-self-repair-regression' $contract.desktopTool.executable $contract.desktopTool.startupSelfRepair
Assert-Gate ($startupSelfRepairResult.exitCode -eq 0) "Packaged desktop startup self-repair regression exited with code '$($startupSelfRepairResult.exitCode)'." $startupSelfRepairResult.uiOutputPath
Assert-Gate ([string]::IsNullOrWhiteSpace($startupSelfRepairResult.parsed.error)) "Packaged desktop startup self-repair regression failed: $($startupSelfRepairResult.parsed.error)" $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.outputExists -eq $true) 'Packaged desktop startup self-repair regression did not write output evidence.' $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.parsedStatus -eq 'WARN') "Packaged desktop startup self-repair expected WARN after quarantining bad reports, got '$($startupSelfRepairResult.parsed.parsedStatus)'." $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.originalPluginReportExists -eq $false) 'Startup self-repair did not quarantine the malformed plugin inventory report.' $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.originalDuplicateResolverReportExists -eq $false) 'Startup self-repair did not quarantine the malformed duplicate resolver report.' $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.originalQuarantineManagerReportExists -eq $false) 'Startup self-repair did not quarantine the malformed quarantine manager report.' $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.originalDiagnosticsReportExists -eq $false) 'Startup self-repair did not quarantine the malformed diagnostics report.' $startupSelfRepairResult.uiOutputPath
Assert-Gate ($startupSelfRepairResult.parsed.quarantinedJsonCount -ge 4) 'Startup self-repair did not place malformed reports under FoALoader\reports\quarantine.' $startupSelfRepairResult.uiOutputPath
$caseResults.Add($startupSelfRepairResult)

$signingReadinessScript = Join-Path $PackageRoot $contract.signing.readinessScript
$signingReadinessResult = Invoke-SigningReadiness 'signing-readiness' $signingReadinessScript
Assert-Gate ($signingReadinessResult.exitCode -eq 0) "Signing readiness exited with code '$($signingReadinessResult.exitCode)'." $signingReadinessResult.uiOutputPath
Assert-Gate ($null -ne $signingReadinessResult.parsed) 'Signing readiness did not emit parseable JSON.' $signingReadinessResult.uiOutputPath
Assert-Gate ($signingReadinessResult.parsed.status -ne 'FAIL') "Signing readiness returned FAIL for unsigned development package." $signingReadinessResult.uiOutputPath
Assert-Gate ($signingReadinessResult.parsed.expectedState -eq 'UnsignedDev') 'Signing readiness did not run in unsigned development mode.' $signingReadinessResult.uiOutputPath
$caseResults.Add($signingReadinessResult)

if (-not $SkipDesktopToolStartupSmoke) {
    $desktopStartupResult = Invoke-DesktopToolStartupSmoke 'desktop-tool-startup-smoke' $contract.desktopTool.executable
    Assert-Gate ($desktopStartupResult.parsed.stillRunningAfterDelay -eq $true) "Packaged desktop tool exited during startup smoke. Exit code: $($desktopStartupResult.parsed.exitCode)." $desktopStartupResult.uiOutputPath
    Assert-Gate ([string]::IsNullOrWhiteSpace($desktopStartupResult.parsed.error)) "Packaged desktop tool startup smoke failed: $($desktopStartupResult.parsed.error)" $desktopStartupResult.uiOutputPath
    $caseResults.Add($desktopStartupResult)
}

if (-not $SkipDesktopToolScreenshotRegression) {
    $desktopScreenshotResult = Invoke-DesktopToolScreenshotRegression 'desktop-tool-screenshot-regression' $contract.desktopTool.executable
    Assert-Gate ($desktopScreenshotResult.parsed.windowHandleFound -eq $true) 'Packaged desktop tool did not expose a window handle for screenshot regression.' $desktopScreenshotResult.uiOutputPath
    Assert-Gate ([string]::IsNullOrWhiteSpace($desktopScreenshotResult.parsed.error)) "Packaged desktop screenshot regression failed: $($desktopScreenshotResult.parsed.error)" $desktopScreenshotResult.uiOutputPath
    Assert-Gate (Test-Path -LiteralPath $desktopScreenshotResult.screenshotPath -PathType Leaf) 'Packaged desktop screenshot regression did not write a PNG screenshot.' $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.layoutExitCode -eq 0) "Packaged desktop full-layout screenshot exited with code '$($desktopScreenshotResult.parsed.layoutExitCode)'." $desktopScreenshotResult.uiOutputPath
    Assert-Gate (Test-Path -LiteralPath $desktopScreenshotResult.layoutScreenshotPath -PathType Leaf) 'Packaged desktop screenshot regression did not write a full-layout PNG screenshot.' $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.layoutWidth -ge 1500) "Packaged desktop full-layout screenshot width '$($desktopScreenshotResult.parsed.layoutWidth)' is below the regression width." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.layoutHeight -ge 1600) "Packaged desktop full-layout screenshot height '$($desktopScreenshotResult.parsed.layoutHeight)' is below the regression height." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.width -ge 1160) "Packaged desktop screenshot width '$($desktopScreenshotResult.parsed.width)' is below the minimum layout width." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.height -ge 560) "Packaged desktop screenshot height '$($desktopScreenshotResult.parsed.height)' is below the responsive minimum layout height." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.layoutUniqueSampleColors -ge 20) "Packaged desktop full-layout screenshot has too few sampled colors: $($desktopScreenshotResult.parsed.layoutUniqueSampleColors)." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ([double] $desktopScreenshotResult.parsed.layoutDarkSampleRatio -gt 0.35) "Packaged desktop full-layout screenshot does not contain enough dark themed UI pixels. Ratio: $($desktopScreenshotResult.parsed.layoutDarkSampleRatio)." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ([double] $desktopScreenshotResult.parsed.layoutWhiteSampleRatio -lt 0.20) "Packaged desktop full-layout screenshot contains too much blank white area. Ratio: $($desktopScreenshotResult.parsed.layoutWhiteSampleRatio)." $desktopScreenshotResult.uiOutputPath
    Assert-Gate ($desktopScreenshotResult.parsed.layoutGoldSampleCount -gt 0) 'Packaged desktop full-layout screenshot did not sample any gold UI text/border pixels.' $desktopScreenshotResult.uiOutputPath
    $caseResults.Add($desktopScreenshotResult)
}

$successStates = @($contract.healthCheck.successStates)
$wrapperLog = [string] $contract.installerWrapper.log

$healthRoot = New-DeploymentFromPackage 'contract-health-check'
$healthResult = Invoke-ContractCommand 'contract-health-check' $contract.healthCheck.command $contract.healthCheck.arguments $healthRoot $wrapperLog
Assert-Gate ($healthResult.exitCode -eq 0) "Contract health check exited with code $($healthResult.exitCode)." $healthResult.uiOutputPath
Assert-Gate ($null -ne $healthResult.parsed) 'Contract health check did not emit parseable JSON.' $healthResult.uiOutputPath
Assert-Gate ($successStates -contains $healthResult.parsed.healthState) "Contract health check returned unexpected healthState '$($healthResult.parsed.healthState)'." $healthResult.uiOutputPath
Assert-Gate (@($healthResult.parsed.findings).Count -eq 0) 'Contract health check reported findings for a clean deployment.' $healthResult.uiOutputPath
$caseResults.Add($healthResult)

$cleanRoot = New-DeploymentFromPackage 'contract check clean with spaces'
$checkResult = Invoke-ContractCommand 'contract-check-clean-with-spaces' $contract.installerWrapper.command $contract.installerWrapper.checkArguments $cleanRoot $wrapperLog
Assert-Gate ($checkResult.exitCode -eq 0) "Installer Check exited with code $($checkResult.exitCode)." $checkResult.uiOutputPath
Assert-Gate ($checkResult.parsed.status -eq 'PASS') "Installer Check expected PASS, got '$($checkResult.parsed.status)'." $checkResult.uiOutputPath
Assert-Gate ($successStates -contains $checkResult.parsed.healthState) "Installer Check returned unexpected healthState '$($checkResult.parsed.healthState)'." $checkResult.uiOutputPath
Assert-Gate (@($checkResult.parsed.findings).Count -eq 0) 'Installer Check reported findings for a clean deployment.' $checkResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $checkResult.installerLogPath -PathType Leaf) 'Installer Check did not write the organized installer log.' $checkResult.installerLogPath
$caseResults.Add($checkResult)

$pluginInventoryRoot = New-DeploymentFromPackage 'contract-plugin-inventory'
$pluginInventoryResult = Invoke-ContractCommand 'contract-plugin-inventory' $contract.installerWrapper.command $contract.installerWrapper.pluginInventoryArguments $pluginInventoryRoot $wrapperLog
Assert-Gate ($pluginInventoryResult.exitCode -eq 0) "Plugin Inventory exited with code $($pluginInventoryResult.exitCode)." $pluginInventoryResult.uiOutputPath
Assert-Gate ($pluginInventoryResult.parsed.status -eq 'PASS') "Plugin Inventory expected PASS, got '$($pluginInventoryResult.parsed.status)'." $pluginInventoryResult.uiOutputPath
Assert-Gate ($pluginInventoryResult.parsed.pluginState -eq 'HEALTHY') "Plugin Inventory expected HEALTHY, got '$($pluginInventoryResult.parsed.pluginState)'." $pluginInventoryResult.uiOutputPath
Assert-Gate ($pluginInventoryResult.parsed.pluginCount -eq 0) "Plugin Inventory expected 0 plugin DLLs, got '$($pluginInventoryResult.parsed.pluginCount)'." $pluginInventoryResult.uiOutputPath
Assert-Gate (@($pluginInventoryResult.parsed.findings).Count -eq 0) 'Plugin Inventory reported findings for a clean deployment.' $pluginInventoryResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $pluginInventoryResult.parsed.jsonReportPath -PathType Leaf) 'Plugin Inventory did not write a JSON report file.' $pluginInventoryResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $pluginInventoryResult.parsed.csvReportPath -PathType Leaf) 'Plugin Inventory did not write a CSV report file.' $pluginInventoryResult.uiOutputPath
$caseResults.Add($pluginInventoryResult)

$duplicateResolverRoot = New-DeploymentFromPackage 'contract-duplicate-resolver'
$duplicateResolverA = Join-Path $duplicateResolverRoot 'BepInEx\plugins\DuplicateResolverA.dll'
$duplicateResolverB = Join-Path $duplicateResolverRoot 'BepInEx\plugins\DuplicateResolverB.dll'
Copy-Item -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\core\BepInEx.dll') -Destination $duplicateResolverA -Force
Start-Sleep -Milliseconds 1100
Copy-Item -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\core\BepInEx.dll') -Destination $duplicateResolverB -Force
$duplicateResolverPreview = Invoke-ContractCommand 'contract-duplicate-resolver-preview' $contract.installerWrapper.command $contract.installerWrapper.duplicateResolverArguments $duplicateResolverRoot $wrapperLog
Assert-Gate ($duplicateResolverPreview.exitCode -eq 0) "Duplicate resolver preview exited with code $($duplicateResolverPreview.exitCode)." $duplicateResolverPreview.uiOutputPath
Assert-Gate ($duplicateResolverPreview.parsed.status -eq 'WARN') "Duplicate resolver preview expected WARN, got '$($duplicateResolverPreview.parsed.status)'." $duplicateResolverPreview.uiOutputPath
Assert-Gate ($duplicateResolverPreview.parsed.duplicateResolverState -eq 'DUPLICATES_FOUND') "Duplicate resolver preview expected DUPLICATES_FOUND, got '$($duplicateResolverPreview.parsed.duplicateResolverState)'." $duplicateResolverPreview.uiOutputPath
Assert-Gate ($duplicateResolverPreview.parsed.quarantineCandidateCount -eq 1) 'Duplicate resolver preview must identify one quarantine candidate.' $duplicateResolverPreview.uiOutputPath
Assert-Gate (@($duplicateResolverPreview.parsed.actions | Where-Object { $_.action -eq 'would-quarantine-plugin' -and $_.moved -eq $false }).Count -eq 1) 'Duplicate resolver preview must not move duplicate plugin files.' $duplicateResolverPreview.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverA -PathType Leaf) 'Duplicate resolver preview moved DuplicateResolverA.dll.' $duplicateResolverPreview.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverB -PathType Leaf) 'Duplicate resolver preview moved DuplicateResolverB.dll.' $duplicateResolverPreview.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverPreview.parsed.latestJsonReportPath -PathType Leaf) 'Duplicate resolver preview did not maintain latest JSON report.' $duplicateResolverPreview.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverPreview.parsed.latestTextReportPath -PathType Leaf) 'Duplicate resolver preview did not maintain latest text report.' $duplicateResolverPreview.uiOutputPath
$caseResults.Add($duplicateResolverPreview)

$duplicateResolverApply = Invoke-ContractCommand 'contract-duplicate-resolver-apply' $contract.installerWrapper.command $contract.installerWrapper.duplicateResolverApplyArguments $duplicateResolverRoot $wrapperLog
Assert-Gate ($duplicateResolverApply.exitCode -eq 0) "Duplicate resolver apply exited with code $($duplicateResolverApply.exitCode)." $duplicateResolverApply.uiOutputPath
Assert-Gate ($duplicateResolverApply.parsed.status -eq 'PASS') "Duplicate resolver apply expected PASS, got '$($duplicateResolverApply.parsed.status)'." $duplicateResolverApply.uiOutputPath
Assert-Gate ($duplicateResolverApply.parsed.duplicateResolverState -eq 'DUPLICATES_QUARANTINED') "Duplicate resolver apply expected DUPLICATES_QUARANTINED, got '$($duplicateResolverApply.parsed.duplicateResolverState)'." $duplicateResolverApply.uiOutputPath
Assert-Gate ($duplicateResolverApply.parsed.quarantineCandidateCount -eq 1) 'Duplicate resolver apply must report one quarantine candidate.' $duplicateResolverApply.uiOutputPath
Assert-Gate ($duplicateResolverApply.parsed.remainingDuplicateGroupCount -eq 0) 'Duplicate resolver apply must clear duplicate groups.' $duplicateResolverApply.uiOutputPath
Assert-Gate (@($duplicateResolverApply.parsed.actions | Where-Object { $_.action -eq 'quarantined-plugin' -and $_.moved -eq $true }).Count -eq 1) 'Duplicate resolver apply must move exactly one plugin file.' $duplicateResolverApply.uiOutputPath
$remainingDuplicateResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\plugins') -Filter 'DuplicateResolver*.dll' -File)
$quarantinedDuplicateResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'FoALoader\quarantine\plugins') -Filter 'DuplicateResolver*.dll' -Recurse -File -ErrorAction SilentlyContinue)
Assert-Gate ($remainingDuplicateResolverPlugins.Count -eq 1) 'Duplicate resolver apply must leave exactly one duplicate assembly in BepInEx\plugins.' $duplicateResolverApply.uiOutputPath
Assert-Gate ($quarantinedDuplicateResolverPlugins.Count -eq 1) 'Duplicate resolver apply must move exactly one duplicate assembly into FoALoader\quarantine\plugins.' $duplicateResolverApply.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverApply.parsed.latestJsonReportPath -PathType Leaf) 'Duplicate resolver apply did not maintain latest JSON report.' $duplicateResolverApply.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $duplicateResolverApply.parsed.latestTextReportPath -PathType Leaf) 'Duplicate resolver apply did not maintain latest text report.' $duplicateResolverApply.uiOutputPath
$caseResults.Add($duplicateResolverApply)

$quarantineManagerList = Invoke-ContractCommand 'contract-quarantine-manager-list' $contract.installerWrapper.command $contract.installerWrapper.quarantineManagerArguments $duplicateResolverRoot $wrapperLog
Assert-Gate ($quarantineManagerList.exitCode -eq 0) "Quarantine manager list exited with code $($quarantineManagerList.exitCode)." $quarantineManagerList.uiOutputPath
Assert-Gate ($quarantineManagerList.parsed.status -eq 'WARN') "Quarantine manager list expected WARN, got '$($quarantineManagerList.parsed.status)'." $quarantineManagerList.uiOutputPath
Assert-Gate ($quarantineManagerList.parsed.quarantineManagerState -eq 'QUARANTINED_PLUGINS_PRESENT') "Quarantine manager list expected QUARANTINED_PLUGINS_PRESENT, got '$($quarantineManagerList.parsed.quarantineManagerState)'." $quarantineManagerList.uiOutputPath
Assert-Gate ($quarantineManagerList.parsed.quarantineCount -eq 1) 'Quarantine manager list must report one quarantined duplicate fixture DLL.' $quarantineManagerList.uiOutputPath
Assert-Gate (@($quarantineManagerList.parsed.quarantinedPlugins | Where-Object { $_.canRestore -eq $true }).Count -eq 1) 'Quarantine manager list must mark the duplicate fixture as safely restorable.' $quarantineManagerList.uiOutputPath
Assert-Gate ($quarantineManagerList.parsed.duplicateResolutionEvidence.reportCount -ge 2) 'Quarantine manager list must include duplicate resolver before/after evidence.' $quarantineManagerList.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $quarantineManagerList.parsed.latestJsonReportPath -PathType Leaf) 'Quarantine manager list did not maintain latest JSON report.' $quarantineManagerList.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $quarantineManagerList.parsed.latestTextReportPath -PathType Leaf) 'Quarantine manager list did not maintain latest text report.' $quarantineManagerList.uiOutputPath
$caseResults.Add($quarantineManagerList)

$selectedQuarantinePath = [string] $quarantineManagerList.parsed.quarantinedPlugins[0].relativeQuarantinePath
$quarantineManagerRestore = Invoke-ContractCommand 'contract-quarantine-manager-restore' $contract.installerWrapper.command $contract.installerWrapper.quarantineManagerRestoreArguments $duplicateResolverRoot $wrapperLog @{ quarantinePath = $selectedQuarantinePath }
Assert-Gate ($quarantineManagerRestore.exitCode -eq 0) "Quarantine manager restore exited with code $($quarantineManagerRestore.exitCode)." $quarantineManagerRestore.uiOutputPath
Assert-Gate ($quarantineManagerRestore.parsed.status -eq 'PASS') "Quarantine manager restore expected PASS, got '$($quarantineManagerRestore.parsed.status)'." $quarantineManagerRestore.uiOutputPath
Assert-Gate ($quarantineManagerRestore.parsed.quarantineManagerState -eq 'PLUGIN_RESTORED') "Quarantine manager restore expected PLUGIN_RESTORED, got '$($quarantineManagerRestore.parsed.quarantineManagerState)'." $quarantineManagerRestore.uiOutputPath
Assert-Gate ($quarantineManagerRestore.parsed.restoredCount -eq 1) 'Quarantine manager restore must report one restored DLL.' $quarantineManagerRestore.uiOutputPath
Assert-Gate ($quarantineManagerRestore.parsed.quarantineCount -eq 0) 'Quarantine manager restore must clear the duplicate fixture quarantine.' $quarantineManagerRestore.uiOutputPath
Assert-Gate (@($quarantineManagerRestore.parsed.actions | Where-Object { $_.action -eq 'restored-plugin' -and $_.moved -eq $true }).Count -eq 1) 'Quarantine manager restore must report a moved restore action.' $quarantineManagerRestore.uiOutputPath
$restoreDestinationRelative = ([string] $quarantineManagerRestore.parsed.actions[0].destination).Replace('/', '\')
Assert-Gate (Test-Path -LiteralPath (Join-Path $duplicateResolverRoot $restoreDestinationRelative) -PathType Leaf) 'Quarantine manager restore did not restore the selected DLL under BepInEx\plugins.' $quarantineManagerRestore.uiOutputPath
$restoredDuplicateResolverPlugins = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'BepInEx\plugins') -Filter 'DuplicateResolver*.dll' -File)
$remainingQuarantineDllsAfterRestore = @(Get-ChildItem -LiteralPath (Join-Path $duplicateResolverRoot 'FoALoader\quarantine\plugins') -Filter 'DuplicateResolver*.dll' -Recurse -File -ErrorAction SilentlyContinue)
Assert-Gate ($restoredDuplicateResolverPlugins.Count -eq 2) 'Quarantine manager restore must put both duplicate fixture DLLs back in BepInEx\plugins.' $quarantineManagerRestore.uiOutputPath
Assert-Gate ($remainingQuarantineDllsAfterRestore.Count -eq 0) 'Quarantine manager restore must leave no duplicate fixture DLL in quarantine.' $quarantineManagerRestore.uiOutputPath
$caseResults.Add($quarantineManagerRestore)

$logDiagnosticsRoot = New-DeploymentFromPackage 'contract-log-diagnostics'
New-Item -ItemType Directory -Path (Join-Path $logDiagnosticsRoot 'BepInEx') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $logDiagnosticsRoot 'BepInEx\LogOutput.log') -Value @(
    '[Message: Preloader] BepInEx 5.4.23.5',
    '[Info   :   BepInEx] Chainloader initialized',
    '[Info   :   BepInEx] 2 plugins to load',
    '[Error  :   BepInEx] MissingMethodException: Method not found: void FoA.Game.Api.Removed()',
    '[Error  :   Harmony] Failed to apply patch FoA.BadPlugin.Target'
)
$logDiagnosticsResult = Invoke-ContractCommand 'contract-log-diagnostics' $contract.installerWrapper.command $contract.installerWrapper.logDiagnosticsArguments $logDiagnosticsRoot $wrapperLog
Assert-Gate ($logDiagnosticsResult.exitCode -eq 0) "Log Diagnostics exited with code $($logDiagnosticsResult.exitCode)." $logDiagnosticsResult.uiOutputPath
Assert-Gate ($logDiagnosticsResult.parsed.status -eq 'FAIL') "Log Diagnostics expected FAIL for runtime error fixture, got '$($logDiagnosticsResult.parsed.status)'." $logDiagnosticsResult.uiOutputPath
Assert-Gate ($logDiagnosticsResult.parsed.logDiagnosticsState -eq 'LOG_ERRORS') "Log Diagnostics expected LOG_ERRORS, got '$($logDiagnosticsResult.parsed.logDiagnosticsState)'." $logDiagnosticsResult.uiOutputPath
Assert-Gate ($logDiagnosticsResult.parsed.checkpoints.chainloaderSeen -eq $true) 'Log Diagnostics did not detect chainloader evidence.' $logDiagnosticsResult.uiOutputPath
Assert-Gate ($logDiagnosticsResult.parsed.checkpoints.pluginCount -eq 2) 'Log Diagnostics did not parse the plugin count.' $logDiagnosticsResult.uiOutputPath
Assert-Gate (@($logDiagnosticsResult.parsed.findings | Where-Object { $_.code -eq 'FOA-PLG-04' }).Count -ge 1) 'Log Diagnostics did not report MissingMethodException as FOA-PLG-04.' $logDiagnosticsResult.uiOutputPath
Assert-Gate (@($logDiagnosticsResult.parsed.findings | Where-Object { $_.code -eq 'FOA-LOG-01' }).Count -ge 1) 'Log Diagnostics did not report Harmony patch failures as FOA-LOG-01.' $logDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $logDiagnosticsResult.parsed.jsonReportPath -PathType Leaf) 'Log Diagnostics did not write a JSON report file.' $logDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $logDiagnosticsResult.parsed.textReportPath -PathType Leaf) 'Log Diagnostics did not write a text summary file.' $logDiagnosticsResult.uiOutputPath
$caseResults.Add($logDiagnosticsResult)

$diagnosticsRoot = New-DeploymentFromPackage 'contract-full-diagnostics'
$diagnosticsResult = Invoke-ContractCommand 'contract-full-diagnostics' $contract.installerWrapper.command $contract.installerWrapper.diagnosticsArguments $diagnosticsRoot $wrapperLog
Assert-Gate ($diagnosticsResult.exitCode -eq 0) "Full Diagnostics exited with code $($diagnosticsResult.exitCode)." $diagnosticsResult.uiOutputPath
Assert-Gate ($diagnosticsResult.parsed.status -eq 'PASS') "Full Diagnostics expected PASS, got '$($diagnosticsResult.parsed.status)'." $diagnosticsResult.uiOutputPath
Assert-Gate ($diagnosticsResult.parsed.diagnosticsState -eq 'DIAGNOSTICS_READY') "Full Diagnostics expected DIAGNOSTICS_READY, got '$($diagnosticsResult.parsed.diagnosticsState)'." $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.reportPath -PathType Leaf) 'Full Diagnostics did not write a timestamped diagnostics report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.latestReportPath -PathType Leaf) 'Full Diagnostics did not write latest diagnostics report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.summaryTextPath -PathType Leaf) 'Full Diagnostics did not write a timestamped diagnostics text summary.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.latestSummaryTextPath -PathType Leaf) 'Full Diagnostics did not write latest diagnostics text summary.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.pluginJsonReportPath -PathType Leaf) 'Full Diagnostics did not write plugin inventory JSON report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.pluginCsvReportPath -PathType Leaf) 'Full Diagnostics did not write plugin inventory CSV report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.logDiagnosticsJsonReportPath -PathType Leaf) 'Full Diagnostics did not write log diagnostics JSON report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.logDiagnosticsTextReportPath -PathType Leaf) 'Full Diagnostics did not write log diagnostics text report.' $diagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $diagnosticsResult.parsed.supportBundlePath -PathType Leaf) 'Full Diagnostics did not create a support bundle.' $diagnosticsResult.uiOutputPath
Assert-Gate (@($diagnosticsResult.parsed.components | Where-Object { $_.name -eq 'Deployment Health' }).Count -eq 1) 'Full Diagnostics did not include deployment health component output.' $diagnosticsResult.uiOutputPath
Assert-Gate (@($diagnosticsResult.parsed.components | Where-Object { $_.name -eq 'Package Verification' }).Count -eq 1) 'Full Diagnostics did not include package verification component output.' $diagnosticsResult.uiOutputPath
Assert-Gate (@($diagnosticsResult.parsed.components | Where-Object { $_.name -eq 'Plugin Inventory' }).Count -eq 1) 'Full Diagnostics did not include plugin inventory component output.' $diagnosticsResult.uiOutputPath
Assert-Gate (@($diagnosticsResult.parsed.components | Where-Object { $_.name -eq 'Log Diagnostics' }).Count -eq 1) 'Full Diagnostics did not include log diagnostics component output.' $diagnosticsResult.uiOutputPath
Assert-Gate (@($diagnosticsResult.parsed.components | Where-Object { $_.name -eq 'Support Bundle' }).Count -eq 1) 'Full Diagnostics did not include support bundle component output.' $diagnosticsResult.uiOutputPath
$diagnosticsEntries = @(Get-ZipEntries $diagnosticsResult.parsed.supportBundlePath)
Assert-Gate (@($diagnosticsEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/diagnostics/.+\.txt$' }).Count -ge 1) 'Full Diagnostics support bundle did not collect a diagnostics text summary.' $diagnosticsResult.parsed.supportBundlePath
Assert-Gate (@($diagnosticsEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.txt$' }).Count -ge 1) 'Full Diagnostics support bundle did not collect a log diagnostics text summary.' $diagnosticsResult.parsed.supportBundlePath
Assert-Gate ($diagnosticsEntries -contains 'reports/quarantine-manager.json') 'Full Diagnostics support bundle did not include quarantine manager JSON.' $diagnosticsResult.parsed.supportBundlePath
Assert-Gate ($diagnosticsEntries -contains 'reports/duplicate-resolution-evidence.json') 'Full Diagnostics support bundle did not include duplicate-resolution evidence JSON.' $diagnosticsResult.parsed.supportBundlePath
Assert-Gate (@($diagnosticsEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/quarantine-manager/.+\.json$' }).Count -ge 1) 'Full Diagnostics support bundle did not collect quarantine manager JSON reports.' $diagnosticsResult.parsed.supportBundlePath
$caseResults.Add($diagnosticsResult)

$supportBundleRoot = New-DeploymentFromPackage 'contract-support-bundle'
New-Item -ItemType Directory -Path (Join-Path $supportBundleRoot 'FoALoader\logs\installer') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $supportBundleRoot 'FoALoader\logs\installer\redaction-test.log') -Value "path=$supportBundleRoot user=$env:USERNAME"
$supportBundleResult = Invoke-ContractCommand 'contract-support-bundle' $contract.installerWrapper.command $contract.installerWrapper.supportBundleArguments $supportBundleRoot $wrapperLog
Assert-Gate ($supportBundleResult.exitCode -eq 0) "Support Bundle exited with code $($supportBundleResult.exitCode)." $supportBundleResult.uiOutputPath
Assert-Gate ($supportBundleResult.parsed.status -eq 'PASS') "Support Bundle expected PASS, got '$($supportBundleResult.parsed.status)'." $supportBundleResult.uiOutputPath
Assert-Gate ($supportBundleResult.parsed.bundleState -eq 'CREATED') "Support Bundle expected CREATED, got '$($supportBundleResult.parsed.bundleState)'." $supportBundleResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $supportBundleResult.parsed.bundlePath -PathType Leaf) 'Support Bundle did not write a zip artifact.' $supportBundleResult.uiOutputPath
Assert-Gate ($supportBundleResult.parsed.bundlePath.StartsWith((Join-Path $supportBundleRoot 'FoALoader\support-bundles'), [StringComparison]::OrdinalIgnoreCase)) 'Support Bundle zip was not created under FoALoader\support-bundles.' $supportBundleResult.uiOutputPath
$supportEntries = @(Get-ZipEntries $supportBundleResult.parsed.bundlePath)
Assert-Gate ($supportEntries -contains 'reports/plugin-inventory.json') 'Support Bundle does not include plugin inventory JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/log-diagnostics.json') 'Support Bundle does not include log diagnostics JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/deployment-health.json') 'Support Bundle does not include deployment health JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/package-verify.json') 'Support Bundle does not include package verification JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/file-hashes.json') 'Support Bundle does not include file hash evidence.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/quarantine-manager.json') 'Support Bundle does not include quarantine manager JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'reports/duplicate-resolution-evidence.json') 'Support Bundle does not include duplicate-resolution evidence JSON.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportEntries -contains 'support-summary.json') 'Support Bundle does not include support-summary.json.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/plugin-inventory/.+\.json$' }).Count -ge 1) 'Support Bundle does not collect plugin inventory JSON report files.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/plugin-inventory/.+\.csv$' }).Count -ge 1) 'Support Bundle does not collect plugin inventory CSV report files.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.json$' }).Count -ge 1) 'Support Bundle does not collect log diagnostics JSON report files.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/log-diagnostics/.+\.txt$' }).Count -ge 1) 'Support Bundle does not collect log diagnostics text report files.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '^collected-reports/FoALoader/reports/quarantine-manager/.+\.json$' }).Count -ge 1) 'Support Bundle does not collect quarantine manager JSON report files.' $supportBundleResult.parsed.bundlePath
Assert-Gate (@($supportEntries | Where-Object { $_ -match '\.dll$' }).Count -eq 0) 'Support Bundle must not include raw DLL files.' $supportBundleResult.parsed.bundlePath
$supportRedactedLog = Get-ZipEntryText $supportBundleResult.parsed.bundlePath 'logs/FoALoader/logs/installer/redaction-test.log'
Assert-Gate ($supportRedactedLog -match '<DEPLOYMENT_ROOT>') 'Support Bundle did not redact deployment root paths.' $supportBundleResult.parsed.bundlePath
Assert-Gate ($supportRedactedLog -notmatch [regex]::Escape($supportBundleRoot)) 'Support Bundle retained a raw deployment root path.' $supportBundleResult.parsed.bundlePath
if (-not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
    Assert-Gate ($supportRedactedLog -notmatch [regex]::Escape($env:USERNAME)) 'Support Bundle retained the Windows username.' $supportBundleResult.parsed.bundlePath
}
$caseResults.Add($supportBundleResult)

$optionalDocsRoot = New-DeploymentFromPackage 'contract-optional-release-docs'
Remove-Item -LiteralPath (Join-Path $optionalDocsRoot 'changelog.txt') -Force
$optionalDocsResult = Invoke-ContractCommand 'contract-optional-release-docs' $contract.installerWrapper.command $contract.installerWrapper.checkArguments $optionalDocsRoot $wrapperLog
Assert-Gate ($optionalDocsResult.exitCode -eq 0) "Installer Check without changelog.txt exited with code $($optionalDocsResult.exitCode)." $optionalDocsResult.uiOutputPath
Assert-Gate ($optionalDocsResult.parsed.status -eq 'PASS') "Installer Check must not fail an installed deployment without changelog.txt, got '$($optionalDocsResult.parsed.status)'." $optionalDocsResult.uiOutputPath
Assert-Gate ($successStates -contains $optionalDocsResult.parsed.healthState) "Installer Check without changelog.txt returned unexpected healthState '$($optionalDocsResult.parsed.healthState)'." $optionalDocsResult.uiOutputPath
Assert-Gate (@($optionalDocsResult.parsed.findings | Where-Object { $_.path -eq 'changelog.txt' }).Count -eq 0) 'Installer Check must not report changelog.txt as a live deployment finding.' $optionalDocsResult.uiOutputPath
$caseResults.Add($optionalDocsResult)

$organizeRoot = New-DeploymentFromPackage 'contract-organize-logs'
Set-Content -LiteralPath (Join-Path $organizeRoot 'FoALoader.installer.log') -Value 'legacy installer log'
Set-Content -LiteralPath (Join-Path $organizeRoot 'FoALoader.bootstrap.log') -Value @(
    'severity=INFO code=FOA-BOOT-001 stage=doorstop-entry message=started',
    'severity=INFO code=FOA-BOOT-100 stage=preloader message=started',
    'severity=INFO code=FOA-BOOT-199 stage=preloader message=finished'
)
Set-Content -LiteralPath (Join-Path $organizeRoot 'doorstop_1.log') -Value "Doorstop enabled!`nInvoking method 00000000`nDone"
Set-Content -LiteralPath (Join-Path $organizeRoot 'doorstop_extra.log') -Value 'Additional Doorstop backlog log.'
Set-Content -LiteralPath (Join-Path $organizeRoot 'output_log.txt') -Value 'Doorstop output log exists.'
Set-Content -LiteralPath (Join-Path $organizeRoot 'output_log_2.txt') -Value 'Rotated Doorstop output log exists.'
$organizeResult = Invoke-ContractCommand 'contract-organize-logs' $contract.installerWrapper.command $contract.installerWrapper.organizeLogsArguments $organizeRoot $wrapperLog
Assert-Gate ($organizeResult.exitCode -eq 0) "Installer OrganizeLogs exited with code $($organizeResult.exitCode)." $organizeResult.uiOutputPath
Assert-Gate ($organizeResult.parsed.status -eq 'PASS') "Installer OrganizeLogs expected PASS, got '$($organizeResult.parsed.status)'." $organizeResult.uiOutputPath
Assert-Gate ($successStates -contains $organizeResult.parsed.healthState) "Installer OrganizeLogs returned unexpected healthState '$($organizeResult.parsed.healthState)'." $organizeResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs') -PathType Container) 'Installer OrganizeLogs did not create FoALoader\logs.' 'FoALoader\logs'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader.bootstrap.log') -PathType Leaf)) 'Installer OrganizeLogs did not move root FoALoader.bootstrap.log.' 'FoALoader.bootstrap.log'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'doorstop_1.log') -PathType Leaf)) 'Installer OrganizeLogs did not move root doorstop_*.log.' 'doorstop_1.log'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'doorstop_extra.log') -PathType Leaf)) 'Installer OrganizeLogs did not move extra root Doorstop backlog logs.' 'doorstop_extra.log'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'output_log.txt') -PathType Leaf)) 'Installer OrganizeLogs did not move root output_log.txt.' 'output_log.txt'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $organizeRoot 'output_log_2.txt') -PathType Leaf)) 'Installer OrganizeLogs did not move rotated root output_log*.txt.' 'output_log_2.txt'
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log') -PathType Leaf) 'Installer OrganizeLogs did not move bootstrap diagnostics into FoALoader\logs\bootstrap.' 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log'
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\doorstop_1.log') -PathType Leaf) 'Installer OrganizeLogs did not move Doorstop diagnostics into FoALoader\logs\doorstop.' 'FoALoader\logs\doorstop\doorstop_1.log'
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\doorstop_extra.log') -PathType Leaf) 'Installer OrganizeLogs did not move extra Doorstop backlog logs into FoALoader\logs\doorstop.' 'FoALoader\logs\doorstop\doorstop_extra.log'
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\output_log.txt') -PathType Leaf) 'Installer OrganizeLogs did not move output_log.txt into FoALoader\logs\doorstop.' 'FoALoader\logs\doorstop\output_log.txt'
Assert-Gate (Test-Path -LiteralPath (Join-Path $organizeRoot 'FoALoader\logs\doorstop\output_log_2.txt') -PathType Leaf) 'Installer OrganizeLogs did not move rotated output_log*.txt into FoALoader\logs\doorstop.' 'FoALoader\logs\doorstop\output_log_2.txt'
Assert-Gate (@($organizeResult.parsed.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'installer' }).Count -eq 1) 'Installer OrganizeLogs did not report installer log organization.' $organizeResult.uiOutputPath
Assert-Gate (@($organizeResult.parsed.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'bootstrap' }).Count -eq 1) 'Installer OrganizeLogs did not report bootstrap log organization.' $organizeResult.uiOutputPath
Assert-Gate (@($organizeResult.parsed.actions | Where-Object { $_.action -eq 'organized-log' -and $_.category -eq 'doorstop' }).Count -eq 4) 'Installer OrganizeLogs did not report Doorstop log organization.' $organizeResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $organizeResult.installerLogPath -PathType Leaf) 'Installer OrganizeLogs did not write the organized installer log.' $organizeResult.installerLogPath
$caseResults.Add($organizeResult)

$cleanDiagnosticsRoot = New-DeploymentFromPackage 'contract-clean-diagnostics'
$cleanUserPlugin = Join-Path $cleanDiagnosticsRoot 'BepInEx\plugins\User.Plugin.dll'
$cleanUserConfig = Join-Path $cleanDiagnosticsRoot 'BepInEx\config\User.Plugin.cfg'
New-Item -ItemType Directory -Path (Split-Path -Parent $cleanUserConfig) -Force | Out-Null
Set-Content -LiteralPath $cleanUserPlugin -Value 'user-plugin'
Set-Content -LiteralPath $cleanUserConfig -Value 'user-config'
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader.bootstrap.log') -Value 'legacy bootstrap log'
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'doorstop_100.log') -Value 'legacy doorstop log'
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'doorstop_extra.log') -Value 'extra legacy doorstop log'
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'output_log_2.txt') -Value 'rotated legacy output log'
New-Item -ItemType Directory -Path (Join-Path $cleanDiagnosticsRoot 'FoALoader\logs\doorstop') -Force | Out-Null
for ($i = 1; $i -le 5; $i++) {
    $doorstopLog = Join-Path $cleanDiagnosticsRoot "FoALoader\logs\doorstop\doorstop_$i.log"
    Set-Content -LiteralPath $doorstopLog -Value "doorstop spam $i"
    (Get-Item -LiteralPath $doorstopLog).LastWriteTimeUtc = [DateTime]::UtcNow.AddMinutes(-$i)
}
New-Item -ItemType Directory -Path (Join-Path $cleanDiagnosticsRoot 'FoALoader\reports\plugin-inventory') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_20260824-000001.json') -Value '{}'
Set-Content -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_latest.json') -Value '{}'
New-Item -ItemType Directory -Path (Join-Path $cleanDiagnosticsRoot 'FoALoader\support-bundles') -Force | Out-Null
$oldCleanBundle = Join-Path $cleanDiagnosticsRoot 'FoALoader\support-bundles\FoALoaderSupport_20260824-000001.zip'
$latestCleanBundle = Join-Path $cleanDiagnosticsRoot 'FoALoader\support-bundles\FoALoaderSupport_20260824-000002.zip'
Set-Content -LiteralPath $oldCleanBundle -Value 'old bundle'
Set-Content -LiteralPath $latestCleanBundle -Value 'latest bundle'
(Get-Item -LiteralPath $oldCleanBundle).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-2)
(Get-Item -LiteralPath $latestCleanBundle).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-1)
$cleanDiagnosticsResult = Invoke-ContractCommand 'contract-clean-diagnostics' $contract.installerWrapper.command $contract.installerWrapper.cleanDiagnosticsArguments $cleanDiagnosticsRoot $wrapperLog
Assert-Gate ($cleanDiagnosticsResult.exitCode -eq 0) "Installer CleanDiagnostics exited with code $($cleanDiagnosticsResult.exitCode)." $cleanDiagnosticsResult.uiOutputPath
Assert-Gate ($cleanDiagnosticsResult.parsed.status -eq 'PASS') "Installer CleanDiagnostics expected PASS, got '$($cleanDiagnosticsResult.parsed.status)'." $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader\archives\diagnostics') -PathType Container) 'Installer CleanDiagnostics did not create FoALoader\archives\diagnostics.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader.bootstrap.log') -PathType Leaf)) 'Installer CleanDiagnostics did not archive legacy root bootstrap logs.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'doorstop_100.log') -PathType Leaf)) 'Installer CleanDiagnostics did not archive legacy root Doorstop logs.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'doorstop_extra.log') -PathType Leaf)) 'Installer CleanDiagnostics did not archive extra root Doorstop backlog logs.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'output_log_2.txt') -PathType Leaf)) 'Installer CleanDiagnostics did not archive rotated root output_log*.txt files.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_20260824-000001.json') -PathType Leaf)) 'Installer CleanDiagnostics did not archive stale timestamped report files.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath (Join-Path $cleanDiagnosticsRoot 'FoALoader\reports\plugin-inventory\FoALoaderPluginInventory_latest.json') -PathType Leaf) 'Installer CleanDiagnostics must preserve latest report aliases.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath $oldCleanBundle -PathType Leaf)) 'Installer CleanDiagnostics did not archive old support bundles.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $latestCleanBundle -PathType Leaf) 'Installer CleanDiagnostics must preserve the newest support bundle.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $cleanUserPlugin -PathType Leaf) 'Installer CleanDiagnostics must preserve user plugin files.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath $cleanUserConfig -PathType Leaf) 'Installer CleanDiagnostics must preserve user config files.' $cleanDiagnosticsResult.uiOutputPath
Assert-Gate (@($cleanDiagnosticsResult.parsed.actions | Where-Object { $_.action -eq 'archived-diagnostic' }).Count -ge 5) 'Installer CleanDiagnostics did not report archived diagnostic artifacts.' $cleanDiagnosticsResult.uiOutputPath
$caseResults.Add($cleanDiagnosticsResult)

$unblockRoot = New-DeploymentFromPackage 'contract-unblock-zone-identifier'
$blockedPath = Join-Path $unblockRoot 'BepInEx\plugins\.foa-loader-keep'
Set-ZoneIdentifier $blockedPath
Assert-Gate (Test-ZoneIdentifier $blockedPath) 'Release gate could not create a Zone.Identifier negative-control stream.' $blockedPath
$unblockResult = Invoke-ContractCommand 'contract-unblock-zone-identifier' $contract.installerWrapper.command $contract.installerWrapper.unblockArguments $unblockRoot $wrapperLog
Assert-Gate ($unblockResult.exitCode -eq 0) "Installer Unblock exited with code $($unblockResult.exitCode)." $unblockResult.uiOutputPath
Assert-Gate ($unblockResult.parsed.before.status -eq 'WARN') "Installer Unblock expected warning before-state, got '$($unblockResult.parsed.before.status)'." $unblockResult.uiOutputPath
Assert-Gate ($unblockResult.parsed.status -eq 'PASS') "Installer Unblock expected PASS, got '$($unblockResult.parsed.status)'." $unblockResult.uiOutputPath
Assert-Gate ($unblockResult.parsed.after.status -eq 'PASS') "Installer Unblock expected PASS after-state, got '$($unblockResult.parsed.after.status)'." $unblockResult.uiOutputPath
Assert-Gate (@($unblockResult.parsed.actions | Where-Object { $_.action -eq 'unblocked' -and $_.path -eq 'BepInEx/plugins/.foa-loader-keep' }).Count -eq 1) 'Installer Unblock did not report the unblocked file.' $unblockResult.uiOutputPath
Assert-Gate (-not (Test-ZoneIdentifier $blockedPath)) 'Installer Unblock did not remove Zone.Identifier.' $blockedPath
$caseResults.Add($unblockResult)

$repairRoot = New-DeploymentFromPackage 'contract-repair-winhttp-mismatch'
$winhttpPath = Join-Path $repairRoot 'winhttp.dll'
Add-Content -LiteralPath $winhttpPath -Value 'hash-mismatch' -NoNewline
$winhttpManifestEntry = Get-ManifestEntry $manifest 'winhttp.dll'
Assert-Gate ($null -ne $winhttpManifestEntry) 'Manifest does not attest winhttp.dll.' 'FoALoader.manifest.json'
Assert-Gate ((Get-Sha256 $winhttpPath) -ne $winhttpManifestEntry.sha256) 'Repair test did not create a manifest hash mismatch.' 'winhttp.dll'
$repairResult = Invoke-ContractCommand 'contract-repair-winhttp-mismatch' $contract.installerWrapper.command $contract.installerWrapper.repairArguments $repairRoot $wrapperLog
Assert-Gate ($repairResult.exitCode -eq 0) "Installer Repair exited with code $($repairResult.exitCode)." $repairResult.uiOutputPath
Assert-Gate ($repairResult.parsed.before.status -eq 'FAIL') "Installer Repair expected failed before-state, got '$($repairResult.parsed.before.status)'." $repairResult.uiOutputPath
Assert-Gate ($repairResult.parsed.status -eq 'PASS') "Installer Repair expected PASS, got '$($repairResult.parsed.status)'." $repairResult.uiOutputPath
Assert-Gate ($repairResult.parsed.after.status -eq 'PASS') "Installer Repair expected PASS after-state, got '$($repairResult.parsed.after.status)'." $repairResult.uiOutputPath
Assert-Gate (@($repairResult.parsed.actions | Where-Object { $_.path -eq 'winhttp.dll' -and $_.copied }).Count -eq 1) 'Installer Repair did not copy mismatched winhttp.dll from manifest evidence.' $repairResult.uiOutputPath
Assert-Gate ((Get-Sha256 $winhttpPath) -eq $winhttpManifestEntry.sha256) 'Installer Repair did not restore winhttp.dll to the manifest hash.' 'winhttp.dll'
Assert-Gate (Test-Path -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf) 'Installer Repair did not write installed-state ownership evidence.' 'FoALoader\state\FoALoader.installed-state.json'
$repairState = Get-Content -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.installed-state.json') -Raw | ConvertFrom-Json
Assert-Gate ($repairState.schemaVersion -eq 'foa-loader-installed-state-v1') 'Installer Repair wrote an invalid installed-state schema.' 'FoALoader\state\FoALoader.installed-state.json'
Assert-Gate (@($repairState.managedFiles | Where-Object { $_.path -eq 'winhttp.dll' }).Count -eq 1) 'Installer Repair installed-state did not include winhttp.dll ownership.' 'FoALoader\state\FoALoader.installed-state.json'
Assert-Gate (Test-Path -LiteralPath (Join-Path $repairRoot 'FoALoader\state\FoALoader.last-transaction.json') -PathType Leaf) 'Installer Repair did not write last transaction evidence.' 'FoALoader\state\FoALoader.last-transaction.json'
Assert-Gate (Test-Path -LiteralPath $repairResult.installerLogPath -PathType Leaf) 'Installer Repair did not write the organized installer log.' $repairResult.installerLogPath
Assert-ManifestDirectories $manifest $repairRoot 'contract-repair-winhttp-mismatch'
Assert-ManifestFileHashes $manifest $repairRoot 'contract-repair-winhttp-mismatch'
$caseResults.Add($repairResult)

$deployRoot = New-EmptyDeployment 'contract-deploy-empty-root'
$deployResult = Invoke-ContractCommand 'contract-deploy-empty-root' $contract.installerWrapper.command $contract.installerWrapper.deployArguments $deployRoot $wrapperLog
Assert-Gate ($deployResult.exitCode -eq 0) "Installer Deploy exited with code $($deployResult.exitCode)." $deployResult.uiOutputPath
Assert-Gate ($deployResult.parsed.before.status -eq 'FAIL') "Installer Deploy expected failed before-state for an empty root, got '$($deployResult.parsed.before.status)'." $deployResult.uiOutputPath
Assert-Gate ($deployResult.parsed.status -eq 'PASS') "Installer Deploy expected PASS, got '$($deployResult.parsed.status)'." $deployResult.uiOutputPath
Assert-Gate ($deployResult.parsed.after.status -eq 'PASS') "Installer Deploy expected PASS after-state, got '$($deployResult.parsed.after.status)'." $deployResult.uiOutputPath
Assert-Gate (@($deployResult.parsed.actions | Where-Object { $_.path -eq 'FoALoader.manifest.json' -and $_.copied }).Count -eq 1) 'Installer Deploy did not copy FoALoader.manifest.json.' $deployResult.uiOutputPath
Assert-Gate (@($deployResult.parsed.actions | Where-Object { $_.path -eq 'BepInEx/plugins' -and $_.copied }).Count -eq 1) 'Installer Deploy did not create BepInEx/plugins from manifest evidence.' $deployResult.uiOutputPath
Assert-Gate (@($deployResult.parsed.actions | Where-Object { $_.path -eq 'BepInEx/patchers' -and $_.copied }).Count -eq 1) 'Installer Deploy did not create BepInEx/patchers from manifest evidence.' $deployResult.uiOutputPath
Assert-Gate (@($deployResult.parsed.actions | Where-Object { $_.copied }).Count -ge @($manifest.files).Count) 'Installer Deploy did not copy the manifest file set.' $deployResult.uiOutputPath
Assert-Gate (Test-Path -LiteralPath (Join-Path $deployRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf) 'Installer Deploy did not write installed-state ownership evidence.' 'FoALoader\state\FoALoader.installed-state.json'
Assert-Gate (Test-Path -LiteralPath (Join-Path $deployRoot 'FoALoader\state\FoALoader.last-transaction.json') -PathType Leaf) 'Installer Deploy did not write last transaction evidence.' 'FoALoader\state\FoALoader.last-transaction.json'
Assert-Gate (Test-Path -LiteralPath $deployResult.installerLogPath -PathType Leaf) 'Installer Deploy did not write the organized installer log.' $deployResult.installerLogPath
Assert-ManifestDirectories $manifest $deployRoot 'contract-deploy-empty-root'
Assert-ManifestFileHashes $manifest $deployRoot 'contract-deploy-empty-root'
$caseResults.Add($deployResult)

$uninstallRoot = New-DeploymentFromPackage 'contract-safe-uninstall'
$deployForUninstall = Invoke-ContractCommand 'contract-safe-uninstall-deploy' $contract.installerWrapper.command $contract.installerWrapper.deployArguments $uninstallRoot $wrapperLog
Assert-Gate ($deployForUninstall.exitCode -eq 0) "Installer Deploy before safe uninstall exited with code $($deployForUninstall.exitCode)." $deployForUninstall.uiOutputPath
Assert-Gate ($deployForUninstall.parsed.status -eq 'PASS') "Installer Deploy before safe uninstall expected PASS, got '$($deployForUninstall.parsed.status)'." $deployForUninstall.uiOutputPath
$caseResults.Add($deployForUninstall)
$userPlugin = Join-Path $uninstallRoot 'BepInEx\plugins\User.Plugin.dll'
Set-Content -LiteralPath $userPlugin -Value 'user-owned-plugin'
$uninstallResult = Invoke-ContractCommand 'contract-safe-uninstall' $contract.installerWrapper.command $contract.installerWrapper.uninstallArguments $uninstallRoot $wrapperLog
Assert-Gate ($uninstallResult.exitCode -eq 0) "Installer Uninstall exited with code $($uninstallResult.exitCode)." $uninstallResult.uiOutputPath
Assert-Gate ($uninstallResult.parsed.status -eq 'PASS') "Installer Uninstall expected PASS, got '$($uninstallResult.parsed.status)'." $uninstallResult.uiOutputPath
Assert-Gate ($uninstallResult.parsed.healthState -eq 'UNINSTALLED') "Installer Uninstall expected UNINSTALLED, got '$($uninstallResult.parsed.healthState)'." $uninstallResult.uiOutputPath
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'winhttp.dll') -PathType Leaf)) 'Installer Uninstall did not remove owned winhttp.dll.' 'winhttp.dll'
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'FoALoader.manifest.json') -PathType Leaf)) 'Installer Uninstall did not remove owned FoALoader.manifest.json.' 'FoALoader.manifest.json'
Assert-Gate (Test-Path -LiteralPath $userPlugin -PathType Leaf) 'Installer Uninstall removed a user plugin file.' $userPlugin
Assert-Gate (-not (Test-Path -LiteralPath (Join-Path $uninstallRoot 'FoALoader\state\FoALoader.installed-state.json') -PathType Leaf)) 'Installer Uninstall did not remove installed-state ownership record.' 'FoALoader\state\FoALoader.installed-state.json'
Assert-Gate (@($uninstallResult.parsed.actions | Where-Object { $_.action -eq 'removed-owned-file' -and $_.path -eq 'winhttp.dll' }).Count -eq 1) 'Installer Uninstall did not report owned winhttp.dll removal.' $uninstallResult.uiOutputPath
$caseResults.Add($uninstallResult)

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$status = if ($hasErrors) { 'FAIL' } else { 'PASS' }
$releaseState = if ($hasErrors) { 'RELEASE_BLOCKED' } else { 'RELEASE_GATE_PASS' }

$result = [pscustomobject]@{
    status = $status
    releaseState = $releaseState
    packageRoot = $PackageRoot
    workRoot = $WorkRoot
    evidenceRoot = $evidenceRoot
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    artifactPath = $ArtifactPath
    contractPath = $contractPath
    manifestPath = (Join-Path $PackageRoot 'FoALoader.manifest.json')
    cases = $caseResults.ToArray()
    findings = $findings.ToArray()
}

$summaryPath = Join-Path $evidenceRoot 'FoALoader.release-gate.summary.json'
$result | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $summaryPath
$result | Add-Member -NotePropertyName summaryPath -NotePropertyValue $summaryPath

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader release gate failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
