[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $WorkRoot
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
} else {
    $RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
}

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $RepositoryRoot 'bin\foa-loader-runtime-detector-fixtures'
}

$WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)
$binRoot = [System.IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin'))
$binPrefix = $binRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "WorkRoot must stay under the repository bin directory. WorkRoot: $WorkRoot"
}

$detectorPath = Join-Path $RepositoryRoot 'scripts\foa-loader\Invoke-FoALoaderRuntimeDetector.ps1'
if (-not (Test-Path -LiteralPath $detectorPath -PathType Leaf)) {
    throw "Runtime detector script is missing: $detectorPath"
}

$failures = New-Object System.Collections.Generic.List[string]
$passedCases = New-Object System.Collections.Generic.List[string]
$caseSummaries = New-Object System.Collections.Generic.List[object]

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

function Reset-WorkRoot {
    if (Test-Path -LiteralPath $WorkRoot) {
        Remove-Item -LiteralPath $WorkRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
}

function New-FixtureGameRoot {
    param([string] $Name)

    $gameRoot = Join-Path $WorkRoot (Join-Path $Name 'game')
    New-Item -ItemType Directory -Path $gameRoot -Force | Out-Null
    $gameRoot
}

function New-EmptyFixtureFile {
    param(
        [string] $Root,
        [string] $RelativePath
    )

    $path = Join-Path $Root $RelativePath
    $directory = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    Set-Content -LiteralPath $path -Value '' -Encoding UTF8
}

function Write-FixtureTextFile {
    param(
        [string] $Root,
        [string] $RelativePath,
        [string] $Value
    )

    $path = Join-Path $Root $RelativePath
    $directory = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    Set-Content -LiteralPath $path -Value $Value -Encoding UTF8
}

function Add-MonoRuntime {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'TaintedGrail.exe'
    New-EmptyFixtureFile $Root 'TaintedGrail_Data\Managed\Assembly-CSharp.dll'
}

function Add-Il2CppRuntime {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'TaintedGrail.exe'
    New-EmptyFixtureFile $Root 'GameAssembly.dll'
    New-EmptyFixtureFile $Root 'TaintedGrail_Data\il2cpp_data\Metadata\global-metadata.dat'
}

function Add-DoorstopMono {
    param([string] $Root)

    Write-FixtureTextFile $Root 'doorstop_config.ini' @'
[UnityDoorstop]
enabled=true
target_assembly=BepInEx\core\BepInEx.Preloader.dll
redirect_output_log=true
ignore_disable_switch=true
dll_search_path_override=BepInEx\core
'@
}

function Add-DoorstopIl2Cpp {
    param([string] $Root)

    Write-FixtureTextFile $Root 'doorstop_config.ini' @'
[UnityDoorstop]
enabled=true
target_assembly=BepInEx\core\BepInEx.Unity.IL2CPP.dll
redirect_output_log=true
ignore_disable_switch=true
'@
}

function Add-BepInEx5 {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'winhttp.dll'
    Add-DoorstopMono $Root
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Preloader.dll'
    New-Item -ItemType Directory -Path (Join-Path $Root 'BepInEx\plugins') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Root 'BepInEx\patchers') -Force | Out-Null
}

function Add-BepInEx6Il2Cpp {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'winhttp.dll'
    Add-DoorstopIl2Cpp $Root
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Core.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Preloader.Core.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Unity.Common.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Unity.IL2CPP.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.Unity.IL2CPP.dll.config'
    New-EmptyFixtureFile $Root 'BepInEx\core\Cpp2IL.Core.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\Il2CppInterop.Common.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\Il2CppInterop.Generator.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\Il2CppInterop.HarmonySupport.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\Il2CppInterop.Runtime.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\LibCpp2IL.dll'
    New-EmptyFixtureFile $Root 'BepInEx\core\dobby.dll'
    New-EmptyFixtureFile $Root 'dotnet\.version'
    New-EmptyFixtureFile $Root 'dotnet\coreclr.dll'
    New-EmptyFixtureFile $Root 'dotnet\hostpolicy.dll'
    New-Item -ItemType Directory -Path (Join-Path $Root 'BepInEx\plugins') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Root 'BepInEx\config') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Root 'BepInEx\interop') -Force | Out-Null
}

function Add-FoALoaderRecords {
    param(
        [string] $Root,
        [string] $Backend
    )

    $targetRuntime = 'Windows x64 Unity Mono'
    if ($Backend -eq 'IL2CPP') {
        $targetRuntime = 'Windows x64 Unity IL2CPP'
    }

    $manifest = [pscustomobject]@{
        schemaVersion = 'foa-loader-manifest-v1'
        package = 'FoA Loader detector fixture'
        version = '0.0.0-fixture'
        backend = $Backend
        targetGame = 'Tainted Grail: The Fall of Avalon'
        targetRuntime = $targetRuntime
        files = @()
        directories = @()
    }
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $Root 'FoALoader.manifest.json') -Encoding UTF8

    $stateDirectory = Join-Path $Root 'FoALoader\state'
    New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
    $state = [pscustomobject]@{
        schemaVersion = 'foa-loader-installed-state-v1'
        package = 'FoA Loader detector fixture'
        version = '0.0.0-fixture'
        backend = $Backend
        targetGame = 'Tainted Grail: The Fall of Avalon'
        targetRuntime = $targetRuntime
        installedAtUtc = '2026-08-29T00:00:00Z'
        transactionId = 'fixture'
        managedFiles = @()
        managedDirectories = @()
    }
    $state | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $stateDirectory 'FoALoader.installed-state.json') -Encoding UTF8
}

