[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $PackageRoot,

    [ValidateSet('UnsignedDev', 'SignedRelease')]
    [string] $ExpectedState = 'UnsignedDev',

    [string] $ExpectedPublisher,

    [string] $ExpectedThumbprint,

    [switch] $AsJson,

    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'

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

function Get-RelativePackagePath {
    param(
        [string] $Root,
        [string] $Path
    )

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $fullPath.Substring($Root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

function Get-FileSignatureState {
    param(
        [string] $Root,
        [string] $RelativePath,
        [bool] $RequireSigned
    )

    $path = Join-Path $Root $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [pscustomobject]@{
            path = $RelativePath
            exists = $false
            status = 'Missing'
            signerSubject = $null
            signerThumbprint = $null
            timestampSubject = $null
            sha256 = $null
        }
    }

    $signature = Get-AuthenticodeSignature -LiteralPath $path
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    [pscustomobject]@{
        path = Get-RelativePackagePath $Root $path
        exists = $true
        status = [string] $signature.Status
        signerSubject = if ($signature.SignerCertificate) { $signature.SignerCertificate.Subject } else { $null }
        signerThumbprint = if ($signature.SignerCertificate) { $signature.SignerCertificate.Thumbprint } else { $null }
        timestampSubject = if ($signature.TimeStamperCertificate) { $signature.TimeStamperCertificate.Subject } else { $null }
        sha256 = "sha256:$hash"
        requiredForSignedRelease = $RequireSigned
    }
}

$root = (Resolve-Path -LiteralPath $PackageRoot).Path
$findings = New-Object System.Collections.Generic.List[object]
$toolFiles = @('FoALoader.Tools.exe', 'FoALoader.Tools.dll')
$contextFiles = @('winhttp.dll')
$states = New-Object System.Collections.Generic.List[object]

foreach ($file in $toolFiles) {
    $state = Get-FileSignatureState $root $file ($ExpectedState -eq 'SignedRelease')
    $states.Add($state)

    if (-not $state.exists) {
        $findings.Add((New-Finding 'SIG-001' 'signing-readiness' 'Error' 'Required desktop tool file is missing.' $file))
        continue
    }

    if ($ExpectedState -eq 'SignedRelease') {
        if ($state.status -ne 'Valid') {
            $findings.Add((New-Finding 'SIG-001' 'signing-readiness' 'Error' "Desktop tool file is not valid Authenticode signed. Status: $($state.status)." $state.path))
        }
        if (-not [string]::IsNullOrWhiteSpace($ExpectedPublisher) -and ($null -eq $state.signerSubject -or $state.signerSubject -notlike "*$ExpectedPublisher*")) {
            $findings.Add((New-Finding 'SIG-002' 'signing-readiness' 'Error' "Signer subject does not match expected publisher '$ExpectedPublisher'." $state.path))
        }
        if (-not [string]::IsNullOrWhiteSpace($ExpectedThumbprint) -and ($null -eq $state.signerThumbprint -or $state.signerThumbprint -ne $ExpectedThumbprint)) {
            $findings.Add((New-Finding 'SIG-002' 'signing-readiness' 'Error' 'Signer thumbprint does not match the expected certificate.' $state.path))
        }
        if ([string]::IsNullOrWhiteSpace($state.timestampSubject)) {
            $findings.Add((New-Finding 'SIG-003' 'signing-readiness' 'Warning' 'Signed release file has no timestamp certificate recorded by Get-AuthenticodeSignature.' $state.path))
        }
    } elseif ($state.status -ne 'Valid') {
        $findings.Add((New-Finding 'SIG-DEV' 'signing-readiness' 'Warning' "Unsigned development package file. Status: $($state.status)." $state.path))
    }
}

foreach ($file in $contextFiles) {
    $state = Get-FileSignatureState $root $file $false
    $states.Add($state)
    if (-not $state.exists) {
        $findings.Add((New-Finding 'SIG-CTX' 'signing-readiness' 'Error' 'Context file is missing from package.' $file))
    } elseif ($state.status -ne 'Valid') {
        $findings.Add((New-Finding 'SIG-CTX' 'signing-readiness' 'Warning' "Third-party native proxy is not Authenticode signed. Status: $($state.status). Upload notes must explain UnityDoorstop/BepInEx provenance." $state.path))
    }
}

foreach ($requiredNote in @('FoALoader.security-notes.txt', 'FoALoader.upload-checklist.txt', 'README_FIRST_EXTRACT_ALL.txt', 'FoALoader.manifest.json')) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $requiredNote) -PathType Leaf)) {
        $findings.Add((New-Finding 'SIG-DOC' 'upload-readiness' 'Error' 'Required upload/signing support document is missing.' $requiredNote))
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
    expectedState = $ExpectedState
    packageRoot = $root
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    files = $states.ToArray()
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Loader signing readiness failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
