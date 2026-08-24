[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

    [string] $OutputRoot,

    [switch] $WriteReport,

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

function Get-Sha256 {
    param([string] $Path)
    "sha256:$((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant())"
}

function Test-ZoneIdentifier {
    param([string] $Path)

    try {
        return $null -ne (Get-Item -LiteralPath $Path -Stream Zone.Identifier -ErrorAction SilentlyContinue)
    } catch {
        return $false
    }
}

$root = (Resolve-Path -LiteralPath $DeploymentRoot).Path
$reportRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) { Join-Path $root 'FoALoader\reports\plugin-inventory' } else { $OutputRoot }
$jsonReportPath = $null
$csvReportPath = $null

function New-DirectorySafe {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-RelativeDeploymentPath {
    param([string] $Path)

    $fullPath = (Resolve-Path -LiteralPath $Path).Path
    $fullPath.Substring($root.Length).TrimStart([char[]] @('\', '/')).Replace('\', '/')
}

function Get-AvailableAssemblyMap {
    param([string] $Root)

    $map = @{}
    $candidateRoots = New-Object System.Collections.Generic.List[string]

    foreach ($relativePath in @('BepInEx\core', 'BepInEx\plugins')) {
        $candidate = Join-Path $Root $relativePath
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            $candidateRoots.Add($candidate)
        }
    }

    $dataManagedRoots = @(Get-ChildItem -LiteralPath $Root -Directory -Filter '*_Data' -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName 'Managed' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Container })

    foreach ($managedRoot in $dataManagedRoots) {
        $candidateRoots.Add($managedRoot)
    }

    foreach ($candidateRoot in @($candidateRoots)) {
        foreach ($dll in @(Get-ChildItem -LiteralPath $candidateRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue)) {
            try {
                $name = [System.Reflection.AssemblyName]::GetAssemblyName($dll.FullName)
                if (-not $map.ContainsKey($name.Name)) {
                    $map[$name.Name] = $dll.FullName
                }
            } catch {
                continue
            }
        }
    }

    $map
}

function Test-IgnoredReference {
    param([string] $Name)

    return $Name -match '^(mscorlib|netstandard|System|System\..+|Microsoft\..+|WindowsBase|PresentationCore|PresentationFramework|UnityEngine|UnityEngine\..+|UnityEditor|UnityEditor\..+)$'
}

function Initialize-MonoCecil {
    param([string] $Root)

    if ($null -ne [Type]::GetType('Mono.Cecil.AssemblyDefinition, Mono.Cecil', $false)) {
        return $true
    }

    $candidatePaths = @(
        (Join-Path $Root 'BepInEx\core\Mono.Cecil.dll'),
        (Join-Path $PSScriptRoot '..\..\bin\Mono.Cecil.dll')
    )

    foreach ($candidatePath in $candidatePaths) {
        $fullPath = [System.IO.Path]::GetFullPath($candidatePath)
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
            continue
        }

        try {
            Add-Type -LiteralPath $fullPath
            return $true
        } catch {
            continue
        }
    }

    return $false
}

function Get-CecilTypeDefinitions {
    param([object[]] $Types)

    foreach ($type in @($Types)) {
        $type
        foreach ($nestedType in @($type.NestedTypes)) {
            Get-CecilTypeDefinitions -Types @($nestedType)
        }
    }
}

function Read-PluginMetadataWithCecil {
    param(
        [System.IO.FileInfo] $File,
        [hashtable] $AvailableAssemblies,
        [System.Collections.IDictionary] $Metadata
    )

    $definition = $null
    try {
        $definition = [Mono.Cecil.AssemblyDefinition]::ReadAssembly($File.FullName)
        $Metadata['managedAssembly'] = $true
        $Metadata['assemblyName'] = $definition.Name.Name
        $Metadata['assemblyVersion'] = $definition.Name.Version.ToString()
        $Metadata['references'] = @($definition.MainModule.AssemblyReferences | ForEach-Object { $_.Name } | Sort-Object -Unique)

        foreach ($reference in @($definition.MainModule.AssemblyReferences)) {
            if ((Test-IgnoredReference $reference.Name) -or $AvailableAssemblies.ContainsKey($reference.Name)) {
                continue
            }

            $Metadata['missingReferences'] += $reference.Name
        }

        foreach ($type in @(Get-CecilTypeDefinitions -Types @($definition.MainModule.Types))) {
            foreach ($attribute in @($type.CustomAttributes)) {
                if ($attribute.AttributeType.FullName -ne 'BepInEx.BepInPlugin') {
                    continue
                }

                if ($attribute.ConstructorArguments.Count -ge 1) {
                    $guid = [string] $attribute.ConstructorArguments[0].Value
                    if (-not [string]::IsNullOrWhiteSpace($guid)) {
                        $Metadata['pluginGuids'] += $guid
                    }
                }
            }
        }

        return $true
    } catch {
        $Metadata['metadataError'] = "Could not inspect assembly metadata with Mono.Cecil: $($_.Exception.Message)"
        return $false
    } finally {
        if ($null -ne $definition) {
            $definition.Dispose()
        }
    }
}

