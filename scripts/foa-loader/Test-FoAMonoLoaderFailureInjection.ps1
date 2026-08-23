[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $PackageRoot,
    [string] $WorkRoot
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

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $RepositoryRoot 'bin\foa-loader-failure-injection'
}
$WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)

$binRoot = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin'))
$binPrefix = $binRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "WorkRoot must stay under the repository bin directory. WorkRoot: $WorkRoot"
}

$validatorPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Verify-FoAMonoLoaderPackage.ps1'
if (-not (Test-Path -LiteralPath $validatorPath -PathType Leaf)) {
    throw "Validator script is missing: $validatorPath"
}

$failures = New-Object System.Collections.Generic.List[string]
$passedCases = New-Object System.Collections.Generic.List[string]

function Add-Failure {
    param([string] $Message)
    $failures.Add($Message)
}

function Assert-True {
    param(
        [bool] $Condition,
        [string] $Message
    )

    if (-not $Condition) {
        Add-Failure $Message
    }
}

function Reset-CasePackage {
    param([string] $Name)

    $caseRoot = Join-Path $WorkRoot $Name
    if (Test-Path -LiteralPath $caseRoot) {
        Remove-Item -LiteralPath $caseRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $caseRoot -Force | Out-Null
    Get-ChildItem -LiteralPath $PackageRoot -Force | Copy-Item -Destination $caseRoot -Recurse -Force
    $caseRoot
}

function Invoke-PackageValidator {
    param([string] $CaseRoot)

    $json = & $validatorPath -PackageRoot $CaseRoot -AllowRuntimeFiles -AsJson -NoThrow
    $json | ConvertFrom-Json
}

function Assert-Finding {
    param(
        [object] $Result,
        [string] $CaseName,
        [string] $Code,
        [string] $Stage,
        [string] $Path
    )

    $findings = @($Result.findings)
    $match = $findings | Where-Object {
        $_.code -eq $Code -and
        $_.stage -eq $Stage -and
        ([string]::IsNullOrWhiteSpace($Path) -or $_.path -eq $Path)
    } | Select-Object -First 1

    Assert-True ($null -ne $match) "Case '$CaseName' did not report expected finding code=$Code stage=$Stage path=$Path."
}

function Run-PackageCase {
    param(
        [string] $Name,
        [scriptblock] $Mutation,
        [string] $ExpectedCode,
        [string] $ExpectedStage,
        [string] $ExpectedPath
    )

    $failureCountBefore = $failures.Count
    $caseRoot = Reset-CasePackage $Name
    & $Mutation $caseRoot
    $result = Invoke-PackageValidator $caseRoot

    Assert-True ($result.status -eq 'FAIL') "Case '$Name' expected validator status FAIL, got '$($result.status)'."
    Assert-Finding $result $Name $ExpectedCode $ExpectedStage $ExpectedPath

    if ($failures.Count -eq $failureCountBefore) {
        $passedCases.Add($Name)
    }
}

function Test-PreloaderExceptionDiagnostics {
    $name = 'preloader-exception-diagnostics'
    $failureCountBefore = $failures.Count
    $caseRoot = Reset-CasePackage $name
    $coreRoot = Join-Path $caseRoot 'BepInEx\core'
    $preloaderPath = Join-Path $coreRoot 'BepInEx.Preloader.dll'
    $logPath = Join-Path $caseRoot 'FoALoader\logs\bootstrap\FoALoader.bootstrap.log'

    $resolver = [ResolveEventHandler] {
        param($sender, $args)
        $assemblyName = New-Object System.Reflection.AssemblyName($args.Name)
        $candidate = Join-Path $coreRoot ($assemblyName.Name + '.dll')
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [System.Reflection.Assembly]::LoadFrom($candidate)
        }
        return $null
    }

    [AppDomain]::CurrentDomain.add_AssemblyResolve($resolver)
    $previousDirectory = [System.IO.Directory]::GetCurrentDirectory()
    Push-Location $caseRoot
    try {
        [System.IO.Directory]::SetCurrentDirectory($caseRoot)
        $assembly = [System.Reflection.Assembly]::LoadFrom($preloaderPath)
        $type = $assembly.GetType('BepInEx.Preloader.FoABootstrapDiagnostics', $true)
        $method = $type.GetMethod('Exception', [System.Reflection.BindingFlags]'Public, Static')
        $exception = [System.Exception](New-Object System.Exception('Phase 2 injected preloader exception'))
        $arguments = [object[]] @('BEP-002', 'preloader', 'Injected preloader exception path.', $exception, 'case=preloader-exception-diagnostics')
        $method.Invoke($null, $arguments) | Out-Null
    } finally {
        [System.IO.Directory]::SetCurrentDirectory($previousDirectory)
        Pop-Location
        [AppDomain]::CurrentDomain.remove_AssemblyResolve($resolver)
    }

    Assert-True (Test-Path -LiteralPath $logPath -PathType Leaf) "Case '$name' did not write FoALoader\logs\bootstrap\FoALoader.bootstrap.log."
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        $log = Get-Content -LiteralPath $logPath -Raw
        Assert-True ($log -match 'code=BEP-002') "Case '$name' log did not include code=BEP-002."
        Assert-True ($log -match 'stage=preloader') "Case '$name' log did not include stage=preloader."
        Assert-True ($log -match 'Injected preloader exception path') "Case '$name' log did not include the injected exception message."
    }

    $entrypoint = Get-Content -LiteralPath (Join-Path $RepositoryRoot 'BepInEx.Preloader\Entrypoint.cs') -Raw
    $preloader = Get-Content -LiteralPath (Join-Path $RepositoryRoot 'BepInEx.Preloader\Preloader.cs') -Raw
    Assert-True ($entrypoint -match 'FoABootstrapDiagnostics\.Exception\("BEP-002", "doorstop-entry"') "Entrypoint catch path does not record BEP-002."
    Assert-True ($preloader -match 'FoABootstrapDiagnostics\.Exception\("BEP-002", "preloader"') "Preloader catch path does not record BEP-002."

    if ($failures.Count -eq $failureCountBefore) {
        $passedCases.Add($name)
    }
}

