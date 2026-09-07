[CmdletBinding()]
param([string] $RepositoryRoot, [string] $WorkRoot)
$ErrorActionPreference = 'Stop'
if (-not $RepositoryRoot) { $RepositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path }
if (-not $WorkRoot) { $WorkRoot = Join-Path $RepositoryRoot 'bin/foa-loader-migration-tests' }
$WorkRoot = [IO.Path]::GetFullPath($WorkRoot)
$binPrefix = [IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin')).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($binPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Migration fixtures must stay under repository bin.' }
if (Test-Path -LiteralPath $WorkRoot) { Remove-Item -LiteralPath $WorkRoot -Recurse -Force }
[IO.Directory]::CreateDirectory($WorkRoot) | Out-Null
$installer = Join-Path $PSScriptRoot 'Invoke-FoAUniversalLoaderInstaller.ps1'
$migration = Join-Path $PSScriptRoot 'Invoke-FoALoaderMigration.ps1'
$detector = Join-Path $PSScriptRoot 'Invoke-FoALoaderRuntimeDetector.ps1'
$package = Join-Path $WorkRoot 'package'
$passes = New-Object System.Collections.Generic.List[string]

function Write-File([string] $Root, [string] $Path, [string] $Text) {
    $destination = Join-Path $Root $Path
    [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
    [IO.File]::WriteAllText($destination, $Text)
}
function Hash([string] $Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Assert([bool] $Condition, [string] $Message) { if (-not $Condition) { throw $Message } }
function Snapshot([string] $Root) {
    $result = @{}
    foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse -Force) {
        $relative = $file.FullName.Substring($Root.Length + 1).Replace('\','/')
        if ($relative -like 'FoALoader/backups/*' -or $relative -like 'FoALoader/state/FoALoader.migration.*') { continue }
        $result[$relative] = Hash $file.FullName
    }
    $result
}
function Assert-Snapshot([string] $Root, [hashtable] $Expected) {
    $actual = Snapshot $Root
    Assert ($actual.Count -eq $Expected.Count) "File count changed after restoration: $Root"
    foreach ($path in $Expected.Keys) { Assert ($actual[$path] -eq $Expected[$path]) "File was not restored: $path" }
}
function Run([string] $Root, [string] $Mode, [string] $Failure = '', [bool] $Confirmed = $true) {
    & $migration -DeploymentRoot $Root -PackageRoot $package -Mode $Mode -NoThrow -ConfirmMigration:$Confirmed -ConfirmRollback:$Confirmed -SimulateFailureAfterPath $Failure
}
function Pass([object] $Result) { Assert ($Result.status -eq 'PASS') "$($Result.mode) failed: $($Result.summary)" }
function Fail([object] $Result, [string] $ExpectedText) {
    Assert ($Result.status -eq 'FAIL') "Expected failure: $ExpectedText"
    Assert ($Result.summary -like "*$ExpectedText*") "Unexpected failure: $($Result.summary); expected $ExpectedText"
}
function Journal([string] $Root) { Get-Content -LiteralPath (Join-Path $Root 'FoALoader/state/FoALoader.migration.json') -Raw | ConvertFrom-Json }

$monoFiles = @('BepInEx/core/BepInEx.dll','BepInEx/core/BepInEx.Preloader.dll','BepInEx/core/0Harmony.dll')
$il2cppFiles = @('BepInEx.Core.dll','BepInEx.Preloader.Core.dll','BepInEx.Unity.Common.dll','BepInEx.Unity.IL2CPP.dll',
    'BepInEx.Unity.IL2CPP.dll.config','Cpp2IL.Core.dll','Il2CppInterop.Common.dll','Il2CppInterop.Generator.dll',
    'Il2CppInterop.HarmonySupport.dll','Il2CppInterop.Runtime.dll','LibCpp2IL.dll','dobby.dll','0Harmony.dll') |
    ForEach-Object { "BepInEx/core/$_" }
$il2cppFiles += @('dotnet/.version','dotnet/coreclr.dll','dotnet/hostpolicy.dll')
$backends = @()
foreach ($backend in @('Mono','IL2CPP')) {
    $id = if ($backend -eq 'Mono') { 'mono-bepinex5' } else { 'il2cpp-bepinex6' }
    $relative = "FoALoader/backends/$id"
    $payload = Join-Path $package $relative
    $files = if ($backend -eq 'Mono') { $monoFiles } else { $il2cppFiles }
    foreach ($path in $files + @('winhttp.dll','.doorstop_version')) { Write-File $payload $path "$backend fixture: $path" }
    $entry = if ($backend -eq 'Mono') { 'BepInEx\core\BepInEx.Preloader.dll' } else { 'BepInEx\core\BepInEx.Unity.IL2CPP.dll' }
    Write-File $payload 'doorstop_config.ini' "[General]`nenabled=true`ntarget_assembly=$entry"
    # User paths are included in package metadata to prove migration excludes them.
    Write-File $payload 'BepInEx/plugins/.foa-loader-keep' 'keep'
    Write-File $payload 'BepInEx/config/.foa-loader-keep' 'keep'
    if ($backend -eq 'Mono') {
        Write-File $payload 'FoALoader/scripts/Test-FoAMonoLoaderDeployment.ps1' '# synthetic helper'
        Write-File $payload 'FoALoader.vortex.contract.json' '{"schemaVersion":"foa-loader-vortex-contract-v1"}'
        Write-File $payload 'BepInEx/patchers/.foa-loader-keep' 'keep'
    }
    $rows = @(Get-ChildItem -LiteralPath $payload -File -Recurse -Force | ForEach-Object {
        @{ path = $_.FullName.Substring($payload.Length + 1).Replace('\','/'); sha256 = 'sha256:' + (Hash $_.FullName) }
    })
    Write-File $payload 'FoALoader.manifest.json' (@{ schemaVersion='foa-loader-manifest-v1'; backend=$backend; files=$rows } | ConvertTo-Json -Depth 8)
    $backends += @{ id=$id; backend=$backend; root=$relative; manifest="$relative/FoALoader.manifest.json"; runtime="Windows x64 Unity $backend" }
}
$rows = @(Get-ChildItem -LiteralPath $package -File -Recurse -Force | ForEach-Object {
    @{ path = $_.FullName.Substring($package.Length + 1).Replace('\','/'); sha256 = 'sha256:' + (Hash $_.FullName) }
})
Write-File $package 'FoALoader.universal.manifest.json' (@{
    schemaVersion='foa-universal-loader-manifest-v1'; activationModel='EXACTLY_ONE_BACKEND_ACTIVE'; package='FoA Universal Loader'
    version='fixture'; sourceCommit='fixture'; targetGame='Tainted Grail: The Fall of Avalon'
    runtimeDetector='FoALoader/scripts/Invoke-FoALoaderRuntimeDetector.ps1'; backends=$backends; files=$rows
} | ConvertTo-Json -Depth 10)

function New-Case([string] $Name, [string] $From = 'IL2CPP') {
    $root = Join-Path $WorkRoot $Name
    Write-File $root 'Fall of Avalon.exe' 'fixture only; never executable'
    if ($From -eq 'Mono') { Write-File $root 'Fall of Avalon_Data/Managed/Assembly-CSharp.dll' 'mono fixture' }
    else {
        Write-File $root 'GameAssembly.dll' 'il2cpp fixture'
        Write-File $root 'Fall of Avalon_Data/il2cpp_data/Metadata/global-metadata.dat' 'metadata fixture'
    }
    $deployed = & $installer -DeploymentRoot $root -PackageRoot $package -Mode Deploy -NoThrow
    Assert ($deployed.status -eq 'DEPLOYED') "Fixture deploy failed: $($deployed.reason)"
    if ($From -eq 'Mono') {
        Remove-Item -LiteralPath (Join-Path $root 'Fall of Avalon_Data/Managed/Assembly-CSharp.dll')
        Write-File $root 'GameAssembly.dll' 'il2cpp fixture'
        Write-File $root 'Fall of Avalon_Data/il2cpp_data/Metadata/global-metadata.dat' 'metadata fixture'
    } else {
        Remove-Item -LiteralPath (Join-Path $root 'GameAssembly.dll'),(Join-Path $root 'Fall of Avalon_Data/il2cpp_data/Metadata/global-metadata.dat')
        Write-File $root 'Fall of Avalon_Data/Managed/Assembly-CSharp.dll' 'mono fixture'
    }
    Write-File $root 'BepInEx/plugins/user.dll' 'user plugin bytes'
    Write-File $root 'BepInEx/config/user.cfg' 'user configuration bytes'
    Write-File $root 'BepInEx/interop/user.dll' 'generated interop bytes'
    Write-File $root 'BepInEx/patchers/user.dll' 'user patcher bytes'
    Write-File $root 'BepInEx/cache/user.dat' 'cache bytes'
    $root
}

foreach ($from in @('IL2CPP','Mono')) {
    $root = New-Case "roundtrip-$from" $from
    $original = Snapshot $root
    Pass (Run $root 'Backup')
    Assert-Snapshot $root $original
    Fail (Run $root 'Migrate') 'Validate Backup'
    Pass (Run $root 'ValidateBackup')
    Fail (Run $root 'Migrate' '' $false) 'explicit confirmation'
    # Exercise the same public universal dispatch offered to CLI callers.
    Pass (& $installer -DeploymentRoot $root -Mode Migrate -ConfirmMigration -NoThrow)
    $expected = if ($from -eq 'Mono') { 'IL2CPP' } else { 'Mono' }
    $detected = & $detector -GameRoot $root
    Assert ($detected.declaredBackend -eq $expected) 'Wrong backend after migration.'
    if ($expected -eq 'Mono') {
        foreach ($path in @('FoALoader/scripts/Test-FoAMonoLoaderDeployment.ps1', 'FoALoader.vortex.contract.json', 'BepInEx/patchers/.foa-loader-keep')) {
            Assert ((Hash (Join-Path $root $path)) -eq (Hash (Join-Path $package "FoALoader/backends/mono-bepinex5/$path"))) "Missing Mono support file: $path"
        }
        $receipt = Get-Content -LiteralPath (Join-Path $root 'FoALoader/state/FoALoader.installed-state.json') -Raw | ConvertFrom-Json
        Assert (@($receipt.managedFiles | Group-Object path | Where-Object Count -gt 1).Count -eq 0) 'Receipt must not duplicate support ownership.'
    }
    foreach ($path in @('BepInEx/plugins/user.dll','BepInEx/config/user.cfg','BepInEx/interop/user.dll','BepInEx/patchers/user.dll','BepInEx/cache/user.dat')) {
        Assert ((Hash (Join-Path $root $path)) -eq $original[$path]) "User path changed: $path"
    }
    Fail (Run $root 'Rollback' '' $false) 'explicit confirmation'
    # A missing archive/payload must never prevent restoration.
    Pass (& $migration -DeploymentRoot $root -PackageRoot (Join-Path $WorkRoot 'package-does-not-exist') -Mode Rollback -ConfirmRollback -NoThrow)
    Assert-Snapshot $root $original
    Pass (Run $root 'Rollback')
    $passes.Add("$from migration, preservation, confirmation and package-independent rollback")
}

foreach ($failurePath in @('BepInEx/core/0Harmony.dll','FoALoader/scripts/Test-FoAMonoLoaderDeployment.ps1','FoALoader/state/FoALoader.installed-state.json','winhttp.dll')) {
    $root = New-Case ('failure-' + [IO.Path]::GetFileName($failurePath))
    $original = Snapshot $root
    Pass (Run $root 'Backup'); Pass (Run $root 'ValidateBackup')
    Fail (Run $root 'Migrate' $failurePath) 'original loader files were restored'
    Assert-Snapshot $root $original
    Assert ((Journal $root).state -eq 'ROLLED_BACK') 'Failed migration must retain rollback evidence.'
    $passes.Add("Automatic restoration after $failurePath")
}

$root = New-Case 'corrupted-backup'
$original = Snapshot $root
$backup = Run $root 'Backup'; Pass $backup
Write-File $backup.backupPath 'before/winhttp.dll' 'corrupted backup'
Fail (Run $root 'ValidateBackup') 'Backup integrity failed'
Assert-Snapshot $root $original
$passes.Add('Corrupt backup refused without active-file mutation')

$root = New-Case 'stale-backup'
Pass (Run $root 'Backup'); Pass (Run $root 'ValidateBackup')
Write-File $root 'winhttp.dll' 'changed after backup'
$changed = Snapshot $root
Fail (Run $root 'Migrate') 'Loader changed after backup'
Assert-Snapshot $root $changed
$passes.Add('Stale backup refused')

$root = New-Case 'new-foreign-runtime'
Pass (Run $root 'Backup'); Pass (Run $root 'ValidateBackup')
Write-File $root 'BepInEx/core/added-after-backup.dll' 'foreign bytes'
$changed = Snapshot $root
Fail (Run $root 'Migrate') 'Unowned runtime file appeared'
Assert-Snapshot $root $changed
$passes.Add('New unowned files appearing after backup refused')

$root = New-Case 'modified-runtime'
Write-File $root 'BepInEx/core/0Harmony.dll' 'modified by user'
Fail (Run $root 'Backup') 'missing or modified'
$passes.Add('Modified owned runtime refused')

$root = New-Case 'foreign-runtime'
Write-File $root 'BepInEx/core/foreign.dll' 'not owned'
Fail (Run $root 'Backup') 'Unowned runtime file'
$passes.Add('Unowned runtime preserved and refused')

$root = New-Case 'modified-suite-file'
Write-File $root 'FoALoader/scripts/Test-FoAMonoLoaderDeployment.ps1' '# locally edited helper'
$original = Snapshot $root
Fail (Run $root 'Backup') 'Installed suite file differs'
Assert-Snapshot $root $original
$passes.Add('Existing modified suite file preserved and refused')

$root = New-Case 'rollback-conflict'
Pass (Run $root 'Backup'); Pass (Run $root 'ValidateBackup'); Pass (Run $root 'Migrate')
Write-File $root 'winhttp.dll' 'post-migration edit'
$changed = Snapshot $root
Fail (Run $root 'Rollback') 'subsequently modified'
Assert-Snapshot $root $changed
$passes.Add('Rollback refuses post-migration edits before restoring any files')

$root = New-Case 'locked-target'
Pass (Run $root 'Backup'); Pass (Run $root 'ValidateBackup')
$original = Snapshot $root
$handle = [IO.File]::Open((Join-Path $root 'winhttp.dll'), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
try { Assert ((Run $root 'Migrate').status -eq 'FAIL') 'Locked loader must refuse migration.' } finally { $handle.Dispose() }
Assert-Snapshot $root $original
$passes.Add('Locked target refused')

$root = New-Case 'tampered-path'
$original = Snapshot $root
$backup = Run $root 'Backup'; Pass $backup
$recordPath = Join-Path $backup.backupPath 'backup.json'
$record = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json
$record.entries[0].path = '../outside.dll'
Write-File $backup.backupPath 'backup.json' ($record | ConvertTo-Json -Depth 20)
$journal = Journal $root; $journal.recordHash = Hash $recordPath
Write-File $root 'FoALoader/state/FoALoader.migration.json' ($journal | ConvertTo-Json -Depth 8)
Fail (Run $root 'ValidateBackup') 'Unsafe relative path'
Assert-Snapshot $root $original
$passes.Add('Traversal in a tampered backup refused')

$root = New-Case 'resume-interrupted-transaction'
$original = Snapshot $root
$backup = Run $root 'Backup'; Pass $backup; Pass (Run $root 'ValidateBackup')
$record = Get-Content -LiteralPath (Join-Path $backup.backupPath 'backup.json') -Raw | ConvertFrom-Json
$entry = $record.entries[0]
$index = 0
# Simulate abrupt termination after the write-ahead record and one file replacement.
$journal = Journal $root; $journal.state = 'MIGRATING'; $journal.touched = @($index)
Write-File $root 'FoALoader/state/FoALoader.migration.json' ($journal | ConvertTo-Json -Depth 8)
[IO.File]::Copy((Join-Path $backup.backupPath ('after/' + $entry.path)), (Join-Path $root $entry.path), $true)
Fail (Run $root 'Backup') 'unfinished migration'
Pass (Run $root 'Rollback')
Assert-Snapshot $root $original
$passes.Add('Interrupted transaction recovered from persisted journal')

$root = New-Case 'concurrent-operation'
Pass (Run $root 'Backup')
$original = Snapshot $root
$handle = [IO.File]::Open((Join-Path $root 'FoALoader/state/FoALoader.migration.lock'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try { Assert ((Run $root 'ValidateBackup').status -eq 'FAIL') 'Concurrent migration must be refused.' } finally { $handle.Dispose() }
Assert-Snapshot $root $original
$passes.Add('Concurrent operation refused')

$root = New-Case 'ambiguous-game-runtime'
Write-File $root 'GameAssembly.dll' 'mixed game marker'
Fail (Run $root 'Backup') 'unambiguous game runtime'
$passes.Add('Ambiguous game runtime refused')

$root = New-Case 'tampered-payload'
$payloadPath = Join-Path $package 'FoALoader/backends/mono-bepinex5/winhttp.dll'
$payloadBytes = [IO.File]::ReadAllBytes($payloadPath)
try {
    [IO.File]::WriteAllText($payloadPath, 'bad payload')
    Fail (Run $root 'Backup') 'Package payload hash mismatch'
} finally { [IO.File]::WriteAllBytes($payloadPath, $payloadBytes) }
$passes.Add('Corrupt selected package payload refused')

$uiRoot = New-Case 'ui-workflow'
Write-File $WorkRoot 'ui-workflow-before.json' ((Snapshot $uiRoot) | ConvertTo-Json -Depth 4)
$result = @{ status='PASS'; checkedAtUtc=[DateTime]::UtcNow.ToString('o'); cases=$passes.ToArray(); count=$passes.Count; scope='Synthetic Windows filesystem, receipts and detector; not game launch proof' }
Write-File $WorkRoot 'results.json' ($result | ConvertTo-Json -Depth 8)
$result | ConvertTo-Json -Depth 8