function Read-PluginMetadataWithReflection {
    param(
        [System.IO.FileInfo] $File,
        [hashtable] $AvailableAssemblies,
        [System.Collections.IDictionary] $Metadata
    )

    try {
        $assembly = [System.Reflection.Assembly]::ReflectionOnlyLoadFrom($File.FullName)
        $Metadata['references'] = @($assembly.GetReferencedAssemblies() | ForEach-Object { $_.Name })
        foreach ($reference in @($assembly.GetReferencedAssemblies())) {
            if ((Test-IgnoredReference $reference.Name) -or $AvailableAssemblies.ContainsKey($reference.Name)) {
                continue
            }

            $Metadata['missingReferences'] += $reference.Name
        }

        foreach ($type in @($assembly.GetTypes())) {
            $pluginAttributes = @([System.Reflection.CustomAttributeData]::GetCustomAttributes($type) |
                Where-Object { $_.AttributeType.FullName -eq 'BepInEx.BepInPlugin' })
            foreach ($attribute in $pluginAttributes) {
                if ($attribute.ConstructorArguments.Count -ge 1) {
                    $guid = [string] $attribute.ConstructorArguments[0].Value
                    if (-not [string]::IsNullOrWhiteSpace($guid)) {
                        $Metadata['pluginGuids'] += $guid
                    }
                }
            }
        }
    } catch {
        $Metadata['metadataError'] = "Could not inspect assembly metadata with reflection fallback: $($_.Exception.Message)"
    }
}

function Get-PluginMetadata {
    param(
        [System.IO.FileInfo] $File,
        [hashtable] $AvailableAssemblies,
        [bool] $CecilAvailable
    )

    $relativePath = Get-RelativeDeploymentPath $File.FullName
    $metadata = [ordered]@{
        path = $relativePath
        fileName = $File.Name
        sizeBytes = $File.Length
        lastWriteTimeUtc = $File.LastWriteTimeUtc.ToString('o')
        sha256 = Get-Sha256 $File.FullName
        zoneIdentifierBlocked = Test-ZoneIdentifier $File.FullName
        managedAssembly = $false
        assemblyName = $null
        assemblyVersion = $null
        pluginGuids = @()
        references = @()
        missingReferences = @()
        metadataReader = if ($CecilAvailable) { 'Mono.Cecil' } else { 'ReflectionOnly' }
        metadataError = $null
    }

    try {
        $assemblyName = [System.Reflection.AssemblyName]::GetAssemblyName($File.FullName)
        $metadata.managedAssembly = $true
        $metadata.assemblyName = $assemblyName.Name
        $metadata.assemblyVersion = $assemblyName.Version.ToString()
    } catch {
        $metadata.metadataError = $_.Exception.Message
        return [pscustomobject] $metadata
    }

    if ($CecilAvailable) {
        [void] (Read-PluginMetadataWithCecil -File $File -AvailableAssemblies $AvailableAssemblies -Metadata $metadata)
    } else {
        Read-PluginMetadataWithReflection -File $File -AvailableAssemblies $AvailableAssemblies -Metadata $metadata
    }

    [pscustomobject] $metadata
}

function Convert-PluginsToCsv {
    param([object[]] $PluginRows)

    $rows = @($PluginRows | ForEach-Object {
        [pscustomobject]@{
            path = $_.path
            fileName = $_.fileName
            sizeBytes = $_.sizeBytes
            lastWriteTimeUtc = $_.lastWriteTimeUtc
            sha256 = $_.sha256
            zoneIdentifierBlocked = $_.zoneIdentifierBlocked
            managedAssembly = $_.managedAssembly
            assemblyName = $_.assemblyName
            assemblyVersion = $_.assemblyVersion
            pluginGuids = (@($_.pluginGuids) -join ';')
            references = (@($_.references) -join ';')
            missingReferences = (@($_.missingReferences) -join ';')
            metadataReader = $_.metadataReader
            metadataError = $_.metadataError
        }
    })

    if ($rows.Count -eq 0) {
        return @('"path","fileName","sizeBytes","lastWriteTimeUtc","sha256","zoneIdentifierBlocked","managedAssembly","assemblyName","assemblyVersion","pluginGuids","references","missingReferences","metadataReader","metadataError"')
    }

    @($rows | ConvertTo-Csv -NoTypeInformation)
}

