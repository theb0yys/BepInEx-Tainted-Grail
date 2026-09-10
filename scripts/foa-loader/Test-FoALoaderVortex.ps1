[CmdletBinding()]
param([string] $RepositoryRoot, [string] $WorkRoot, [switch] $SkipSymbolicLinks)
$ErrorActionPreference='Stop'
if (-not $RepositoryRoot) { $RepositoryRoot=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path }
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')
if (-not $WorkRoot) { $WorkRoot=Join-Path $RepositoryRoot ('bin/foa-loader-vortex-tests/' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)) }
$WorkRoot=[IO.Path]::GetFullPath($WorkRoot)
$prefix=[IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'bin/foa-loader-vortex-tests')).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
if (-not $WorkRoot.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { throw 'Vortex fixtures must stay under repository bin/foa-loader-vortex-tests.' }
[FoALoader.Integration.WindowsLinks]::AssertPrivatePath($WorkRoot)
if (Test-Path -LiteralPath $WorkRoot) { throw 'Use a fresh fixture directory; earlier evidence is preserved.' }
[IO.Directory]::CreateDirectory($WorkRoot) | Out-Null
$passes=New-Object System.Collections.Generic.List[string]
$skipped=New-Object System.Collections.Generic.List[string]
function Assert([bool] $Ok,[string] $Message) { if(-not $Ok){throw $Message} }
function Write-File([string] $Path,[string] $Text) { [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null; [IO.File]::WriteAllText($Path,$Text) }
function Hash([string] $Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Refused([scriptblock] $Action,[string] $Text) {
    try { & $Action } catch { Assert ($_.Exception.Message -like "*$Text*") "Unexpected refusal: $($_.Exception.Message)"; return }
    throw "Expected refusal containing $Text"
}
function New-Root([string] $Name) { $path=Join-Path $WorkRoot $Name; [IO.Directory]::CreateDirectory($path) | Out-Null; $path }
function Manifest([string] $Root,[string] $Relative,[string] $Staging,[string] $Method='hardlink_activator') {
    $path=Join-Path $Root 'vortex.deployment.bepinex.json'
    Write-File $path (@{version=1;instance='test-instance';gameId='taintedgrailthefallofavalon';targetPath=$Root;stagingPath=$Staging;deploymentMethod=$Method;files=@(@{relPath=$Relative;source='ExampleMod';time=123456789})} | ConvertTo-Json -Depth 8)
    $path
}
if(-not ('VortexFixtureLinks' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class VortexFixtureLinks {
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
 [return: MarshalAs(UnmanagedType.U1)]
 public static extern bool CreateSymbolicLinkW(string link,string target,uint flags);
}
'@
}
function Symbolic-Link([string] $Link,[string] $Target,[bool] $Directory=$false) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Link)) | Out-Null
    $flags=if($Directory){3}else{2}
    if(-not [VortexFixtureLinks]::CreateSymbolicLinkW($Link,$Target,$flags)) { throw "Symbolic-link fixture creation failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error()). No link tests are reported as passed." }
}
try {
    $root=New-Root 'hardlink'; $staging=New-Root 'staging'
    $source=Join-Path $staging 'ExampleMod/winhttp.dll'; Write-File $source 'shared loader bytes'
    $target=Join-Path $root 'winhttp.dll'; New-Item -ItemType HardLink -Path $target -Target $source | Out-Null
    $tag=Manifest $root 'winhttp.dll' $staging
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.ManagedFiles.Count -eq 1 -and $state.ManagedFiles[0].Evidence -eq 'HardlinkIdentityMatched') 'Vortex hardlink identity was not recognized.'
    $before=Hash $source; $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath($target); [IO.File]::WriteAllText($target,'must not write') } 'LINK-003'
    Assert ((Hash $source) -eq $before -and (Hash $target) -eq $before) 'Shared data changed.'
    $passes.Add('Recognizes Vortex hardlink identity and preserves both directory entries and bytes')
    Remove-Item -LiteralPath $tag
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath($target) } 'LINK-003'
    $passes.Add('Missing manifest does not make a hardlink safe to overwrite')

    if (-not $SkipSymbolicLinks) {
    $root=New-Root 'symlinks'; $target=Join-Path $root 'winhttp.dll'; Symbolic-Link $target $source
    Manifest $root 'winhttp.dll' $staging 'symlink_activator' | Out-Null
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.ManagedFiles[0].Evidence -eq 'SymbolicLinkTargetMatched') 'Vortex symlink target was not recognized.'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath($target) } 'LINK-002'
    $broken=Join-Path $root 'broken.dll'; Symbolic-Link $broken (Join-Path $staging 'missing.dll')
    $link=[FoALoader.Integration.WindowsLinks]::Inspect($broken)
    Assert ($link.Kind -eq 'SymbolicLink' -and $null -ne $link.Error) 'Broken symlink was treated as a missing ordinary file.'
    Refused { $guard.AssertPath($broken) } 'LINK-001'
    $passes.Add('Recognizes symlinks and broken targets without treating them as missing regular files')
    } else { $skipped.Add('Real symlink and broken-symlink fixtures: explicitly skipped; Windows returned ERROR_PRIVILEGE_NOT_HELD (1314). Rerun without -SkipSymbolicLinks on a host permitted to create them.') }

    $root=New-Root 'junction'; $outside=New-Root 'junction-target'; Write-File (Join-Path $outside 'sentinel.txt') 'preserve'
    $junction=Join-Path $root 'BepInEx'; New-Item -ItemType Junction -Path $junction -Target $outside | Out-Null
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.Links[0].Kind -eq 'Junction' -and $state.ManagedFiles.Count -eq 0) 'Junction inspection failed.'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath((Join-Path $junction 'sentinel.txt')) } 'LINK-002'
    Assert ((Get-Content -LiteralPath (Join-Path $outside 'sentinel.txt') -Raw) -eq 'preserve') 'Junction target changed.'
    $passes.Add('Does not traverse or mutate a junction target')

    $root=New-Root 'managed-copy'; Write-File (Join-Path $root 'winhttp.dll') 'separate file'
    $tag=Manifest $root 'winhttp.dll' $staging
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.ManagedFiles[0].Evidence -eq 'LinkIdentityMismatch') 'Stale hardlink record was not distinguished.'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath((Join-Path $root 'winhttp.dll')) } 'VTX-002'
    $passes.Add('Preserves manifest-recorded files even after their link identity changes')
    Write-File $tag '{invalid'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath((Join-Path $root 'other.dll')) } 'VTX-001'
    $passes.Add('Malformed root manifests prevent unproven ownership changes')

    $root=New-Root 'redeploy'; Write-File (Join-Path $root 'private.dll') 'private'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    $tag=Manifest $root 'private.dll' $staging
    Refused { $guard.AssertPath((Join-Path $root 'private.dll')) } 'VTX-003'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Remove-Item -LiteralPath $tag
    Refused { $guard.AssertPath((Join-Path $root 'other.dll')) } 'VTX-003'
    $passes.Add('Detects deployment or purge after operation preflight')

    $root=New-Root 'default-manifest'; $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    $tag=Manifest $root 'nested.dll' $staging 'move_activator'
    $defaultTag=Join-Path $root 'vortex.deployment.json'; Move-Item -LiteralPath $tag -Destination $defaultTag
    Refused { $guard.AssertPath((Join-Path $root 'nested.dll')) } 'VTX-003'
    $record=Get-Content -LiteralPath $defaultTag -Raw | ConvertFrom-Json
    $record.files[0] | Add-Member -NotePropertyName target -NotePropertyValue 'subfolder'
    [IO.File]::WriteAllText($defaultTag,($record | ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding($true)))
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.ManagedFiles[0].Path -eq (Join-Path $root 'subfolder/nested.dll')) 'Default manifest, UTF-8 BOM or target subdirectory was not recognized.'
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    Refused { $guard.AssertPath((Join-Path $root 'subfolder/nested.dll')) } 'VTX-002'
    $passes.Add('Default manifests, UTF-8 BOM, target subdirectories and missing move-deployed files retain ownership')

    $root=New-Root 'malicious-path'; $tag=Manifest $root '../outside.dll' $staging
    $state=[FoALoader.Integration.VortexDeployment]::Inspect($root)
    Assert ($state.State -eq 'REVIEW_REQUIRED') 'Traversal metadata was accepted.'
    Refused { [FoALoader.Integration.VortexDeployment]::ResolveRelative($root,'sub/file:stream') } 'Invalid relative'
    Refused { [FoALoader.Integration.VortexDeployment]::ResolveRelative($root,'sub/CON.dll') } 'Invalid relative'
    $passes.Add('Rejects traversal and alternate-data-stream paths in deployment metadata')

    $root=New-Root 'plugin-coexistence'; $plugins=Join-Path $root 'BepInEx/plugins'; [IO.Directory]::CreateDirectory($plugins) | Out-Null
    $pluginSource=Join-Path $staging 'ExampleMod/Example.dll'; Write-File $pluginSource 'plugin'
    $plugin=Join-Path $plugins 'Example.dll'; New-Item -ItemType HardLink -Path $plugin -Target $pluginSource | Out-Null
    Manifest $plugins 'Example.dll' $staging | Out-Null
    $guard=New-Object FoALoader.Integration.DeploymentGuard($root)
    $guard.AssertPath((Join-Path $root 'winhttp.dll'))
    Refused { $guard.AssertPath($plugin) } 'LINK-003'
    $passes.Add('Plugin-only Vortex ownership does not block unrelated private loader files')

    Write-File (Join-Path $root 'Fall of Avalon_Data/Managed/Assembly-CSharp.dll') 'runtime marker'
    $detection=& (Join-Path $PSScriptRoot 'Invoke-FoALoaderRuntimeDetector.ps1') -GameRoot $root
    Assert ($detection.loaderState -eq 'NO_LOADER') 'A Vortex plugins directory was incorrectly counted as an installed loader.'
    $universalPackage=New-Root 'universal-package'; $backendRoot=Join-Path $universalPackage 'FoALoader/backends/mono-bepinex5'
    foreach($path in @('winhttp.dll','BepInEx/core/BepInEx.dll','BepInEx/core/BepInEx.Preloader.dll')) { Write-File (Join-Path $backendRoot $path) 'fixture loader' }
    Write-File (Join-Path $backendRoot 'doorstop_config.ini') "[General]`nenabled=true`ntarget_assembly=BepInEx\core\BepInEx.Preloader.dll"
    Write-File (Join-Path $backendRoot 'FoALoader.manifest.json') '{"schemaVersion":"foa-loader-manifest-v1","backend":"Mono"}'
    Write-File (Join-Path $universalPackage 'FoALoader.universal.manifest.json') (@{schemaVersion='foa-universal-loader-manifest-v1';activationModel='EXACTLY_ONE_BACKEND_ACTIVE';runtimeDetector='missing-detector.ps1';backends=@(@{id='mono-bepinex5';backend='Mono';runtime='Mono';manifest='FoALoader/backends/mono-bepinex5/FoALoader.manifest.json'})} | ConvertTo-Json -Depth 8)
    $universal=Join-Path $PSScriptRoot 'Invoke-FoAUniversalLoaderInstaller.ps1'
    $planned=& $universal -DeploymentRoot $root -PackageRoot $universalPackage -Mode Plan -NoThrow
    Assert ($planned.canDeploy) "Plugin-only universal plan failed: $($planned.reason)"
    $deployed=& $universal -DeploymentRoot $root -PackageRoot $universalPackage -Mode Deploy -NoThrow
    Assert ($deployed.status -eq 'DEPLOYED') "Plugin-only universal deploy failed: $($deployed.reason)"
    Assert ((Hash $plugin) -eq (Hash $pluginSource)) 'Universal deploy changed Vortex plugin bytes.'
    $passes.Add('Universal detector, plan and deploy accept a Vortex plugin-only layout and preserve the deployed plugin')

    $blockedRoot=New-Root 'universal-missing-managed-file'
    Write-File (Join-Path $blockedRoot 'Fall of Avalon_Data/Managed/Assembly-CSharp.dll') 'runtime marker'
    Manifest $blockedRoot 'winhttp.dll' $staging 'move_activator' | Out-Null
    foreach($mode in @('Plan','Deploy')) {
        $result=& $universal -DeploymentRoot $blockedRoot -PackageRoot $universalPackage -Mode $mode -NoThrow
        Assert (-not $result.canDeploy -and $result.reason -like '*VTX-002*') "Universal $mode ignored a missing Vortex-owned file."
    }
    Assert (-not (Test-Path -LiteralPath (Join-Path $blockedRoot 'winhttp.dll'))) 'Refused universal deployment wrote a loader.'
    $passes.Add('Universal plan and deploy refuse missing files still owned by a Vortex move deployment')

    $quarantineFile=Join-Path $root 'FoALoader/quarantine/plugins/fixture/BepInEx/plugins/Restore.dll'
    Write-File $quarantineFile 'quarantined plugin'
    Manifest $plugins 'Restore.dll' $staging | Out-Null
    $restore=& (Join-Path $PSScriptRoot 'Manage-FoAMonoLoaderPluginQuarantine.ps1') -DeploymentRoot $root -Mode Restore -QuarantinePath $quarantineFile -AsJson -NoThrow | ConvertFrom-Json
    Assert ($restore.status -eq 'FAIL' -and (Test-Path -LiteralPath $quarantineFile)) 'Quarantine restore overwrote a missing Vortex-owned plugin.'
    Manifest $plugins 'Example.dll' $staging | Out-Null
    $passes.Add('Quarantine restore preserves missing Vortex-owned plugin destinations')

    $package=New-Root 'mono-package'; Write-File (Join-Path $package 'winhttp.dll') 'new private loader'
    Write-File (Join-Path $package 'FoALoader.manifest.json') (@{schemaVersion='foa-loader-manifest-v1';package='fixture';version='test';files=@(@{path='winhttp.dll';sha256=(Hash (Join-Path $package 'winhttp.dll')).ToLowerInvariant()});directories=@()} | ConvertTo-Json -Depth 8)
    $health=Join-Path $WorkRoot 'health-fixture.ps1'; Write-File $health "param([string]`$DeploymentRoot,[switch]`$AsJson,[switch]`$NoThrow)`n[pscustomobject]@{status='PASS';healthState='DEPLOYED_VERIFIED';findings=@()} | ConvertTo-Json"
    $mono=Join-Path $PSScriptRoot 'Invoke-FoAMonoLoaderInstaller.ps1'
    $deployed=& $mono -DeploymentRoot $root -PackageRoot $package -HealthScriptPath $health -Mode Deploy -NoThrow
    Assert ($deployed.status -eq 'PASS') "Private loader deploy failed: $($deployed.findings | ConvertTo-Json -Compress)"
    Assert ((Hash $plugin) -eq (Hash $pluginSource)) 'Vortex plugin changed during deploy.'
    Write-File (Join-Path $root 'winhttp.dll') 'damaged'
    $repaired=& $mono -DeploymentRoot $root -PackageRoot $package -HealthScriptPath $health -Mode Repair -NoThrow
    Assert ($repaired.status -eq 'PASS') 'Private loader repair failed with Vortex plugins present.'
    $tag=Manifest $root 'winhttp.dll' $staging
    $before=Hash (Join-Path $root 'winhttp.dll')
    foreach($mode in @('Repair','Uninstall')) {
        $result=& $mono -DeploymentRoot $root -PackageRoot $package -HealthScriptPath $health -Mode $mode -NoThrow
        Assert ($result.status -eq 'FAIL') "Vortex-owned loader $mode was not refused."
        Assert ((Hash (Join-Path $root 'winhttp.dll')) -eq $before) "$mode changed Vortex-owned loader bytes."
    }
    $passes.Add('Actual Mono deploy/repair preserve Vortex plugins; repair/uninstall refuse Vortex-owned loader files')
    foreach($mode in @('Backup','ValidateBackup','Migrate','Rollback')) {
        $result=& (Join-Path $PSScriptRoot 'Invoke-FoALoaderMigration.ps1') -DeploymentRoot $root -Mode $mode -ConfirmMigration -ConfirmRollback -NoThrow
        Assert ($result.status -eq 'FAIL' -and $result.summary -like '*VTX-002*') "Migration $mode did not enforce Vortex ownership before writing."
    }
    Assert (-not (Test-Path -LiteralPath (Join-Path $root 'FoALoader/state/FoALoader.migration.lock'))) 'Refused migration created a lock.'
    $passes.Add('All four migration entry points enforce ownership before creating a lock or backup')
    $root=New-Root 'duplicate-resolution'; $plugins=Join-Path $root 'BepInEx/plugins'
    [IO.Directory]::CreateDirectory($plugins) | Out-Null
    $assemblySource=Join-Path $staging 'ExampleMod/Duplicate.dll'
    Add-Type -TypeDefinition 'public class VortexPluginFixture { }' -OutputAssembly $assemblySource
    $first=Join-Path $plugins 'First.dll'; $second=Join-Path $plugins 'Second.dll'
    New-Item -ItemType HardLink -Path $first -Target $assemblySource | Out-Null
    New-Item -ItemType HardLink -Path $second -Target $assemblySource | Out-Null
    Manifest $plugins 'Second.dll' $staging | Out-Null
    $before=Hash $assemblySource
    $resolver=Join-Path $PSScriptRoot 'Resolve-FoAMonoLoaderDuplicatePlugins.ps1'
    $preview=& $resolver -DeploymentRoot $root -AsJson -NoThrow | ConvertFrom-Json
    Assert ($preview.quarantineCandidateCount -gt 0) 'Duplicate fixture was not discovered by the real plugin inventory.'
    $resolved=& $resolver -DeploymentRoot $root -Apply -AsJson -NoThrow | ConvertFrom-Json
    Assert ($resolved.status -eq 'FAIL' -and (Test-Path -LiteralPath $first) -and (Test-Path -LiteralPath $second) -and (Hash $assemblySource) -eq $before) 'Duplicate resolver moved or changed Vortex-linked plugins.'
    $output=Join-Path $WorkRoot 'custom-output/new-parent/reports'
    $listed=& (Join-Path $PSScriptRoot 'Manage-FoAMonoLoaderPluginQuarantine.ps1') -DeploymentRoot $root -Mode List -WriteReport -OutputRoot $output -AsJson -NoThrow | ConvertFrom-Json
    Assert ($listed.status -ne 'FAIL' -and (Test-Path -LiteralPath $listed.latestJsonReportPath)) 'A fresh custom report directory was incorrectly refused.'
    $passes.Add('Real duplicate inventory discovers linked duplicates; quarantine preserves them; fresh custom reports remain supported')
    $result=@{status=$(if($skipped.Count){'PASS_WITH_SKIPS'}else{'PASS'});cases=$passes.ToArray();skipped=$skipped.ToArray();workRoot=$WorkRoot;checkedAtUtc=[DateTime]::UtcNow.ToString('o');sourceSha256=(Hash (Join-Path $PSScriptRoot 'FoALoader.Vortex.cs'))}
} catch {
    $result=@{status='FAIL';cases=$passes.ToArray();workRoot=$WorkRoot;error=$_.Exception.Message;detail=$_.ScriptStackTrace}
    throw
} finally {
    $result | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $WorkRoot 'results.json') -Encoding UTF8
    $result | ConvertTo-Json -Depth 10
}
