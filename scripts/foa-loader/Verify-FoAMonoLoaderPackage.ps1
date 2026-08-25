[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $PackageRoot,

    [switch] $AsJson,

    [switch] $AllowRuntimeFiles,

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

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Get-PeMachine {
    param([string] $Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x40) {
        return 'invalid'
    }

    $peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
    if ($peOffset -lt 0 -or ($peOffset + 6) -ge $bytes.Length) {
        return 'invalid'
    }

    $machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
    switch ($machine) {
        0x8664 { 'x64'; break }
        0x14c { 'x86'; break }
        default { ('0x{0:x}' -f $machine) }
    }
}

$root = (Resolve-Path -LiteralPath $PackageRoot).Path
$findings = New-Object System.Collections.Generic.List[object]

function Get-RelativePackagePath {
    param([string] $Path)

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $fullPath.Substring($root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

$requiredFiles = @(
    [pscustomobject]@{ Path = 'winhttp.dll'; Code = 'NAT-001'; Stage = 'native-proxy'; Message = 'Required native proxy file is missing.' },
    [pscustomobject]@{ Path = 'doorstop_config.ini'; Code = 'NAT-003'; Stage = 'doorstop-config'; Message = 'Doorstop configuration file is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.vortex.contract.json'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA installer/Vortex contract is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.Tools.exe'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA desktop repair/validation tool is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.Tools.dll'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA desktop repair/validation tool assembly is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.Tools.deps.json'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA desktop tool dependency manifest is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.Tools.runtimeconfig.json'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA desktop tool runtime configuration is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA full diagnostics script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA installer wrapper is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA plugin quarantine manager script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA support bundle script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA duplicate plugin resolver script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Test-FoAMonoLoaderDeployment.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA deployment health script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA log diagnostics script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA plugin inventory script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA signing readiness script is missing.' },
    [pscustomobject]@{ Path = 'FoALoader\scripts\Verify-FoAMonoLoaderPackage.ps1'; Code = 'PKG-001'; Stage = 'installer-contract'; Message = 'FoA package validator script is missing.' },
    [pscustomobject]@{ Path = '.doorstop_version'; Code = 'PKG-001'; Stage = 'package-layout'; Message = 'Required package file is missing.' },
    [pscustomobject]@{ Path = 'changelog.txt'; Code = 'PKG-001'; Stage = 'package-layout'; Message = 'Required package file is missing.' },
    [pscustomobject]@{ Path = 'FoALoader.security-notes.txt'; Code = 'PKG-001'; Stage = 'package-layout'; Message = 'Required package security notes are missing.' },
    [pscustomobject]@{ Path = 'FoALoader.upload-checklist.txt'; Code = 'PKG-001'; Stage = 'package-layout'; Message = 'Required upload checklist is missing.' },
    [pscustomobject]@{ Path = 'README_FIRST_EXTRACT_ALL.txt'; Code = 'PKG-001'; Stage = 'package-layout'; Message = 'Required desktop launch layout readme is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\BepInEx.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx core file is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\BepInEx.Preloader.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx preloader file is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\0Harmony.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx core dependency is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\Mono.Cecil.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx core dependency is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\MonoMod.RuntimeDetour.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx core dependency is missing.' },
    [pscustomobject]@{ Path = 'BepInEx\core\MonoMod.Utils.dll'; Code = 'BEP-001'; Stage = 'preloader-core'; Message = 'Required BepInEx core dependency is missing.' }
)

$deploymentOptionalFiles = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
foreach ($relativePath in @(
    'changelog.txt',
    'FoALoader.security-notes.txt',
    'FoALoader.upload-checklist.txt',
    'README_FIRST_EXTRACT_ALL.txt'
)) {
    $null = $deploymentOptionalFiles.Add($relativePath.Replace('\', '/'))
}

function Test-IsDeploymentOptionalFile {
    param([string] $RelativePath)

    if (-not $AllowRuntimeFiles) {
        return $false
    }

    $normalizedPath = $RelativePath.Replace('\', '/')
    $deploymentOptionalFiles.Contains($normalizedPath)
}

foreach ($requiredFile in $requiredFiles) {
    $relativePath = $requiredFile.Path
    $path = Join-Path $root $relativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        if (Test-IsDeploymentOptionalFile $relativePath) {
            continue
        }

        $findings.Add((New-Finding $requiredFile.Code $requiredFile.Stage 'Error' $requiredFile.Message $relativePath))
    }
}

$requiredDirectories = @(
    'BepInEx\core',
    'BepInEx\plugins',
    'BepInEx\patchers',
    'FoALoader\scripts'
)

foreach ($relativePath in $requiredDirectories) {
    $path = Join-Path $root $relativePath
    if (-not (Test-Path -LiteralPath $path -PathType Container)) {
        $findings.Add((New-Finding 'PKG-001' 'package-layout' 'Error' 'Required FoA Mono Loader directory is missing.' $relativePath))
    }
}

$looseDesktopAssetsPath = Join-Path $root 'FoALoader.Tools.assets'
if (Test-Path -LiteralPath $looseDesktopAssetsPath -PathType Container) {
    $findings.Add((New-Finding 'PKG-001' 'package-layout' 'Error' 'FoALoader.Tools UI assets must be embedded in the desktop tool assembly, not shipped as loose package-root files.' 'FoALoader.Tools.assets'))
}

$looseRootScripts = @(
    'Invoke-FoAMonoLoaderDiagnostics.ps1',
    'Invoke-FoAMonoLoaderInstaller.ps1',
    'Manage-FoAMonoLoaderPluginQuarantine.ps1',
    'New-FoAMonoLoaderSupportBundle.ps1',
    'Resolve-FoAMonoLoaderDuplicatePlugins.ps1',
    'Test-FoAMonoLoaderDeployment.ps1',
    'Test-FoAMonoLoaderLogDiagnostics.ps1',
    'Test-FoAMonoLoaderPlugins.ps1',
    'Verify-FoAMonoLoaderPackage.ps1'
)
foreach ($scriptName in $looseRootScripts) {
    if (Test-Path -LiteralPath (Join-Path $root $scriptName) -PathType Leaf) {
        $findings.Add((New-Finding 'PKG-001' 'package-layout' 'Error' 'FoA helper scripts must be packaged under FoALoader\scripts, not loose in the package root.' $scriptName))
    }
}

$v6Markers = @(
    'BepInEx\core\BepInEx.Core.dll',
    'BepInEx\core\BepInEx.Unity.Mono.dll',
    'BepInEx\core\BepInEx.Unity.Mono.Preloader.dll'
)

foreach ($relativePath in $v6Markers) {
    $path = Join-Path $root $relativePath
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $findings.Add((New-Finding 'PKG-002' 'package-layout' 'Error' 'BepInEx 6 marker file exists in a v5 FoA Mono Loader package.' $relativePath))
    }
}

$configPath = Join-Path $root 'doorstop_config.ini'
if (Test-Path -LiteralPath $configPath -PathType Leaf) {
    $config = Get-Content -LiteralPath $configPath -Raw
    if ($config -notmatch '(?im)^\s*enabled\s*=\s*true\s*$') {
        $findings.Add((New-Finding 'NAT-003' 'doorstop-config' 'Error' 'Doorstop is not enabled.' 'doorstop_config.ini'))
    }
    if ($config -notmatch '(?im)^\s*target_assembly\s*=\s*BepInEx\\core\\BepInEx\.Preloader\.dll\s*$') {
        $findings.Add((New-Finding 'NAT-003' 'doorstop-config' 'Error' 'Doorstop target_assembly is not the v5 Mono preloader.' 'doorstop_config.ini'))
    }
    if ($config -notmatch '(?im)^\s*redirect_output_log\s*=\s*true\s*$') {
        $findings.Add((New-Finding 'NAT-003' 'doorstop-config' 'Error' 'Doorstop output_log redirection is not enabled.' 'doorstop_config.ini'))
    }
    if ($config -notmatch '(?im)^\s*ignore_disable_switch\s*=\s*true\s*$') {
        $findings.Add((New-Finding 'NAT-003' 'doorstop-config' 'Error' 'Doorstop does not ignore inherited DOORSTOP_DISABLE; Steam/relaunch chains can silently disable the loader.' 'doorstop_config.ini'))
    }
    if ($config -notmatch '(?im)^\s*dll_search_path_override\s*=\s*BepInEx\\core\s*$') {
        $findings.Add((New-Finding 'NAT-003' 'doorstop-config' 'Error' 'Doorstop Mono DLL search path does not include BepInEx core.' 'doorstop_config.ini'))
    }
}

$winhttpPath = Join-Path $root 'winhttp.dll'
if (Test-Path -LiteralPath $winhttpPath -PathType Leaf) {
    $machine = Get-PeMachine $winhttpPath
    if ($machine -ne 'x64') {
        $findings.Add((New-Finding 'NAT-001' 'native-proxy' 'Error' "winhttp.dll is not x64. Detected machine: $machine." 'winhttp.dll'))
    }
}

$manifestPath = Join-Path $root 'FoALoader.manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'FoALoader.manifest.json is missing.' 'FoALoader.manifest.json'))
} else {
    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    } catch {
        $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "FoALoader.manifest.json is not valid JSON: $($_.Exception.Message)" 'FoALoader.manifest.json'))
        $manifest = $null
    }

    if ($null -ne $manifest) {
        if ($manifest.schemaVersion -ne 'foa-loader-manifest-v1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest schemaVersion is not foa-loader-manifest-v1.' 'FoALoader.manifest.json'))
        }
        if ($manifest.package -ne 'FoA Mono Loader') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest package identity is not FoA Mono Loader.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.BepInEx -ne '5.4.23.5') {
            $findings.Add((New-Finding 'PKG-002' 'manifest' 'Error' "Manifest BepInEx component version is '$($manifest.components.BepInEx)', expected 5.4.23.5." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.UnityDoorstop -ne '4.5.0') {
            $findings.Add((New-Finding 'PKG-002' 'manifest' 'Error' "Manifest UnityDoorstop component version is '$($manifest.components.UnityDoorstop)', expected 4.5.0." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.UnityDoorstopWindowsFlavor -ne 'verbose') {
            $findings.Add((New-Finding 'PKG-002' 'manifest' 'Error' "Manifest UnityDoorstopWindowsFlavor is '$($manifest.components.UnityDoorstopWindowsFlavor)', expected verbose." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.ignoreDisableSwitch -ne $true) {
            $findings.Add((New-Finding 'NAT-003' 'manifest' 'Error' 'Manifest does not attest ignoreDisableSwitch=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.monoDllSearchPathOverride -ne 'BepInEx\core') {
            $findings.Add((New-Finding 'NAT-003' 'manifest' 'Error' "Manifest monoDllSearchPathOverride is '$($manifest.components.monoDllSearchPathOverride)', expected BepInEx\core." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.organizedLogRoot -ne 'FoALoader\logs') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest organizedLogRoot is '$($manifest.components.organizedLogRoot)', expected FoALoader\logs." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.installerLog -ne 'FoALoader\logs\installer\FoALoader.installer.log') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest installerLog is '$($manifest.components.installerLog)', expected FoALoader\logs\installer\FoALoader.installer.log." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.reportRoot -ne 'FoALoader\reports') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest reportRoot is '$($manifest.components.reportRoot)', expected FoALoader\reports." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginInventoryReportRoot -ne 'FoALoader\reports\plugin-inventory') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginInventoryReportRoot is '$($manifest.components.pluginInventoryReportRoot)', expected FoALoader\reports\plugin-inventory." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.logDiagnosticsReportRoot -ne 'FoALoader\reports\log-diagnostics') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest logDiagnosticsReportRoot is '$($manifest.components.logDiagnosticsReportRoot)', expected FoALoader\reports\log-diagnostics." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.diagnosticsReportRoot -ne 'FoALoader\reports\diagnostics') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest diagnosticsReportRoot is '$($manifest.components.diagnosticsReportRoot)', expected FoALoader\reports\diagnostics." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.diagnosticsSummary -ne 'FoALoaderDiagnostics_latest.txt') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest diagnosticsSummary is '$($manifest.components.diagnosticsSummary)', expected FoALoaderDiagnostics_latest.txt." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.diagnosticsSummaryPath -ne 'FoALoader\reports\diagnostics\FoALoaderDiagnostics_latest.txt') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest diagnosticsSummaryPath is '$($manifest.components.diagnosticsSummaryPath)', expected FoALoader\reports\diagnostics\FoALoaderDiagnostics_latest.txt." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.supportBundleRoot -ne 'FoALoader\support-bundles') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest supportBundleRoot is '$($manifest.components.supportBundleRoot)', expected FoALoader\support-bundles." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.supportBundleReportCollection -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest supportBundleReportCollection=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopReportViewer -ne 'health dashboard, full-size report pages, command output, diagnostics summary, plugin inventory, duplicate resolver, quarantine manager, log diagnostics, package health') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopReportViewer is '$($manifest.components.desktopReportViewer)', expected health dashboard, full-size report pages, command output, diagnostics summary, plugin inventory, duplicate resolver, quarantine manager, log diagnostics, package health." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopEmbeddedReportStrip -ne $false) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopEmbeddedReportStrip=false.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopReportPageLauncher -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopReportPageLauncher=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopReportPageNavigationRegressionGate -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopReportPageNavigationRegressionGate=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopLatestGateEvidenceShortcut -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopLatestGateEvidenceShortcut=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopHealthDashboard -ne 'loader, package, plugins, logs') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopHealthDashboard is '$($manifest.components.desktopHealthDashboard)', expected loader, package, plugins, logs." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopCopySupportBundlePath -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopCopySupportBundlePath=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopScreenshotRegressionGate -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopScreenshotRegressionGate=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopToolPackaging -ne 'framework-dependent-multi-file') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopToolPackaging is '$($manifest.components.desktopToolPackaging)', expected framework-dependent-multi-file." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopToolRuntime -ne 'Microsoft.WindowsDesktop.App 8') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopToolRuntime is '$($manifest.components.desktopToolRuntime)', expected Microsoft.WindowsDesktop.App 8." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.scannerFriendlyPackaging -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest scannerFriendlyPackaging=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopPaintCrashRegressionGate -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest desktopPaintCrashRegressionGate=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopToolSigningState -ne 'unsigned-dev-build') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopToolSigningState is '$($manifest.components.desktopToolSigningState)', expected unsigned-dev-build." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.signingReadiness -ne 'FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest signingReadiness is '$($manifest.components.signingReadiness)', expected FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.uploadChecklist -ne 'FoALoader.upload-checklist.txt') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest uploadChecklist is '$($manifest.components.uploadChecklist)', expected FoALoader.upload-checklist.txt." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopLaunchReadme -ne 'README_FIRST_EXTRACT_ALL.txt') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopLaunchReadme is '$($manifest.components.desktopLaunchReadme)', expected README_FIRST_EXTRACT_ALL.txt." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.desktopCrashLog -ne 'FoALoader\logs\tools\FoALoader.Tools.crash.log') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest desktopCrashLog is '$($manifest.components.desktopCrashLog)', expected FoALoader\logs\tools\FoALoader.Tools.crash.log." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.startupSelfRepair -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest startupSelfRepair=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.reportQuarantineRoot -ne 'FoALoader\reports\quarantine') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest reportQuarantineRoot is '$($manifest.components.reportQuarantineRoot)', expected FoALoader\reports\quarantine." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.runGameLoaderCheck -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest runGameLoaderCheck=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.cleanDiagnosticState -ne 'CleanDiagnostics') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest cleanDiagnosticState is '$($manifest.components.cleanDiagnosticState)', expected CleanDiagnostics." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.diagnosticArchiveRoot -ne 'FoALoader\archives\diagnostics') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest diagnosticArchiveRoot is '$($manifest.components.diagnosticArchiveRoot)', expected FoALoader\archives\diagnostics." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginCompatibilitySummary -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest pluginCompatibilitySummary=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.duplicateResolverReportRoot -ne 'FoALoader\reports\duplicate-resolver') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest duplicateResolverReportRoot is '$($manifest.components.duplicateResolverReportRoot)', expected FoALoader\reports\duplicate-resolver." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginDuplicateResolver -ne 'FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginDuplicateResolver is '$($manifest.components.pluginDuplicateResolver)', expected FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginQuarantineManager -ne 'FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginQuarantineManager is '$($manifest.components.pluginQuarantineManager)', expected FoALoader\scripts\Manage-FoAMonoLoaderPluginQuarantine.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginQuarantineManagerReportRoot -ne 'FoALoader\reports\quarantine-manager') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginQuarantineManagerReportRoot is '$($manifest.components.pluginQuarantineManagerReportRoot)', expected FoALoader\reports\quarantine-manager." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginQuarantineRoot -ne 'FoALoader\quarantine\plugins') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginQuarantineRoot is '$($manifest.components.pluginQuarantineRoot)', expected FoALoader\quarantine\plugins." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.duplicateResolutionEvidenceExport -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest duplicateResolutionEvidenceExport=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.signingReadinessTab -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest signingReadinessTab=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.toolScriptRoot -ne 'FoALoader\scripts') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest toolScriptRoot is '$($manifest.components.toolScriptRoot)', expected FoALoader\scripts." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.pluginInventory -ne 'FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest pluginInventory is '$($manifest.components.pluginInventory)', expected FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.logDiagnostics -ne 'FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest logDiagnostics is '$($manifest.components.logDiagnostics)', expected FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.logDiagnosticRules -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest logDiagnosticRules=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.supportBundle -ne 'FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest supportBundle is '$($manifest.components.supportBundle)', expected FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.diagnostics -ne 'FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest diagnostics is '$($manifest.components.diagnostics)', expected FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.transactionalInstaller -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest transactionalInstaller=true.' 'FoALoader.manifest.json'))
        }
        if ($manifest.components.installedState -ne 'FoALoader\state\FoALoader.installed-state.json') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest installedState is '$($manifest.components.installedState)', expected FoALoader\state\FoALoader.installed-state.json." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.lastTransaction -ne 'FoALoader\state\FoALoader.last-transaction.json') {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest lastTransaction is '$($manifest.components.lastTransaction)', expected FoALoader\state\FoALoader.last-transaction.json." 'FoALoader.manifest.json'))
        }
        if ($manifest.components.safeUninstall -ne $true) {
            $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest does not attest safeUninstall=true.' 'FoALoader.manifest.json'))
        }

        $attestedDirectories = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in @($manifest.directories)) {
            if ([string]::IsNullOrWhiteSpace($entry.path)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest directory entry is missing path.' 'FoALoader.manifest.json'))
                continue
            }

            $entryRelativePath = ([string] $entry.path).Replace('\', '/').TrimEnd('/')
            if (-not $attestedDirectories.Add($entryRelativePath)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest directory entry is duplicated.' $entryRelativePath))
            }

            $entryPath = Join-Path $root $entryRelativePath
            if (-not (Test-Path -LiteralPath $entryPath -PathType Container)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest directory entry is missing from disk.' $entryRelativePath))
            }
        }

        foreach ($relativePath in $requiredDirectories) {
            $requiredRelativePath = $relativePath.Replace('\', '/').TrimEnd('/')
            if (-not $attestedDirectories.Contains($requiredRelativePath)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Required directory is not attested by FoALoader.manifest.json.' $requiredRelativePath))
            }
        }

        $attestedPaths = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        foreach ($entry in @($manifest.files)) {
            if ([string]::IsNullOrWhiteSpace($entry.path) -or [string]::IsNullOrWhiteSpace($entry.sha256)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest file entry is missing path or sha256.' 'FoALoader.manifest.json'))
                continue
            }

            $entryRelativePath = ([string] $entry.path).Replace('\', '/')
            if (-not $attestedPaths.Add($entryRelativePath)) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest file entry is duplicated.' $entryRelativePath))
            }

            $entryPath = Join-Path $root $entryRelativePath
            if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
                if (Test-IsDeploymentOptionalFile $entryRelativePath) {
                    continue
                }

                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Manifest file entry is missing from disk.' $entryRelativePath))
                continue
            }

            $actualHash = Get-Sha256 $entryPath
            if ($actualHash -ne $entry.sha256) {
                $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' "Manifest hash mismatch. Expected $($entry.sha256), found $actualHash." $entryRelativePath))
            }
        }

        if (-not $AllowRuntimeFiles) {
            $actualPackageFiles = Get-ChildItem -LiteralPath $root -Recurse -File |
                Where-Object { $_.FullName -ne $manifestPath }

            foreach ($file in @($actualPackageFiles)) {
                $relativePath = Get-RelativePackagePath $file.FullName
                if (-not $attestedPaths.Contains($relativePath)) {
                    $findings.Add((New-Finding 'PKG-001' 'manifest' 'Error' 'Package file is not attested by FoALoader.manifest.json.' $relativePath))
                }
            }
        }
    }
}

foreach ($file in @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue)) {
    try {
        $stream = Get-Item -LiteralPath $file.FullName -Stream Zone.Identifier -ErrorAction SilentlyContinue
        if ($null -ne $stream) {
            $relative = Get-RelativePackagePath $stream.FileName
            $findings.Add((New-Finding 'PKG-001' 'package-zone' 'Warning' 'Zone.Identifier alternate data stream is present; unblock before launch.' $relative))
        }
    } catch {
        if (-not $AllowRuntimeFiles) {
            $relative = Get-RelativePackagePath $file.FullName
            $findings.Add((New-Finding 'PKG-001' 'package-zone' 'Warning' "Zone.Identifier stream could not be inspected: $($_.Exception.Message)" $relative))
        }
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
    packageRoot = $root
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader package validation failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
