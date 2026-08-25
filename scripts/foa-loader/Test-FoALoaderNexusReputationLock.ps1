[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot,
    [string] $ArtifactPath,
    [string] $LockPath,
    [switch] $AllowReputationReset,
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

if (Test-Path -LiteralPath $PackageRoot) {
    $PackageRoot = (Resolve-Path -LiteralPath $PackageRoot).Path
} else {
    $PackageRoot = [System.IO.Path]::GetFullPath($PackageRoot)
}

if ([string]::IsNullOrWhiteSpace($LockPath)) {
    $LockPath = Join-Path $PSScriptRoot 'FoALoader.nexus-reputation-lock.json'
}
$LockPath = [System.IO.Path]::GetFullPath($LockPath)

$findings = New-Object System.Collections.Generic.List[object]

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

function Add-ReputationFinding {
    param(
        [string] $Code,
        [string] $Stage,
        [string] $Message,
        [string] $Path
    )

    $severity = if ($AllowReputationReset) { 'Warning' } else { 'Error' }
    $findings.Add((New-Finding $Code $Stage $severity $Message $Path))
}

function Add-ErrorFinding {
    param(
        [string] $Code,
        [string] $Stage,
        [string] $Message,
        [string] $Path
    )

    $findings.Add((New-Finding $Code $Stage 'Error' $Message $Path))
}

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Resolve-ArtifactPath {
    param($Lock)

    if (-not [string]::IsNullOrWhiteSpace($ArtifactPath)) {
        return [System.IO.Path]::GetFullPath($ArtifactPath)
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($Lock.acceptedArtifact)) {
        $candidates.Add((Join-Path (Join-Path $RepositoryRoot 'bin\dist') $Lock.acceptedArtifact))
        $parentRoot = Split-Path -Parent $RepositoryRoot
        if (-not [string]::IsNullOrWhiteSpace($parentRoot)) {
            $candidates.Add((Join-Path (Join-Path $parentRoot 'mod-releases') $Lock.acceptedArtifact))
        }
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Test-ReputationLock {
    if (-not (Test-Path -LiteralPath $LockPath -PathType Leaf)) {
        Add-ErrorFinding 'NEXUS-000' 'reputation-lock' "Nexus reputation lock is missing: $LockPath" $LockPath
        return $null
    }

    $lock = Get-Content -LiteralPath $LockPath -Raw | ConvertFrom-Json
    if ($lock.schemaVersion -ne 'foa-loader-nexus-reputation-lock-v1') {
        Add-ErrorFinding 'NEXUS-000' 'reputation-lock' "Unexpected reputation lock schema '$($lock.schemaVersion)'." $LockPath
    }

    if (-not (Test-Path -LiteralPath $PackageRoot -PathType Container)) {
        Add-ErrorFinding 'NEXUS-000' 'package-root' "Package root is missing: $PackageRoot" $PackageRoot
        return $lock
    }

    foreach ($file in @($lock.sensitiveFiles)) {
        $path = Join-Path $PackageRoot $file.path
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            Add-ReputationFinding 'NEXUS-001' 'sensitive-file' "Accepted upload-sensitive file is missing from the candidate package." $file.path
            continue
        }

        $actualHash = Get-Sha256 $path
        if ($actualHash -ne $file.sha256) {
            Add-ReputationFinding 'NEXUS-001' 'sensitive-file' "Upload-sensitive file hash changed. Expected $($file.sha256), got $actualHash. Scanner impact: $($file.scannerImpact)." $file.path
        }
    }

    $manifestPath = Join-Path $PackageRoot 'FoALoader.manifest.json'
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        try {
            $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            if ($manifest.version -ne $lock.version) {
                Add-ReputationFinding 'NEXUS-003' 'package-manifest' "Candidate manifest version '$($manifest.version)' differs from accepted version '$($lock.version)'." 'FoALoader.manifest.json'
            }
            if ($manifest.sourceCommit -ne $lock.acceptedSourceCommit) {
                Add-ReputationFinding 'NEXUS-003' 'package-manifest' "Candidate manifest sourceCommit '$($manifest.sourceCommit)' differs from accepted sourceCommit '$($lock.acceptedSourceCommit)'." 'FoALoader.manifest.json'
            }
        } catch {
            Add-ErrorFinding 'NEXUS-003' 'package-manifest' "Candidate manifest could not be parsed: $($_.Exception.Message)" 'FoALoader.manifest.json'
        }
    } else {
        Add-ReputationFinding 'NEXUS-003' 'package-manifest' 'Candidate package manifest is missing.' 'FoALoader.manifest.json'
    }

    $resolvedArtifact = Resolve-ArtifactPath $lock
    if ([string]::IsNullOrWhiteSpace($resolvedArtifact) -or -not (Test-Path -LiteralPath $resolvedArtifact -PathType Leaf)) {
        Add-ReputationFinding 'NEXUS-002' 'artifact-hash' "Accepted upload artifact was not found. Expected '$($lock.acceptedArtifact)'." $lock.acceptedArtifact
    } else {
        $actualArtifactHash = Get-Sha256 $resolvedArtifact
        if ($actualArtifactHash -ne $lock.acceptedArtifactSha256) {
            Add-ReputationFinding 'NEXUS-002' 'artifact-hash' "Upload artifact hash changed. Expected $($lock.acceptedArtifactSha256), got $actualArtifactHash. This is a new Nexus/scanner reputation target." $resolvedArtifact
        }
    }

    $lock
}

try {
    $lock = Test-ReputationLock
    $allowReset = [bool] $AllowReputationReset.IsPresent
    $errors = @($findings | Where-Object { $_.severity -eq 'Error' })
    $warnings = @($findings | Where-Object { $_.severity -eq 'Warning' })
    $status = if ($errors.Count -gt 0) { 'FAIL' } elseif ($warnings.Count -gt 0) { 'WARN' } else { 'PASS' }
    $state = if ($status -eq 'PASS') {
        'NEXUS_ACCEPTED_HASH_MATCH'
    } elseif ($allowReset -and $warnings.Count -gt 0) {
        'REPUTATION_RESET_APPROVED'
    } else {
        'REPUTATION_RESET_REQUIRED'
    }

    $resolvedArtifact = if ($null -ne $lock) { Resolve-ArtifactPath $lock } else { $null }
    if ($status -eq 'PASS') {
        $summary = 'Candidate matches the accepted Nexus upload hash and upload-sensitive file hashes.'
    } elseif ($allowReset) {
        $summary = 'Candidate changes Nexus/scanner reputation hashes, but an explicit reputation reset was allowed.'
    } else {
        $summary = 'Candidate changes Nexus/scanner reputation hashes. Do not upload without deliberate approval.'
    }

    $result = [pscustomobject]@{
        status = $status
        reputationState = $state
        packageRoot = $PackageRoot
        artifactPath = $resolvedArtifact
        lockPath = $LockPath
        acceptedArtifact = $lock.acceptedArtifact
        acceptedArtifactSha256 = $lock.acceptedArtifactSha256
        acceptedSourceCommit = $lock.acceptedSourceCommit
        allowReputationReset = $allowReset
        checkedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        summary = $summary
        findings = $findings.ToArray()
    }

    if ($AsJson) {
        $result | ConvertTo-Json -Depth 8
    } else {
        $result
    }

    if ($status -eq 'FAIL' -and -not $NoThrow) {
        throw $result.summary
    }
} catch {
    if ($NoThrow) {
        $allowReset = [bool] $AllowReputationReset.IsPresent
        $result = [pscustomobject]@{
            status = 'FAIL'
            reputationState = 'REPUTATION_LOCK_ERROR'
            packageRoot = $PackageRoot
            artifactPath = $ArtifactPath
            lockPath = $LockPath
            allowReputationReset = $allowReset
            checkedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
            summary = $_.Exception.Message
            findings = @((New-Finding 'NEXUS-000' 'reputation-lock' 'Error' $_.Exception.Message $LockPath))
        }
        if ($AsJson) {
            $result | ConvertTo-Json -Depth 8
        } else {
            $result
        }
    } else {
        throw
    }
}