function Get-PluginCompatibilitySummary {
    param([object[]] $PluginRows)

    $rows = @($PluginRows)
    $missingDependency = @($rows |
        Where-Object { @($_.missingReferences).Count -gt 0 } |
        ForEach-Object {
            [pscustomobject]@{
                path = $_.path
                missingReferences = @($_.missingReferences)
            }
        })

    $duplicateGuidRows = @()
    foreach ($plugin in $rows) {
        foreach ($guid in @($plugin.pluginGuids)) {
            if (-not [string]::IsNullOrWhiteSpace($guid)) {
                $duplicateGuidRows += [pscustomobject]@{
                    pluginId = $guid
                    path = $plugin.path
                }
            }
        }
    }

    $duplicatePluginId = @($duplicateGuidRows |
        Group-Object pluginId |
        Where-Object { $_.Count -gt 1 } |
        ForEach-Object {
            [pscustomobject]@{
                pluginId = $_.Name
                paths = @($_.Group | ForEach-Object { $_.path })
            }
        })

    $duplicateAssemblyName = @($rows |
        Where-Object { $_.managedAssembly -and -not [string]::IsNullOrWhiteSpace($_.assemblyName) } |
        Group-Object assemblyName |
        Where-Object { $_.Count -gt 1 } |
        ForEach-Object {
            [pscustomobject]@{
                assemblyName = $_.Name
                paths = @($_.Group | ForEach-Object { $_.path })
            }
        })

    $blockedFile = @($rows |
        Where-Object { $_.zoneIdentifierBlocked } |
        ForEach-Object {
            [pscustomobject]@{
                path = $_.path
                sha256 = $_.sha256
            }
        })

    $metadataReadFailure = @($rows |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_.metadataError) } |
        ForEach-Object {
            [pscustomobject]@{
                path = $_.path
                managedAssembly = $_.managedAssembly
                metadataError = $_.metadataError
            }
        })

    $riskRows = @($rows | ForEach-Object {
        $score = 0
        $reasons = New-Object System.Collections.Generic.List[string]

        if (@($_.missingReferences).Count -gt 0) {
            $score += 5
            $reasons.Add("missing dependency: $(@($_.missingReferences) -join ', ')")
        }
        if ($_.zoneIdentifierBlocked) {
            $score += 4
            $reasons.Add('blocked file: Zone.Identifier present')
        }
        if (-not [string]::IsNullOrWhiteSpace($_.metadataError)) {
            $score += 2
            $reasons.Add("metadata read failure: $($_.metadataError)")
        }
        if (-not $_.managedAssembly) {
            $score += 1
            $reasons.Add('not a managed .NET assembly')
        }

        foreach ($duplicate in $duplicatePluginId) {
            if (@($duplicate.paths) -contains $_.path) {
                $score += 4
                $reasons.Add("duplicate plugin ID: $($duplicate.pluginId)")
            }
        }
        foreach ($duplicate in $duplicateAssemblyName) {
            if (@($duplicate.paths) -contains $_.path) {
                $score += 2
                $reasons.Add("duplicate assembly name: $($duplicate.assemblyName)")
            }
        }

        if ($score -gt 0) {
            [pscustomobject]@{
                path = $_.path
                score = $score
                reasons = $reasons.ToArray()
            }
        }
    } | Sort-Object -Property @{ Expression = 'score'; Descending = $true }, path | Select-Object -First 10)

    [pscustomobject]@{
        missingDependency = [pscustomobject]@{
            count = @($missingDependency).Count
            plugins = @($missingDependency)
        }
        duplicatePluginId = [pscustomobject]@{
            count = @($duplicatePluginId).Count
            groups = @($duplicatePluginId)
        }
        blockedFile = [pscustomobject]@{
            count = @($blockedFile).Count
            plugins = @($blockedFile)
        }
        metadataReadFailure = [pscustomobject]@{
            count = @($metadataReadFailure).Count
            plugins = @($metadataReadFailure)
        }
        duplicateAssemblyName = [pscustomobject]@{
            count = @($duplicateAssemblyName).Count
            groups = @($duplicateAssemblyName)
        }
        topRiskyPlugins = @($riskRows)
    }
}

$findings = New-Object System.Collections.Generic.List[object]
$pluginRoot = Join-Path $root 'BepInEx\plugins'
$plugins = @()

