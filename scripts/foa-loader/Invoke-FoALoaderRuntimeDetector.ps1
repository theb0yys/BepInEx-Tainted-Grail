[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $GameRoot,
    [switch] $AsJson
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')

$root = (Resolve-Path -LiteralPath $GameRoot).Path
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

function Join-GamePath {
    param([string] $RelativePath)
    Join-Path $root $RelativePath
}

function Test-RelativeLeaf {
    param([string] $RelativePath)
    Test-Path -LiteralPath (Join-GamePath $RelativePath) -PathType Leaf
}

function Test-RelativeDirectory {
    param([string] $RelativePath)
    Test-Path -LiteralPath (Join-GamePath $RelativePath) -PathType Container
}

function Get-DisplayPath {
    param([string] $Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $prefix = $root.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if ($fullPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($prefix.Length).Replace('\', '/')
    }

    $fullPath.Replace('\', '/')
}

function Read-OptionalText {
    param([string] $RelativePath)

    $path = Join-GamePath $RelativePath
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        return Get-Content -LiteralPath $path -Raw
    }

    $null
}

function Get-DoorstopTargetAssembly {
    param([string] $Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $null
    }

    $match = [regex]::Match($Text, '(?im)^\s*target_assembly\s*=\s*(.+?)\s*$')
    if ($match.Success) {
        return $match.Groups[1].Value.Trim().Replace('/', '\')
    }

    $null
}

function Normalize-Backend {
    param([object] $Value)

    if ($null -eq $Value) {
        return $null
    }

    $text = [string] $Value
    if ($text -match '(?i)il2cpp') {
        return 'IL2CPP'
    }

    if ($text -match '(?i)\bmono\b') {
        return 'Mono'
    }

    $null
}

function Read-JsonRecord {
    param(
        [string] $RelativePath,
        [string] $ExpectedSchema,
        [string] $Code
    )

    $path = Join-GamePath $RelativePath
    $result = [pscustomobject]@{
        present = (Test-Path -LiteralPath $path -PathType Leaf)
        valid = $false
        record = $null
        backend = $null
    }

    if (-not $result.present) {
        return $result
    }

    try {
        $record = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $result.record = $record
        if ($record.schemaVersion -eq $ExpectedSchema) {
            $result.valid = $true
        } else {
            Add-Finding $Code 'ownership-record' 'Warning' "Record schema is '$($record.schemaVersion)', expected '$ExpectedSchema'." $RelativePath.Replace('\', '/')
        }

        $backend = Normalize-Backend $record.backend
        if ($null -eq $backend) {
            $backend = Normalize-Backend $record.loaderBackend
        }
        if ($null -eq $backend) {
            $backend = Normalize-Backend $record.targetRuntime
        }

        $result.backend = $backend
    } catch {
        Add-Finding $Code 'ownership-record' 'Error' "Record could not be parsed: $($_.Exception.Message)" $RelativePath.Replace('\', '/')
    }

    $result
}

function Get-DefaultAction {
    param(
        [string] $LoaderState,
        [string] $Runtime
    )

    if ($LoaderState -eq 'NO_LOADER' -and $Runtime -eq 'Mono') {
        return 'DEPLOY_MONO_CANDIDATE'
    }
    if ($LoaderState -eq 'NO_LOADER' -and $Runtime -eq 'IL2CPP') {
        return 'DEPLOY_IL2CPP_CANDIDATE'
    }
    if ($LoaderState -eq 'FOA_LOADER_MONO' -and $Runtime -eq 'Mono') {
        return 'VALIDATE_OR_REPAIR_MONO_ONLY'
    }
    if ($LoaderState -eq 'FOA_LOADER_IL2CPP' -and $Runtime -eq 'IL2CPP') {
        return 'VALIDATE_OR_REPAIR_IL2CPP_ONLY'
    }
    if ($LoaderState -eq 'FOA_LOADER_MONO' -and $Runtime -eq 'IL2CPP') {
        return 'REQUIRE_CONFIRMED_MONO_TO_IL2CPP_MIGRATION'
    }
    if ($LoaderState -eq 'FOA_LOADER_IL2CPP' -and $Runtime -eq 'Mono') {
        return 'REQUIRE_CONFIRMED_IL2CPP_TO_MONO_MIGRATION'
    }
    if ($LoaderState -eq 'KNOWN_STOCK_BEPINEX5' -and $Runtime -eq 'Mono') {
        return 'REQUIRE_CONFIRMED_STOCK_BEPINEX5_ADOPTION'
    }
    if ($LoaderState -eq 'KNOWN_STOCK_BEPINEX6' -and $Runtime -eq 'IL2CPP') {
        return 'REQUIRE_CONFIRMED_STOCK_BEPINEX6_ADOPTION'
    }
    if ($LoaderState -eq 'PARTIAL_OR_CORRUPT') {
        return 'DIAGNOSE_AND_RECOVER_FROM_RECEIPT_OR_JOURNAL'
    }
    if ($LoaderState -eq 'MIXED_BACKENDS') {
        return 'REFUSE_ACTIVATION_REQUIRE_GUIDED_CLEANUP'
    }
    if ($LoaderState -eq 'CUSTOM_BEPINEX') {
        return 'REFUSE_BY_DEFAULT_EXPERT_WORKFLOW_ONLY'
    }

    'REFUSE_MUTATION'
}

$dataDirectories = @(Get-ChildItem -LiteralPath $root -Directory -Filter '*_Data' -ErrorAction SilentlyContinue)
$dataDirectoryPaths = @($dataDirectories | ForEach-Object { Get-DisplayPath $_.FullName })

$monoManagedEvidence = New-Object System.Collections.Generic.List[string]
foreach ($dataDirectory in $dataDirectories) {
    foreach ($marker in @('Assembly-CSharp.dll', 'Assembly-CSharp-firstpass.dll')) {
        $managedPath = Join-Path $dataDirectory.FullName (Join-Path 'Managed' $marker)
        if (Test-Path -LiteralPath $managedPath -PathType Leaf) {
            $monoManagedEvidence.Add((Get-DisplayPath $managedPath))
        }
    }
}

$metadataEvidence = New-Object System.Collections.Generic.List[string]
foreach ($dataDirectory in $dataDirectories) {
    $metadataPath = Join-Path $dataDirectory.FullName 'il2cpp_data\Metadata\global-metadata.dat'
    if (Test-Path -LiteralPath $metadataPath -PathType Leaf) {
        $metadataEvidence.Add((Get-DisplayPath $metadataPath))
    }
}

$hasGameAssembly = Test-RelativeLeaf 'GameAssembly.dll'
$hasMonoManagedEvidence = $monoManagedEvidence.Count -gt 0
$hasGlobalMetadata = $metadataEvidence.Count -gt 0

$runtime = 'Unknown'
if ($hasGameAssembly -and $hasGlobalMetadata -and -not $hasMonoManagedEvidence) {
    $runtime = 'IL2CPP'
} elseif (-not $hasGameAssembly -and -not $hasGlobalMetadata -and $hasMonoManagedEvidence) {
    $runtime = 'Mono'
} elseif (($hasGameAssembly -or $hasGlobalMetadata) -and $hasMonoManagedEvidence) {
    $runtime = 'Ambiguous'
    Add-Finding 'RT-003' 'runtime-detection' 'Error' 'Mono managed assembly evidence and IL2CPP native/metadata evidence are both present.' $root
} elseif ($hasGameAssembly -and -not $hasGlobalMetadata) {
    Add-Finding 'RT-002' 'runtime-detection' 'Warning' 'GameAssembly.dll is present without global-metadata.dat; IL2CPP runtime is not verified.' 'GameAssembly.dll'
} elseif ($hasGlobalMetadata -and -not $hasGameAssembly) {
    Add-Finding 'RT-002' 'runtime-detection' 'Warning' 'global-metadata.dat is present without GameAssembly.dll; IL2CPP runtime is not verified.' ($metadataEvidence[0])
} else {
    Add-Finding 'RT-001' 'runtime-detection' 'Warning' 'No Mono managed assembly marker or IL2CPP GameAssembly/global-metadata pair was found.' $root
}

$doorstopText = Read-OptionalText 'doorstop_config.ini'
$doorstopTarget = Get-DoorstopTargetAssembly $doorstopText
$hasWinHttp = Test-RelativeLeaf 'winhttp.dll'
$hasBepInExDirectory = Test-RelativeDirectory 'BepInEx'
$hasBepInExCoreDirectory = Test-RelativeDirectory 'BepInEx\core'

$v5RequiredMarkers = @(
    'BepInEx\core\BepInEx.dll',
    'BepInEx\core\BepInEx.Preloader.dll'
)
$v6RequiredMarkers = @(
    'BepInEx\core\BepInEx.Core.dll',
    'BepInEx\core\BepInEx.Preloader.Core.dll',
    'BepInEx\core\BepInEx.Unity.Common.dll',
    'BepInEx\core\BepInEx.Unity.IL2CPP.dll',
    'BepInEx\core\BepInEx.Unity.IL2CPP.dll.config',
    'BepInEx\core\Cpp2IL.Core.dll',
    'BepInEx\core\Il2CppInterop.Common.dll',
    'BepInEx\core\Il2CppInterop.Generator.dll',
    'BepInEx\core\Il2CppInterop.HarmonySupport.dll',
    'BepInEx\core\Il2CppInterop.Runtime.dll',
    'BepInEx\core\LibCpp2IL.dll',
    'BepInEx\core\dobby.dll',
    'dotnet\.version',
    'dotnet\coreclr.dll',
    'dotnet\hostpolicy.dll'
)
$v6OptionalMarkers = @()

$v5PresentMarkers = @($v5RequiredMarkers | Where-Object { Test-RelativeLeaf $_ })
$v6PresentMarkers = @($v6RequiredMarkers + $v6OptionalMarkers | Where-Object { Test-RelativeLeaf $_ })
$v6RequiredPresent = @($v6RequiredMarkers | Where-Object { Test-RelativeLeaf $_ })

$doorstopTargetsV5 = $false
$doorstopTargetsV6 = $false
if ($null -ne $doorstopTarget) {
    $doorstopTargetsV5 = $doorstopTarget -match '(?i)^BepInEx\\core\\BepInEx\.Preloader\.dll$'
    $doorstopTargetsV6 = $doorstopTarget -match '(?i)^BepInEx\\core\\BepInEx\.Unity\.IL2CPP\.dll$' -or
        $doorstopTarget -match '(?i)^BepInEx\\core\\BepInEx\.Preloader\.Core\.dll$'
}

$v5Complete = $v5PresentMarkers.Count -eq $v5RequiredMarkers.Count -and $hasWinHttp -and $doorstopTargetsV5
$v6Complete = $v6RequiredPresent.Count -eq $v6RequiredMarkers.Count -and $hasWinHttp -and $doorstopTargetsV6

$hasV5Any = $v5PresentMarkers.Count -gt 0 -or $doorstopTargetsV5
$hasV6Any = $v6PresentMarkers.Count -gt 0 -or $doorstopTargetsV6
$vortex = [FoALoader.Integration.VortexDeployment]::Inspect($root)
$pluginOnly = [FoALoader.Integration.VortexDeployment]::HasOnlyVortexPlugins($vortex)
$hasAnyLoaderSignal = $hasWinHttp -or ($hasBepInExDirectory -and -not $pluginOnly) -or $hasBepInExCoreDirectory -or
    $null -ne $doorstopTarget -or $hasV5Any -or $hasV6Any

$manifest = Read-JsonRecord 'FoALoader.manifest.json' 'foa-loader-manifest-v1' 'OWN-001'
$installedState = Read-JsonRecord 'FoALoader\state\FoALoader.installed-state.json' 'foa-loader-installed-state-v1' 'OWN-002'
$hasFoALoaderRecord = $manifest.present -or $installedState.present

$declaredBackend = $installedState.backend
if ($null -eq $declaredBackend) {
    $declaredBackend = $manifest.backend
}

$loaderState = 'UNKNOWN_LOADER'
if ($hasV5Any -and $hasV6Any) {
    $loaderState = 'MIXED_BACKENDS'
    Add-Finding 'LDR-004' 'loader-detection' 'Error' 'BepInEx 5/Mono and BepInEx 6/IL2CPP marker files are both present.' 'BepInEx'
} elseif ($hasFoALoaderRecord) {
    if (($manifest.present -and -not $manifest.valid) -or ($installedState.present -and -not $installedState.valid)) {
        $loaderState = 'PARTIAL_OR_CORRUPT'
    } elseif ($declaredBackend -eq 'Mono') {
        if ($v5Complete -and -not $hasV6Any) {
            $loaderState = 'FOA_LOADER_MONO'
        } else {
            $loaderState = 'PARTIAL_OR_CORRUPT'
            Add-Finding 'LDR-002' 'loader-detection' 'Error' 'FoA Loader records declare Mono, but the required BepInEx 5 marker set is incomplete.' 'FoALoader.manifest.json'
        }
    } elseif ($declaredBackend -eq 'IL2CPP') {
        if ($v6Complete -and -not $hasV5Any) {
            $loaderState = 'FOA_LOADER_IL2CPP'
        } else {
            $loaderState = 'PARTIAL_OR_CORRUPT'
            Add-Finding 'LDR-003' 'loader-detection' 'Error' 'FoA Loader records declare IL2CPP, but the required BepInEx 6 IL2CPP marker set is incomplete.' 'FoALoader.manifest.json'
        }
    } else {
        $loaderState = 'PARTIAL_OR_CORRUPT'
        Add-Finding 'LDR-001' 'loader-detection' 'Error' 'FoA Loader records are present, but no Mono or IL2CPP backend could be determined.' 'FoALoader.manifest.json'
    }
} elseif (-not $hasAnyLoaderSignal) {
    if ($runtime -eq 'Mono' -or $runtime -eq 'IL2CPP') {
        $loaderState = 'NO_LOADER'
    } else {
        $loaderState = 'UNKNOWN_LOADER'
    }
} elseif ($v5Complete -and -not $hasV6Any) {
    $loaderState = 'KNOWN_STOCK_BEPINEX5'
} elseif ($v6Complete -and -not $hasV5Any) {
    $loaderState = 'KNOWN_STOCK_BEPINEX6'
} elseif (($hasV5Any -or $hasV6Any) -and -not ($v5Complete -or $v6Complete)) {
    $loaderState = 'PARTIAL_OR_CORRUPT'
    Add-Finding 'LDR-005' 'loader-detection' 'Error' 'Recognized BepInEx marker files are present, but no complete supported marker set was found.' 'BepInEx'
} else {
    $loaderState = 'CUSTOM_BEPINEX'
    Add-Finding 'LDR-006' 'loader-detection' 'Warning' 'A loader-like BepInEx layout exists without FoA Loader records or a recognized stock marker set.' 'BepInEx'
}

$desiredBackendDefault = $null
if ($runtime -eq 'Mono') {
    $desiredBackendDefault = 'Mono'
} elseif ($runtime -eq 'IL2CPP') {
    $desiredBackendDefault = 'IL2CPP'
}

$result = [pscustomobject]@{
    schemaVersion = 'foa-loader-runtime-detector-v1'
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    gameRoot = $root
    vortex = $vortex
    runtime = $runtime
    loaderState = $loaderState
    declaredBackend = $declaredBackend
    desiredBackendDefault = $desiredBackendDefault
    defaultAction = Get-DefaultAction $loaderState $runtime
    signals = [pscustomobject]@{
        dataDirectories = $dataDirectoryPaths
        monoManagedEvidence = $monoManagedEvidence.ToArray()
        gameAssemblyPresent = $hasGameAssembly
        globalMetadataEvidence = $metadataEvidence.ToArray()
        winhttpPresent = $hasWinHttp
        doorstopConfigPresent = (Test-RelativeLeaf 'doorstop_config.ini')
        doorstopTargetAssembly = $doorstopTarget
        bepinexDirectoryPresent = $hasBepInExDirectory
        bepinexCoreDirectoryPresent = $hasBepInExCoreDirectory
        bepinex5RequiredMarkers = $v5RequiredMarkers
        bepinex5PresentMarkers = $v5PresentMarkers
        bepinex5Complete = $v5Complete
        bepinex6RequiredMarkers = $v6RequiredMarkers
        bepinex6PresentMarkers = $v6PresentMarkers
        bepinex6Complete = $v6Complete
        foaManifestPresent = $manifest.present
        foaManifestValid = $manifest.valid
        foaManifestBackend = $manifest.backend
        installedStatePresent = $installedState.present
        installedStateValid = $installedState.valid
        installedStateBackend = $installedState.backend
    }
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
} else {
    $result
}
