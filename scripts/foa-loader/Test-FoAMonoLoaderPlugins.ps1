[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $DeploymentRoot,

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

function Get-PluginMetadata {
    param(
        [System.IO.FileInfo] $File,
        [hashtable] $AvailableAssemblies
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

    $assembly = $null
    try {
        $assembly = [System.Reflection.Assembly]::ReflectionOnlyLoadFrom($File.FullName)
        $metadata.references = @($assembly.GetReferencedAssemblies() | ForEach-Object { $_.Name })
        foreach ($reference in @($assembly.GetReferencedAssemblies())) {
            if ((Test-IgnoredReference $reference.Name) -or $AvailableAssemblies.ContainsKey($reference.Name)) {
                continue
            }

            $metadata.missingReferences += $reference.Name
        }

        try {
            $pluginAttributes = @([System.Reflection.CustomAttributeData]::GetCustomAttributes($assembly) |
                Where-Object { $_.AttributeType.FullName -eq 'BepInEx.BepInPlugin' })
            foreach ($attribute in $pluginAttributes) {
                if ($attribute.ConstructorArguments.Count -ge 1) {
                    $guid = [string] $attribute.ConstructorArguments[0].Value
                    if (-not [string]::IsNullOrWhiteSpace($guid)) {
                        $metadata.pluginGuids += $guid
                    }
                }
            }
        } catch {
            $metadata.metadataError = "Could not inspect BepInPlugin metadata: $($_.Exception.Message)"
        }
    } catch {
        $metadata.metadataError = "Could not inspect assembly references: $($_.Exception.Message)"
    }

    [pscustomobject] $metadata
}

$findings = New-Object System.Collections.Generic.List[object]
$pluginRoot = Join-Path $root 'BepInEx\plugins'
$plugins = @()

if (-not (Test-Path -LiteralPath $pluginRoot -PathType Container)) {
    $findings.Add((New-Finding 'PLG-001' 'plugin-inventory' 'Warning' 'BepInEx plugin directory does not exist.' 'BepInEx/plugins'))
} else {
    $availableAssemblies = Get-AvailableAssemblyMap $root
    $pluginFiles = @(Get-ChildItem -LiteralPath $pluginRoot -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue |
        Sort-Object FullName)

    foreach ($file in $pluginFiles) {
        $plugin = Get-PluginMetadata -File $file -AvailableAssemblies $availableAssemblies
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
    checkedAtUtc = [DateTime]::UtcNow.ToString('o')
    pluginCount = @($plugins).Count
    plugins = @($plugins)
    findings = $findings.ToArray()
}

if ($AsJson) {
    $result | ConvertTo-Json -Depth 12
} else {
    $result
}

if ($hasErrors -and -not $NoThrow) {
    throw "FoA Mono Loader plugin inventory failed with $(@($findings | Where-Object { $_.severity -eq 'Error' }).Count) error finding(s)."
}