if (Test-Path -LiteralPath $WorkRoot) {
    Remove-Item -LiteralPath $WorkRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null

$baseline = Invoke-PackageValidator $PackageRoot
Assert-True ($baseline.status -eq 'PASS') "Baseline package must validate before failure injection. Got '$($baseline.status)'."
Assert-True (@($baseline.findings).Count -eq 0) 'Baseline package must not have validator findings before failure injection.'

Run-PackageCase 'missing-winhttp' {
    param([string] $caseRoot)
    Remove-Item -LiteralPath (Join-Path $caseRoot 'winhttp.dll') -Force
} 'NAT-001' 'native-proxy' 'winhttp.dll'

Run-PackageCase 'corrupt-winhttp' {
    param([string] $caseRoot)
    [System.IO.File]::WriteAllBytes((Join-Path $caseRoot 'winhttp.dll'), [byte[]] @(0x4e, 0x4f, 0x50, 0x45))
} 'NAT-001' 'native-proxy' 'winhttp.dll'

Run-PackageCase 'invalid-doorstop-config' {
    param([string] $caseRoot)
    $configPath = Join-Path $caseRoot 'doorstop_config.ini'
    $config = Get-Content -LiteralPath $configPath -Raw
    $config = $config -replace '(?im)^\s*target_assembly\s*=.*$', 'target_assembly=BepInEx\core\BepInEx.Unity.Mono.Preloader.dll'
    $config = $config -replace '(?im)^\s*redirect_output_log\s*=.*$', 'redirect_output_log = false'
    $config = $config -replace '(?im)^\s*ignore_disable_switch\s*=.*$', 'ignore_disable_switch = false'
    $config = $config -replace '(?im)^\s*dll_search_path_override\s*=.*$', 'dll_search_path_override ='
    Set-Content -LiteralPath $configPath -Value $config -NoNewline
} 'NAT-003' 'doorstop-config' 'doorstop_config.ini'

Run-PackageCase 'missing-preloader-core' {
    param([string] $caseRoot)
    Remove-Item -LiteralPath (Join-Path $caseRoot 'BepInEx\core\BepInEx.Preloader.dll') -Force
} 'BEP-001' 'preloader-core' 'BepInEx\core\BepInEx.Preloader.dll'

Run-PackageCase 'stale-preloader-core-hash' {
    param([string] $caseRoot)
    $preloaderPath = Join-Path $caseRoot 'BepInEx\core\BepInEx.Preloader.dll'
    Add-Content -LiteralPath $preloaderPath -Value 'stale-core-marker' -NoNewline
} 'PKG-001' 'manifest' 'BepInEx/core/BepInEx.Preloader.dll'

Run-PackageCase 'mixed-v6-core-marker' {
    param([string] $caseRoot)
    $markerPath = Join-Path $caseRoot 'BepInEx\core\BepInEx.Unity.Mono.Preloader.dll'
    [System.IO.File]::WriteAllBytes($markerPath, [byte[]] @(0x4d, 0x49, 0x58, 0x45, 0x44))
} 'PKG-002' 'package-layout' 'BepInEx\core\BepInEx.Unity.Mono.Preloader.dll'

Test-PreloaderExceptionDiagnostics

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Error $failure
    }

    throw "FoA Mono Loader failure-injection test failed with $($failures.Count) finding(s)."
}

[pscustomobject]@{
    status = 'PASS'
    packageRoot = $PackageRoot
    workRoot = $WorkRoot
    passedCases = $passedCases.ToArray()
}

Write-Host "FoA Mono Loader failure-injection test passed."
