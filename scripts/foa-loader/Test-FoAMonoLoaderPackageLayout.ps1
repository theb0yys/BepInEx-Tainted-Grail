[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
} else {
    $RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
}

$failures = New-Object System.Collections.Generic.List[string]

function Assert-True {
    param(
        [bool] $Condition,
        [string] $Message
    )

    if (-not $Condition) {
        $failures.Add($Message)
    }
}

function Read-RepoFile {
    param([string] $RelativePath)
    Get-Content -LiteralPath (Join-Path $RepositoryRoot $RelativePath) -Raw
}

$props = Read-RepoFile 'Directory.Build.props'
Assert-True ($props -match '<BepInExVersionPrefix>5\.4\.23\.5</BepInExVersionPrefix>') 'BepInEx v5.4.23.5 must remain the Phase 1 FoA Mono baseline.'

$build = Read-RepoFile 'build.cake'
Assert-True ($build -match 'const string DOORSTOP_VER = "4\.5\.0";') 'UnityDoorstop 4.5.0 must remain pinned.'
Assert-True ($build -match 'FoALoader\.manifest\.json') 'Build must generate FoALoader.manifest.json.'
Assert-True ($build -match 'Verify-FoAMonoLoaderPackage\.ps1') 'Build must package the FoA validator script.'
Assert-True ($build -match 'os == "win" && arch == "x64"') 'FoA manifest and validator must only be packaged for Windows x64.'
Assert-True ($build -match 'FoA_Mono_Loader_win_x64') 'Build must produce a FoA-named Windows x64 release artifact.'
Assert-True ($build -match 'foa-loader-package-attestation-v1') 'Build must write a package hash attestation record.'
Assert-True ($build -match '\.sha256') 'Build must write a package SHA-256 sidecar.'
Assert-True ($build -match 'SHA256') 'Build must use SHA-256 package attestation.'

$doorstop = Read-RepoFile 'doorstop\doorstop_config.ini'
Assert-True ($doorstop -match '(?im)^\s*target_assembly\s*=\s*BepInEx\\core\\BepInEx\.Preloader\.dll\s*$') 'Doorstop target_assembly must be the v5 Mono preloader.'
Assert-True ($doorstop -match '(?im)^\s*redirect_output_log\s*=\s*true\s*$') 'Doorstop output_log redirection must be enabled.'
Assert-True ($doorstop -notmatch 'BepInEx\.Unity\.Mono\.Preloader\.dll') 'Doorstop config must not target the v6 Mono preloader.'

$diagnostics = Read-RepoFile 'BepInEx.Preloader\FoABootstrapDiagnostics.cs'
Assert-True ($diagnostics -match 'FoALoader\.bootstrap\.log') 'Preloader diagnostics must write FoALoader.bootstrap.log.'
Assert-True ($diagnostics -match 'BEP-001') 'Preloader diagnostics must report missing/wrong core files as BEP-001.'
Assert-True ($diagnostics -match 'PKG-002') 'Preloader diagnostics must report mixed BepInEx generation markers as PKG-002.'

$entrypoint = Read-RepoFile 'BepInEx.Preloader\Entrypoint.cs'
Assert-True ($entrypoint -match 'FOA-BOOT-001') 'Doorstop entrypoint must write a managed-bootstrap marker.'
Assert-True ($entrypoint -match 'critical-assembly-load') 'Critical assembly load failures must be recorded.'

$preloader = Read-RepoFile 'BepInEx.Preloader\Preloader.cs'
Assert-True ($preloader -match 'FOA-BOOT-100') 'Preloader start must write a bootstrap marker.'
Assert-True ($preloader -match 'FOA-BOOT-199') 'Preloader finish must write a bootstrap marker.'

$validatorPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Verify-FoAMonoLoaderPackage.ps1'
Assert-True (Test-Path -LiteralPath $validatorPath -PathType Leaf) 'FoA validator script must exist.'
$null = [scriptblock]::Create((Get-Content -LiteralPath $validatorPath -Raw))
Assert-True ((Get-Content -LiteralPath $validatorPath -Raw) -match '\$NoThrow') 'FoA validator must support non-throwing failure-injection checks.'

$failureInjectionPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Test-FoAMonoLoaderFailureInjection.ps1'
Assert-True (Test-Path -LiteralPath $failureInjectionPath -PathType Leaf) 'FoA failure-injection test script must exist.'
$failureInjection = Get-Content -LiteralPath $failureInjectionPath -Raw
$null = [scriptblock]::Create($failureInjection)
Assert-True ($failureInjection -match 'missing-winhttp') 'Failure-injection tests must cover missing winhttp.dll.'
Assert-True ($failureInjection -match 'corrupt-winhttp') 'Failure-injection tests must cover corrupt winhttp.dll.'
Assert-True ($failureInjection -match 'invalid-doorstop-config') 'Failure-injection tests must cover invalid doorstop_config.ini.'
Assert-True ($failureInjection -match 'stale-preloader-core-hash') 'Failure-injection tests must cover stale BepInEx core hashes.'
Assert-True ($failureInjection -match 'mixed-v6-core-marker') 'Failure-injection tests must cover mixed BepInEx generation markers.'
Assert-True ($failureInjection -match 'preloader-exception-diagnostics') 'Failure-injection tests must cover preloader exception diagnostics.'

if (-not [string]::IsNullOrWhiteSpace($PackageRoot)) {
    & $validatorPath -PackageRoot $PackageRoot | Out-Null
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Error $failure
    }

    throw "FoA Mono Loader package-layout test failed with $($failures.Count) finding(s)."
}

Write-Host "FoA Mono Loader package-layout test passed."
