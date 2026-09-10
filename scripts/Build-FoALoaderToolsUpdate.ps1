[CmdletBinding()]
param([string] $RepositoryRoot, [switch] $SkipArchive)
$ErrorActionPreference = 'Stop'
if (-not $RepositoryRoot) { $RepositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path }
$RepositoryRoot = [IO.Path]::GetFullPath($RepositoryRoot).TrimEnd('\','/')
$basePackage = Join-Path $RepositoryRoot 'bin/dist/win_x64_universal'
$output = Join-Path $RepositoryRoot 'bin/dist/win_x64_universal_migration'
$publish = Join-Path $RepositoryRoot 'bin/foa-tools'
$sourceScripts = Join-Path $RepositoryRoot 'scripts/foa-loader'
$manifestName = 'FoALoader.universal.manifest.json'

function Hash([string] $Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Write-Json([string] $Path, [object] $Value) {
    [IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 24), (New-Object Text.UTF8Encoding($false)))
}
function File-Rows([string] $Root, [string] $Exclude) {
    @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force | Where-Object { $_.FullName -ine $Exclude } | Sort-Object FullName | ForEach-Object {
        [pscustomobject]@{ path = $_.FullName.Substring($Root.Length+1).Replace('\','/'); sha256 = 'sha256:' + (Hash $_.FullName) }
    })
}
function Directory-Rows([string] $Root) {
    @(Get-ChildItem -LiteralPath $Root -Directory -Recurse -Force | Sort-Object FullName | ForEach-Object {
        [pscustomobject]@{ path = $_.FullName.Substring($Root.Length+1).Replace('\','/') }
    })
}

if (-not (Test-Path -LiteralPath (Join-Path $basePackage $manifestName))) { throw 'Build the universal distribution once before refreshing its tools.' }
$baseHash = Hash (Join-Path $basePackage $manifestName)
# The refresh destination is fixed and must be a real directory inside this
# checkout. Inspect every ancestor before any recursive removal or copying.
foreach ($target in @($basePackage, $output, $publish)) {
    $cursor = [IO.Path]::GetFullPath($target)
    if (-not $cursor.StartsWith($RepositoryRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Build output escapes the checkout.' }
    while ($cursor) {
        if ((Test-Path -LiteralPath $cursor) -and ((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Build paths must not use reparse points: $cursor" }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
    }
}
if (@(Get-ChildItem -LiteralPath $basePackage -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) { throw 'Base distribution contains reparse points.' }
$baseManifest = Get-Content -LiteralPath (Join-Path $basePackage $manifestName) -Raw | ConvertFrom-Json
foreach ($file in $baseManifest.files) {
    $relative = $file.path.Replace('\','/')
    if ($relative -match '^FoALoader/backends/(mono-bepinex5|il2cpp-bepinex6)/(BepInEx/core/|dotnet/|winhttp\.dll$|doorstop_config\.ini$|\.doorstop_version$)') {
        if ($relative -match '(^|/)\.\.(/|$)|:' -or (Hash (Join-Path $basePackage $relative)) -ine ($file.sha256 -replace '^sha256:', '')) {
            throw "Cached backend runtime does not match its original manifest: $relative"
        }
    }
}

# The desktop tool must trust exactly the final source bytes it will launch.
$trustedPath = Join-Path $RepositoryRoot 'FoALoader.Tools/TrustedScripts.json'
$trusted = Get-Content -LiteralPath $trustedPath -Raw | ConvertFrom-Json
foreach ($script in Get-ChildItem -LiteralPath $sourceScripts -File | Where-Object { $_.Extension -eq '.ps1' -or $_.Name -eq 'FoALoader.Vortex.cs' }) {
    $trusted.scripts | Add-Member -NotePropertyName $script.Name -NotePropertyValue (Hash $script.FullName) -Force
}
$trustedLines = New-Object System.Collections.Generic.List[string]
$trustedLines.Add('{')
$trustedLines.Add('  "schemaVersion": "foa-loader-trusted-scripts-v1",')
$trustedLines.Add('  "algorithm": "SHA256",')
$trustedLines.Add('  "scripts": {')
$properties = @($trusted.scripts.PSObject.Properties | Sort-Object Name)
for ($index = 0; $index -lt $properties.Count; $index++) {
    $comma = if ($index -lt $properties.Count - 1) { ',' } else { '' }
    $trustedLines.Add(('    "{0}": "{1}"{2}' -f $properties[$index].Name, $properties[$index].Value, $comma))
}
$trustedLines.Add('  }'); $trustedLines.Add('}')
[IO.File]::WriteAllText($trustedPath, ([string]::Join("`r`n", $trustedLines) + "`r`n"), (New-Object Text.UTF8Encoding($false)))
Push-Location $RepositoryRoot
try {
    & dotnet publish FoALoader.Tools/FoALoader.Tools.csproj -c Release -o $publish --no-restore
    if ($LASTEXITCODE -ne 0) { throw "Desktop tool publish failed with exit code $LASTEXITCODE." }
} finally { Pop-Location }

if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Recurse -Force }
[IO.Directory]::CreateDirectory($output) | Out-Null
Get-ChildItem -LiteralPath $basePackage -Force | Copy-Item -Destination $output -Recurse -Force
$scriptDirectories = @(
    (Join-Path $output 'FoALoader/scripts'),
    (Join-Path $output 'FoALoader/backends/mono-bepinex5/FoALoader/scripts'),
    (Join-Path $output 'FoALoader/backends/il2cpp-bepinex6/FoALoader/scripts'))
foreach ($directory in $scriptDirectories) {
    [IO.Directory]::CreateDirectory($directory) | Out-Null
    foreach ($script in Get-ChildItem -LiteralPath $directory -File -Filter '*.ps1') {
        Copy-Item -LiteralPath (Join-Path $sourceScripts $script.Name) -Destination $script.FullName -Force
    }
    Copy-Item -LiteralPath (Join-Path $sourceScripts 'Invoke-FoALoaderMigration.ps1') -Destination $directory -Force
    foreach ($helper in @('FoALoader.Vortex.cs','Import-FoALoaderVortex.ps1','Get-FoALoaderVortexState.ps1')) {
        Copy-Item -LiteralPath (Join-Path $sourceScripts $helper) -Destination $directory -Force
    }
}
foreach ($directory in @($output, (Join-Path $output 'FoALoader/backends/mono-bepinex5'))) {
    Get-ChildItem -LiteralPath $publish -File -Filter 'FoALoader.Tools.*' | Copy-Item -Destination $directory -Force
}
Copy-Item -LiteralPath (Join-Path $sourceScripts 'Start-FoALoaderTools.cmd') -Destination $output -Force
Copy-Item -LiteralPath (Join-Path $RepositoryRoot 'docs/FOA_MONO_LOADER.md') -Destination (Join-Path $output 'FoALoader/docs/FOA_MONO_LOADER.md') -Force
Copy-Item -LiteralPath (Join-Path $RepositoryRoot 'docs/FOA_VORTEX_INTEGRATION.md') -Destination (Join-Path $output 'FoALoader/docs/FOA_VORTEX_INTEGRATION.md') -Force
[IO.File]::WriteAllText((Join-Path $output 'README_MIGRATION.txt'), @'
FoA Loader migration tools update

Run Start-FoALoaderTools.cmd from this fully extracted folder.
It runs the same suite through the installed Microsoft .NET desktop runtime.
FoALoader.Tools.exe is also included for normal apphost launch.
Set Game root to the game installation. Keep Package set to this folder.
Select Vortex & Links to inspect Vortex deployment ownership and Windows links.
Resolve Vortex-owned loader conflicts in Vortex before changing the loader here.
Close the game, then select:
  1. Back Up Loader
  2. Validate Backup
  3. Migrate Backend (confirm the switch)
Use Run Game Check afterward. Plugin compatibility is checked separately.
Roll Back Loader restores the previous loader, even without the package payload.
Keep the suite/helper scripts and FoALoader/backups in order to run recovery.

This changes owned loader files only. It does not change the Steam game branch,
user plugins, patchers, configuration, generated interop, caches or saves.
Backups are retained. A changed or unowned runtime file stops migration.
Run Game Check and review plugin compatibility before claiming runtime readiness.
'@)

foreach ($id in @('mono-bepinex5','il2cpp-bepinex6')) {
    $backendRoot = Join-Path $output "FoALoader/backends/$id"
    $path = Join-Path $backendRoot 'FoALoader.manifest.json'
    $manifest = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    $manifest.files = File-Rows $backendRoot $path
    $manifest.directories = Directory-Rows $backendRoot
    Write-Json $path $manifest
}
$path = Join-Path $output $manifestName
$manifest = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
$manifest.stateMachine.migrationGuard = 'Deploy does not switch backends. Use Backup, ValidateBackup, confirmed Migrate and confirmed Rollback.'
$manifest.limits = @($manifest.limits | Where-Object { $_ -notlike 'Migration between active backends*' }) + @('Migration requires verified backup and confirmation. Windows filesystem tests do not establish live game or plugin compatibility.')
$sourceHashes = [ordered]@{}
foreach ($relative in @('FoALoader.Tools/Program.cs','FoALoader.Tools/TrustedScripts.json','scripts/Build-FoALoaderToolsUpdate.ps1','scripts/foa-loader/FoALoader.Vortex.cs','scripts/foa-loader/Import-FoALoaderVortex.ps1','scripts/foa-loader/Get-FoALoaderVortexState.ps1','scripts/foa-loader/Invoke-FoAMonoLoaderInstaller.ps1','scripts/foa-loader/Invoke-FoALoaderRuntimeDetector.ps1','scripts/foa-loader/Invoke-FoALoaderMigration.ps1','scripts/foa-loader/Invoke-FoAUniversalLoaderInstaller.ps1','scripts/foa-loader/Test-FoALoaderMigration.ps1','scripts/foa-loader/Start-FoALoaderTools.cmd')) {
    $sourceHashes[$relative] = Hash (Join-Path $RepositoryRoot $relative)
}
$manifest | Add-Member -NotePropertyName toolsUpdate -NotePropertyValue ([ordered]@{
    createdAtUtc=[DateTime]::UtcNow.ToString('o'); basePackageManifestSha256=$baseHash; sourceHashes=$sourceHashes
    scope='Desktop and helper update using unchanged backend runtime payloads; live game validation remains separate'
}) -Force
$manifest.files = File-Rows $output $path
$manifest.directories = Directory-Rows $output
Write-Json $path $manifest

if (-not $SkipArchive) {
    $archive = Join-Path $RepositoryRoot 'bin/dist/FoA_Loader_Migration_Tools_Update.zip'
    if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    # Windows PowerShell's framework ZipFile defaults to backslash entry names.
    # Write portable ZIP paths explicitly, including manifest-listed directories.
    $zip = [IO.Compression.ZipFile]::Open($archive, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($directory in Get-ChildItem -LiteralPath $output -Directory -Recurse -Force) {
            $relative = $directory.FullName.Substring($output.Length+1).Replace('\','/') + '/'
            $zip.CreateEntry($relative) | Out-Null
        }
        foreach ($file in Get-ChildItem -LiteralPath $output -File -Recurse -Force) {
            $relative = $file.FullName.Substring($output.Length+1).Replace('\','/')
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file.FullName, $relative, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    } finally { $zip.Dispose() }
    [IO.File]::WriteAllText($archive + '.sha256', ((Hash $archive) + '  ' + [IO.Path]::GetFileName($archive) + "`r`n"))
}
Write-Output "Updated suite: $output"