function Add-CustomBepInEx {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'winhttp.dll'
    Write-FixtureTextFile $Root 'doorstop_config.ini' @'
[UnityDoorstop]
enabled=true
target_assembly=CustomLoader\Custom.Loader.dll
'@
    New-EmptyFixtureFile $Root 'BepInEx\core\Custom.Loader.dll'
}

function Add-PartialMonoLoader {
    param([string] $Root)

    New-EmptyFixtureFile $Root 'winhttp.dll'
    Add-DoorstopMono $Root
    New-EmptyFixtureFile $Root 'BepInEx\core\BepInEx.dll'
    Add-FoALoaderRecords $Root 'Mono'
}

Reset-WorkRoot

$cases = @(
    [pscustomobject]@{
        name = 'no-loader-mono'
        expectedRuntime = 'Mono'
        expectedState = 'NO_LOADER'
        setup = { param($Root) Add-MonoRuntime $Root }
    },
    [pscustomobject]@{
        name = 'no-loader-il2cpp'
        expectedRuntime = 'IL2CPP'
        expectedState = 'NO_LOADER'
        setup = { param($Root) Add-Il2CppRuntime $Root }
    },
    [pscustomobject]@{
        name = 'foa-loader-mono'
        expectedRuntime = 'Mono'
        expectedState = 'FOA_LOADER_MONO'
        setup = {
            param($Root)
            Add-MonoRuntime $Root
            Add-BepInEx5 $Root
            Add-FoALoaderRecords $Root 'Mono'
        }
    },
    [pscustomobject]@{
        name = 'foa-loader-il2cpp'
        expectedRuntime = 'IL2CPP'
        expectedState = 'FOA_LOADER_IL2CPP'
        setup = {
            param($Root)
            Add-Il2CppRuntime $Root
            Add-BepInEx6Il2Cpp $Root
            Add-FoALoaderRecords $Root 'IL2CPP'
        }
    },
    [pscustomobject]@{
        name = 'stock-bepinex5-mono'
        expectedRuntime = 'Mono'
        expectedState = 'KNOWN_STOCK_BEPINEX5'
        setup = {
            param($Root)
            Add-MonoRuntime $Root
            Add-BepInEx5 $Root
        }
    },
    [pscustomobject]@{
        name = 'stock-bepinex6-il2cpp'
        expectedRuntime = 'IL2CPP'
        expectedState = 'KNOWN_STOCK_BEPINEX6'
        setup = {
            param($Root)
            Add-Il2CppRuntime $Root
            Add-BepInEx6Il2Cpp $Root
        }
    },
    [pscustomobject]@{
        name = 'custom-bepinex-il2cpp'
        expectedRuntime = 'IL2CPP'
        expectedState = 'CUSTOM_BEPINEX'
        setup = {
            param($Root)
            Add-Il2CppRuntime $Root
            Add-CustomBepInEx $Root
        }
    },
    [pscustomobject]@{
        name = 'partial-or-corrupt-mono'
        expectedRuntime = 'Mono'
        expectedState = 'PARTIAL_OR_CORRUPT'
        setup = {
            param($Root)
            Add-MonoRuntime $Root
            Add-PartialMonoLoader $Root
        }
    },
    [pscustomobject]@{
        name = 'mixed-backends-il2cpp'
        expectedRuntime = 'IL2CPP'
        expectedState = 'MIXED_BACKENDS'
        setup = {
            param($Root)
            Add-Il2CppRuntime $Root
            Add-BepInEx5 $Root
            Add-BepInEx6Il2Cpp $Root
            Add-FoALoaderRecords $Root 'IL2CPP'
        }
    },
    [pscustomobject]@{
        name = 'unknown-loader'
        expectedRuntime = 'Unknown'
        expectedState = 'UNKNOWN_LOADER'
        setup = { param($Root) New-EmptyFixtureFile $Root 'TaintedGrail.exe' }
    }
)

foreach ($case in $cases) {
    $gameRoot = New-FixtureGameRoot $case.name
    $setup = $case.setup
    & $setup $gameRoot

    $json = & $detectorPath -GameRoot $gameRoot -AsJson
    $result = $json | ConvertFrom-Json

    Assert-True ($result.runtime -eq $case.expectedRuntime) "Case '$($case.name)' expected runtime '$($case.expectedRuntime)', got '$($result.runtime)'."
    Assert-True ($result.loaderState -eq $case.expectedState) "Case '$($case.name)' expected loaderState '$($case.expectedState)', got '$($result.loaderState)'."

    if ($result.runtime -eq $case.expectedRuntime -and $result.loaderState -eq $case.expectedState) {
        $passedCases.Add($case.name)
    }

    $caseSummaries.Add([pscustomobject]@{
        name = $case.name
        expectedRuntime = $case.expectedRuntime
        actualRuntime = $result.runtime
        expectedState = $case.expectedState
        actualState = $result.loaderState
        defaultAction = $result.defaultAction
        findingCodes = @($result.findings | ForEach-Object { $_.code })
    })
}

$summary = [pscustomobject]@{
    schemaVersion = 'foa-loader-runtime-detector-fixtures-v1'
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    detector = $detectorPath
    workRoot = $WorkRoot
    passed = $passedCases.Count
    failed = $failures.Count
    cases = $caseSummaries.ToArray()
}

$summaryPath = Join-Path $WorkRoot 'FoALoaderRuntimeDetectorFixtures.summary.json'
$summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $summaryPath -Encoding UTF8

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Host "FAIL: $failure" -ForegroundColor Red
    }
    throw "$($failures.Count) FoA Loader runtime detector fixture assertion(s) failed. Summary: $summaryPath"
}

Write-Host "FoA Loader runtime detector fixture cases passed: $($passedCases.Count)"
Write-Host "Summary: $summaryPath"