if (-not (Test-Path -LiteralPath $pluginRoot -PathType Container)) {
    $findings.Add((New-Finding 'PLG-001' 'plugin-inventory' 'Warning' 'BepInEx plugin directory does not exist.' 'BepInEx/plugins'))
} else {
    $availableAssemblies = Get-AvailableAssemblyMap $root
    $cecilAvailable = Initialize-MonoCecil -Root $root
    $pluginFiles = @(Get-ChildItem -LiteralPath $pluginRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue |
        Sort-Object FullName)

    foreach ($file in $pluginFiles) {
        $plugin = Get-PluginMetadata -File $file -AvailableAssemblies $availableAssemblies -CecilAvailable $cecilAvailable
        $plugins += $plugin

        if ($plugin.zoneIdentifierBlocked) {
            $findings.Add((New-Finding 'PKG-001' 'package-zone' 'Warning' 'Plugin DLL has a Zone.Identifier stream; unblock it before launch.' $plugin.path))
        }

        if (-not $plugin.managedAssembly) {
            $findings.Add((New-Finding 'PLG-001' 'plugin-metadata' 'Warning' "DLL is not a managed .NET assembly: $($plugin.metadataError)" $plugin.path))
        } elseif ($plugin.metadataError) {
            $findings.Add((New-Finding 'PLG-001' 'plugin-metadata' 'Warning' $plugin.metadataError $plugin.path))
        }

        if (@($plugin.missingReferences).Count -gt 0) {
            $findings.Add((New-Finding 'PLG-002' 'plugin-dependencies' 'Error' "Missing referenced assemblies: $(@($plugin.missingReferences) -join ', ')" $plugin.path))
        }
    }

    foreach ($group in @($plugins | Where-Object { $_.managedAssembly -and -not [string]::IsNullOrWhiteSpace($_.assemblyName) } | Group-Object assemblyName | Where-Object { $_.Count -gt 1 })) {
        $paths = @($group.Group | ForEach-Object { $_.path }) -join ', '
        $findings.Add((New-Finding 'PLG-002' 'plugin-duplicates' 'Warning' "Duplicate assembly name '$($group.Name)' appears in multiple plugin DLLs: $paths" 'BepInEx/plugins'))
    }

    $guidRows = @()
    foreach ($plugin in @($plugins)) {
        foreach ($guid in @($plugin.pluginGuids)) {
            $guidRows += [pscustomobject]@{
                guid = $guid
                path = $plugin.path
            }
        }
    }

    foreach ($group in @($guidRows | Group-Object guid | Where-Object { $_.Count -gt 1 })) {
        $paths = @($group.Group | ForEach-Object { $_.path }) -join ', '
        $findings.Add((New-Finding 'PLG-002' 'plugin-duplicates' 'Warning' "Duplicate BepInPlugin GUID '$($group.Name)' appears in multiple plugin DLLs: $paths" 'BepInEx/plugins'))
    }
}

$hasErrors = @($findings | Where-Object { $_.severity -eq 'Error' }).Count -gt 0
$hasWarnings = @($findings | Where-Object { $_.severity -eq 'Warning' }).Count -gt 0

$status = 'PASS'
$pluginState = 'HEALTHY'
if ($hasErrors) {
    $status = 'FAIL'
    $pluginState = 'BROKEN'
} elseif ($hasWarnings) {
    $status = 'WARN'
    $pluginState = 'WARNING'
}

$result = [pscustomobject]@{
    status = $status
    pluginState = $pluginState
    deploymentRoot = $root
    pluginRoot = $pluginRoot
    reportRoot = if ($WriteReport) { $reportRoot } else { $null }
    jsonReportPath = $null
    csvReportPath = $null
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    pluginCount = @($plugins).Count
    plugins = @($plugins)
    compatibilitySummary = Get-PluginCompatibilitySummary -PluginRows @($plugins)
    findings = $findings.ToArray()
}

if ($WriteReport) {
    New-DirectorySafe $reportRoot
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $jsonReportPath = Join-Path $reportRoot "FoALoaderPluginInventory_$stamp.json"
    $csvReportPath = Join-Path $reportRoot "FoALoaderPluginInventory_$stamp.csv"
    $latestJsonReportPath = Join-Path $reportRoot 'FoALoaderPluginInventory_latest.json'
    $latestCsvReportPath = Join-Path $reportRoot 'FoALoaderPluginInventory_latest.csv'

    $result.jsonReportPath = $jsonReportPath
    $result.csvReportPath = $csvReportPath

    $jsonText = $result | ConvertTo-Json -Depth 12
    Set-Content -LiteralPath $jsonReportPath -Value $jsonText -Encoding UTF8
    Set-Content -LiteralPath $latestJsonReportPath -Value $jsonText -Encoding UTF8

    $csvRows = Convert-PluginsToCsv -PluginRows @($plugins)
    Set-Content -LiteralPath $csvReportPath -Value $csvRows -Encoding UTF8
    Set-Content -LiteralPath $latestCsvReportPath -Value $csvRows -Encoding UTF8
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader plugin inventory failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
