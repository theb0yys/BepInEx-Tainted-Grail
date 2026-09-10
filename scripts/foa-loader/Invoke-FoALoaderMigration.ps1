[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $DeploymentRoot,
    [string] $PackageRoot,
    [ValidateSet('Backup', 'ValidateBackup', 'Migrate', 'Rollback')][string] $Mode = 'Backup',
    [switch] $ConfirmMigration,
    [switch] $ConfirmRollback,
    [string] $SimulateFailureAfterPath,
    [switch] $AsJson,
    [switch] $NoThrow
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Import-FoALoaderVortex.ps1')
$script:vortexGuard = $null
$StateRelative = 'FoALoader/state/FoALoader.installed-state.json'
$TransactionRelative = 'FoALoader/state/FoALoader.last-transaction.json'
$JournalRelative = 'FoALoader/state/FoALoader.migration.json'
$lockStream = $null
$backupRoot = $null

# Receipts never confer ownership of the whole BepInEx tree. In particular,
# user plugins, patchers, configuration, interop, caches and game files cannot
# enter this transaction. Only the exact package .foa-loader-keep markers may
# be added or updated under plugins/patchers with matching ownership evidence.
function Test-RuntimePath([string] $Path) {
    $Path -match '^(?i:BepInEx/core/[^:]+|dotnet/[^:]+|winhttp\.dll|doorstop_config\.ini|\.doorstop_version)$'
}

function Test-SupportPath([string] $Path) {
    # The Mono deployment contract also requires its suite files. Only missing
    # package-owned support files may be added; existing tools are never replaced
    # by a backend switch (the desktop tool itself may be running).
    $Path -match '^(?i:FoALoader/scripts/[^/]+\.ps1|FoALoader/scripts/FoALoader\.Vortex\.cs|FoALoader\.vortex\.contract\.json|FoALoader\.Tools\.(exe|dll|deps\.json|runtimeconfig\.json)|changelog\.txt|FoALoader\.(security-notes|upload-checklist)\.txt|README_FIRST_EXTRACT_ALL\.txt|BepInEx/(plugins|patchers)/\.foa-loader-keep)$'
}

function Test-PackageMarkerPath([string] $Path) {
    $Path -match '^(?i:BepInEx/(plugins|patchers)/\.foa-loader-keep)$'
}

function Normalize-Relative([string] $Path) {
    $value = $Path.Replace('\', '/')
    if ([string]::IsNullOrWhiteSpace($value) -or $value -match '[:\x00-\x1f]' -or
        $value.StartsWith('/') -or $value -match '(^|/)(\.|\.\.|)(/|$)' -or
        @($value.Split('/') | Where-Object { $_ -match '[. ]$|^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)' }).Count) {
        throw "Unsafe relative path: $Path"
    }
    $value
}

function Resolve-SafePath([string] $Root, [string] $Relative) {
    $relativePath = Normalize-Relative $Relative
    $base = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $path = [IO.Path]::GetFullPath((Join-Path $base $relativePath))
    if (-not $path.StartsWith($base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Path escapes root: $Relative"
    }
    # Inspect every existing ancestor, including the root; never follow junctions.
    $cursor = $path
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            if ((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Reparse points are not supported for migration: $cursor"
            }
        }
        $parent = [IO.Path]::GetDirectoryName($cursor)
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
    $path
}

function Get-Hash([string] $Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Expected a file: $Path" }
    # GUI-launched Windows PowerShell can inherit a PSModulePath containing
    # PowerShell 7 script modules. Hash directly rather than relying on autoload
    # of the Get-FileHash script module in that environment.
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}

function Normalize-Hash([string] $Hash) {
    $value = $Hash -replace '^sha256:', ''
    if ($value -notmatch '^[a-fA-F0-9]{64}$') { throw 'Missing or invalid SHA-256 evidence.' }
    $value.ToLowerInvariant()
}

function Write-DurableJson([string] $Path, [object] $Value) {
    $script:vortexGuard.AssertPath($Path)
    $directory = Split-Path -Parent $Path
    [IO.Directory]::CreateDirectory($directory) | Out-Null
    $pending = Join-Path $directory (([IO.Path]::GetFileName($Path)) + '.' + [Guid]::NewGuid().ToString('N') + '.pending')
    $script:vortexGuard.AssertPath($pending)
    $script:vortexGuard.AssertPath($pending + '.previous')
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Depth 20))
    $stream = [IO.File]::Open($pending, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
    if ([IO.File]::Exists($Path)) { [IO.File]::Replace($pending, $Path, $pending + '.previous') }
    else { [IO.File]::Move($pending, $Path) }
}

function Assert-GameStopped {
    if (@(Get-Process -Name 'Fall of Avalon', 'FallOfAvalon' -ErrorAction SilentlyContinue).Count) {
        throw 'Close Tainted Grail: The Fall of Avalon before backing up, migrating or restoring the loader.'
    }
}

function Assert-Unlocked([object[]] $Entries) {
    foreach ($entry in $Entries) {
        $path = Resolve-SafePath $script:root $entry.path
        $script:vortexGuard.AssertPath($path)
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $handle = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            $handle.Dispose()
        }
    }
}

function Get-Detector {
    & (Join-Path $PSScriptRoot 'Invoke-FoALoaderRuntimeDetector.ps1') -GameRoot $script:root
}

function Assert-BeforeSnapshot([object] $Record) {
    $known = @{}
    foreach ($entry in $Record.entries) {
        $known[$entry.path] = $true
        if ((Get-Hash (Resolve-SafePath $script:root $entry.path)) -ne $entry.beforeHash) {
            throw "Loader changed after backup: $($entry.path). Create and validate a new backup."
        }
    }
    foreach ($directory in @('BepInEx/core', 'dotnet')) {
        $pending = New-Object System.Collections.Generic.Queue[string]
        if (Test-Path -LiteralPath (Resolve-SafePath $script:root $directory)) { $pending.Enqueue($directory) }
        while ($pending.Count) {
            $current = $pending.Dequeue()
            foreach ($item in Get-ChildItem -LiteralPath (Resolve-SafePath $script:root $current) -Force) {
                $relative = "$current/$($item.Name)"
                Resolve-SafePath $script:root $relative | Out-Null
                if ($item.PSIsContainer) { $pending.Enqueue($relative) }
                elseif (-not $known.ContainsKey($relative)) { throw "Unowned runtime file appeared after backup: $relative. Create a new backup after resolving ownership." }
            }
        }
    }
}

function Save-Journal([object] $Journal) {
    Write-DurableJson (Resolve-SafePath $script:root $JournalRelative) $Journal
}

function Read-Backup {
    $journalPath = Resolve-SafePath $script:root $JournalRelative
    if (-not (Test-Path -LiteralPath $journalPath -PathType Leaf)) {
        throw 'No migration backup exists. Select Back Up Loader first.'
    }
    $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
    if ($journal.schemaVersion -ne 'foa-loader-migration-journal-v1' -or
        $journal.id -notmatch '^[a-f0-9]{32}$' -or $journal.deploymentRoot -ine $script:root) {
        throw 'Migration journal identity is invalid or belongs to another game root.'
    }
    $script:backupRoot = Resolve-SafePath $script:root "FoALoader/backups/migration-$($journal.id)"
    $recordPath = Resolve-SafePath $script:backupRoot 'backup.json'
    if ((Get-Hash $recordPath) -ne (Normalize-Hash $journal.recordHash)) { throw 'Backup record hash mismatch.' }
    $record = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json
    if ($record.schemaVersion -ne 'foa-loader-migration-backup-v1' -or $record.id -ne $journal.id -or
        $record.deploymentRoot -ine $script:root -or $record.fromBackend -notin @('Mono','IL2CPP') -or
        $record.toBackend -notin @('Mono','IL2CPP') -or $record.fromBackend -eq $record.toBackend -or
        @($record.entries).Count -eq 0) { throw 'Invalid migration backup identity or entries.' }
    $seen = @{}
    foreach ($entry in $record.entries) {
        $relative = Normalize-Relative $entry.path
        if (-not (Test-RuntimePath $relative) -and $relative -notin @($StateRelative, $TransactionRelative, 'FoALoader.manifest.json') -and
            -not ((Test-SupportPath $relative) -and ($null -eq $entry.beforeHash -or (Test-PackageMarkerPath $relative)) -and $null -ne $entry.afterHash)) {
            throw "Backup attempts to modify a preserved path: $relative"
        }
        if ($seen.ContainsKey($relative)) { throw "Duplicate backup path: $relative" }
        $seen[$relative] = $true
        Resolve-SafePath $script:root $relative | Out-Null
        foreach ($side in @('before', 'after')) {
            $hash = $entry.($side + 'Hash')
            if ($null -ne $hash) {
                $blob = Resolve-SafePath $script:backupRoot "$side/$relative"
                if ((Get-Hash $blob) -ne (Normalize-Hash $hash)) { throw "Backup integrity failed: $side/$relative" }
            }
        }
    }
    $expectedIndex = 0
    foreach ($index in @($journal.touched)) {
        # ConvertFrom-Json returns Int32 in Windows PowerShell and Int64 in
        # PowerShell 7. Accept both integer representations, retaining bounds.
        if (($index -isnot [int] -and $index -isnot [long]) -or $index -lt 0 -or $index -ge @($record.entries).Count) { throw 'Invalid migration journal operation index.' }
        if ($index -ne $expectedIndex) { throw 'Migration journal operations must form a contiguous write-ahead sequence.' }
        $expectedIndex++
    }
    if ($journal.state -eq 'MIGRATED' -and @($journal.touched).Count -ne @($record.entries).Count) { throw 'Completed migration journal is missing operations.' }
    [pscustomobject]@{ journal = $journal; record = $record }
}

function New-Backup {
    $journalPath = Resolve-SafePath $script:root $JournalRelative
    if (Test-Path -LiteralPath $journalPath -PathType Leaf) {
        $previous = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        if ($previous.state -notin @('BACKED_UP', 'VALIDATED', 'ROLLED_BACK', 'MIGRATED')) {
            throw 'An unfinished migration needs recovery. Select Roll Back Loader before creating another backup.'
        }
    }
    $detector = Get-Detector
    if ($detector.runtime -notin @('Mono','IL2CPP') -or $detector.loaderState -notin @('FOA_LOADER_MONO','FOA_LOADER_IL2CPP')) {
        throw "A recognized FoA loader and unambiguous game runtime are required. Found $($detector.runtime) / $($detector.loaderState)."
    }
    if ($detector.runtime -eq $detector.declaredBackend) { throw 'The installed loader already matches the game runtime; no backend migration is needed.' }
    $statePath = Resolve-SafePath $script:root $StateRelative
    $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    if ($state.schemaVersion -ne 'foa-loader-installed-state-v1' -or $state.backend -ne $detector.declaredBackend) {
        throw 'A valid installed-state receipt for the active backend is required.'
    }
    if ([string]::IsNullOrWhiteSpace($PackageRoot)) { throw 'Select the extracted universal package in Package before backing up.' }
    $package = (Resolve-Path -LiteralPath $PackageRoot).Path
    $manifestPath = Resolve-SafePath $package 'FoALoader.universal.manifest.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    if ($manifest.schemaVersion -ne 'foa-universal-loader-manifest-v1' -or $manifest.activationModel -ne 'EXACTLY_ONE_BACKEND_ACTIVE') {
        throw 'A valid universal package manifest is required.'
    }
    $backend = @($manifest.backends | Where-Object { $_.backend -eq $detector.runtime })
    if ($backend.Count -ne 1) { throw 'The detected runtime must select exactly one packaged backend.' }
    $backend = $backend[0]
    $expectedId = if ($detector.runtime -eq 'Mono') { 'mono-bepinex5' } else { 'il2cpp-bepinex6' }
    if ($backend.id -ne $expectedId) { throw 'Unexpected backend identity.' }
    $prefix = "FoALoader/backends/$expectedId/"
    $backendManifestPath = Resolve-SafePath $package ($prefix + 'FoALoader.manifest.json')
    $backendManifest = Get-Content -LiteralPath $backendManifestPath -Raw | ConvertFrom-Json
    if ($backendManifest.schemaVersion -ne 'foa-loader-manifest-v1') { throw 'Invalid backend manifest.' }
    $packageFiles = @{}
    foreach ($file in $manifest.files) {
        $path = Normalize-Relative $file.path
        if ($packageFiles.ContainsKey($path)) { throw "Duplicate package manifest path: $path" }
        $packageFiles[$path] = Normalize-Hash $file.sha256
    }
    if (-not $packageFiles.ContainsKey($prefix + 'FoALoader.manifest.json') -or
        (Get-Hash $backendManifestPath) -ne $packageFiles[$prefix + 'FoALoader.manifest.json']) {
        throw 'Backend manifest is not attested by the universal manifest.'
    }
    $oldOwned = @{}
    foreach ($file in $state.managedFiles) {
        $relative = Normalize-Relative $file.path
        if (-not (Test-RuntimePath $relative)) { continue }
        if ($oldOwned.ContainsKey($relative)) { throw "Duplicate ownership path: $relative" }
        if ($file.ownerClass -notin @('MONO_OWNED','IL2CPP_OWNED','COMMON_OWNED','ADOPTED_LEGACY_OWNED')) {
            throw "Unsupported runtime ownership: $relative"
        }
        $hash = Get-Hash (Resolve-SafePath $script:root $relative)
        if ($hash -ne (Normalize-Hash $file.sha256)) { throw "Owned loader file is missing or modified: $relative. Resolve ownership before migration." }
        $oldOwned[$relative] = $hash
    }
    if (-not $oldOwned.ContainsKey('winhttp.dll') -or -not $oldOwned.ContainsKey('doorstop_config.ini')) {
        throw 'The install receipt must own both winhttp.dll and doorstop_config.ini.'
    }
    # Unknown files in runtime-only directories cannot silently survive a backend switch.
    foreach ($directory in @('BepInEx/core', 'dotnet')) {
        $directoryPath = Resolve-SafePath $script:root $directory
        if (Test-Path -LiteralPath $directoryPath) {
            $pendingDirectories = New-Object System.Collections.Generic.Queue[string]
            $pendingDirectories.Enqueue($directory)
            while ($pendingDirectories.Count) {
                $current = $pendingDirectories.Dequeue()
                foreach ($item in Get-ChildItem -LiteralPath (Resolve-SafePath $script:root $current) -Force) {
                    $relative = "$current/$($item.Name)"
                    Resolve-SafePath $script:root $relative | Out-Null
                    if ($item.PSIsContainer) { $pendingDirectories.Enqueue($relative) }
                    elseif (-not $oldOwned.ContainsKey($relative)) { throw "Unowned runtime file must be reviewed before migration: $relative" }
                }
            }
        }
    }
    $desired = @{}
    foreach ($file in $backendManifest.files) {
        $relative = Normalize-Relative $file.path
        $runtimePath = Test-RuntimePath $relative
        if (-not $runtimePath -and -not (Test-SupportPath $relative)) { continue }
        if ($desired.ContainsKey($relative)) { throw "Duplicate backend payload path: $relative" }
        $source = Resolve-SafePath $package ($prefix + $relative)
        $hash = Normalize-Hash $file.sha256
        if (-not $packageFiles.ContainsKey($prefix + $relative) -or $hash -ne $packageFiles[$prefix + $relative] -or (Get-Hash $source) -ne $hash) {
            throw "Package payload hash mismatch: $relative"
        }
        $destination = Resolve-SafePath $script:root $relative
        if (-not $runtimePath -and (Test-Path -LiteralPath $destination)) {
            $actual = Get-Hash $destination
            if ($actual -eq $hash) { continue }
            $ownedMarker = @($state.managedFiles | Where-Object { (Normalize-Relative $_.path) -eq $relative })
            if (-not (Test-PackageMarkerPath $relative) -or $ownedMarker.Count -ne 1 -or
                $ownedMarker[0].ownerClass -notin @('MONO_OWNED','IL2CPP_OWNED','COMMON_OWNED','ADOPTED_LEGACY_OWNED') -or
                (Normalize-Hash $ownedMarker[0].sha256) -ne $actual) {
                throw "Installed suite file differs from the selected package: $relative. Update the suite from the complete package before backing up."
            }
            $oldOwned[$relative] = $actual
        }
        if ((Test-Path -LiteralPath $destination) -and -not $oldOwned.ContainsKey($relative)) {
            throw "Migration will not overwrite an unowned file: $relative"
        }
        $desired[$relative] = [pscustomobject]@{ source = $source; hash = $hash }
    }
    if (-not $desired.ContainsKey('winhttp.dll') -or -not $desired.ContainsKey('doorstop_config.ini')) { throw 'Incomplete target runtime payload.' }
    $id = [Guid]::NewGuid().ToString('N')
    $script:backupRoot = Resolve-SafePath $script:root "FoALoader/backups/migration-$id"
    $script:vortexGuard.AssertPath($script:backupRoot)
    [IO.Directory]::CreateDirectory($script:backupRoot) | Out-Null
    $desired['FoALoader.manifest.json'] = [pscustomobject]@{ source = $backendManifestPath; hash = Get-Hash $backendManifestPath }
    $ownedRows = @($desired.Keys | Sort-Object | ForEach-Object {
        [pscustomobject]@{ path = $_; ownerClass = if (Test-RuntimePath $_) { if ($detector.runtime -eq 'Mono') { 'MONO_OWNED' } else { 'IL2CPP_OWNED' } } else { 'COMMON_OWNED' }; sha256 = 'sha256:' + $desired[$_].hash }
    })
    # Keep ownership records for untouched files. The transaction never adopts user paths.
    $preservedRows = @($state.managedFiles | Where-Object { -not (Test-RuntimePath (Normalize-Relative $_.path)) -and -not $desired.ContainsKey((Normalize-Relative $_.path)) -and (Normalize-Relative $_.path) -notin @($StateRelative, $TransactionRelative) })
    $newState = [ordered]@{
        schemaVersion = 'foa-loader-installed-state-v1'; package = $manifest.package; version = $manifest.version
        backend = $detector.runtime; backendId = $expectedId; targetGame = $manifest.targetGame; targetRuntime = $backend.runtime
        installedAtUtc = [DateTime]::UtcNow.ToString('o'); transactionId = $id; sourceCommit = $manifest.sourceCommit
        installMode = 'backend-migration'; rollbackPolicy = "FoALoader/backups/migration-$id; use Roll Back Loader"
        managedFiles = @($ownedRows) + $preservedRows + @(
            [pscustomobject]@{ path = $StateRelative; ownerClass = 'COMMON_OWNED'; sha256 = $null },
            [pscustomobject]@{ path = $TransactionRelative; ownerClass = 'COMMON_OWNED'; sha256 = $null })
        managedDirectories = @($state.managedDirectories)
    }
    $newTransaction = [ordered]@{
        schemaVersion = 'foa-loader-transaction-v1'; transactionId = $id; mode = 'Migrate'; state = 'COMPLETED'
        backend = $detector.runtime; previousBackend = $detector.declaredBackend; backup = "FoALoader/backups/migration-$id"
    }
    foreach ($row in @(@{ path = $StateRelative; value = $newState }, @{ path = $TransactionRelative; value = $newTransaction })) {
        $source = Resolve-SafePath $script:backupRoot ('after/' + $row.path)
        Write-DurableJson $source $row.value
        $desired[$row.path] = [pscustomobject]@{ source = $source; hash = Get-Hash $source }
    }
    # Activate the proxy last. Journal ordering is persisted before every file change.
    $paths = @(@($oldOwned.Keys) + @($desired.Keys) | Sort-Object -Unique | Where-Object { $_ -ne 'winhttp.dll' }) + @('winhttp.dll')
    $entries = @($paths | ForEach-Object {
        $target = Resolve-SafePath $script:root $_
        $script:vortexGuard.AssertPath($target)
        [pscustomobject]@{ path = $_; beforeHash = Get-Hash $target; afterHash = if ($desired.ContainsKey($_)) { $desired[$_].hash } else { $null } }
    })
    Assert-Unlocked $entries
    foreach ($entry in $entries) {
        foreach ($side in @('before', 'after')) {
            if ($null -eq $entry.($side + 'Hash')) { continue }
            $destination = Resolve-SafePath $script:backupRoot "$side/$($entry.path)"
            $script:vortexGuard.AssertPath($destination)
            $source = if ($side -eq 'before') { Resolve-SafePath $script:root $entry.path } else { $desired[$entry.path].source }
            [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
            if ($source -ine $destination) { [IO.File]::Copy($source, $destination, $false) }
            if ((Get-Hash $destination) -ne $entry.($side + 'Hash')) { throw "Backup copy verification failed: $($entry.path)" }
        }
    }
    $staged = & (Join-Path $PSScriptRoot 'Invoke-FoALoaderRuntimeDetector.ps1') -GameRoot (Resolve-SafePath $script:backupRoot 'after')
    $expectedState = if ($detector.runtime -eq 'Mono') { 'FOA_LOADER_MONO' } else { 'FOA_LOADER_IL2CPP' }
    if ($staged.loaderState -ne $expectedState) { throw "Staged backend is incomplete or mixed: $($staged.loaderState). Original loader files are unchanged." }
    $record = [ordered]@{
        schemaVersion = 'foa-loader-migration-backup-v1'; id = $id; deploymentRoot = $script:root
        createdAtUtc = [DateTime]::UtcNow.ToString('o'); fromBackend = $detector.declaredBackend; toBackend = $detector.runtime
        packageManifestHash = Get-Hash $manifestPath; entries = $entries
    }
    Assert-BeforeSnapshot $record
    $recordPath = Resolve-SafePath $script:backupRoot 'backup.json'
    Write-DurableJson $recordPath $record
    Save-Journal ([ordered]@{
        schemaVersion = 'foa-loader-migration-journal-v1'; id = $id; deploymentRoot = $script:root
        recordHash = Get-Hash $recordPath; state = 'BACKED_UP'; touched = @(); error = $null
    })
}

function Set-EntryBytes([object] $Entry, [string] $Side) {
    $target = Resolve-SafePath $script:root $Entry.path
    $script:vortexGuard.AssertPath($target)
    $hash = $Entry.($Side + 'Hash')
    if ($null -eq $hash) {
        if (Test-Path -LiteralPath $target -PathType Leaf) { [IO.File]::Delete($target) }
    } elseif ((Get-Hash $target) -ne $hash) {
        $source = Resolve-SafePath $script:backupRoot "$Side/$($Entry.path)"
        $work = Resolve-SafePath $script:backupRoot ('work/' + [Guid]::NewGuid().ToString('N'))
        $script:vortexGuard.AssertPath($work)
        $script:vortexGuard.AssertPath($work + '.previous')
        [IO.Directory]::CreateDirectory((Split-Path -Parent $work)) | Out-Null
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        [IO.File]::Copy($source, $work, $false)
        if ((Get-Hash $work) -ne $hash) { throw "Staged restore/deploy hash mismatch: $($Entry.path)" }
        if ([IO.File]::Exists($target)) { [IO.File]::Replace($work, $target, $work + '.previous') }
        else { [IO.File]::Move($work, $target) }
    }
    if ((Get-Hash $target) -ne $hash) { throw "Written file verification failed: $($Entry.path)" }
}

function Restore-Backup([object] $Backup) {
    $journal = $Backup.journal
    $entries = @($Backup.record.entries)
    # Refuse the whole restore before changing anything if a post-migration edit
    # would be lost. An interrupted restore can safely resume from either hash.
    foreach ($index in @($journal.touched)) {
        $entry = $entries[$index]
        $actual = Get-Hash (Resolve-SafePath $script:root $entry.path)
        if ($actual -ne $entry.beforeHash -and $actual -ne $entry.afterHash) {
            throw "Rollback preserved a subsequently modified file: $($entry.path). Resolve the conflict and retry."
        }
    }
    Assert-Unlocked @($journal.touched | ForEach-Object { $entries[$_] })
    $journal.state = 'ROLLING_BACK'; Save-Journal $journal
    try {
        foreach ($index in @($journal.touched | Sort-Object -Descending)) { Set-EntryBytes $entries[$index] 'before' }
        $journal.state = 'ROLLED_BACK'; Save-Journal $journal
    } catch {
        $journal.state = 'RECOVERY_REQUIRED'; $journal.error = $_.Exception.Message; Save-Journal $journal
        throw
    }
}

try {
    $script:root = (Resolve-Path -LiteralPath $DeploymentRoot).Path.TrimEnd('\', '/')
    $script:vortexGuard = New-Object FoALoader.Integration.DeploymentGuard($script:root)
    # Validate the complete mutation footprint before creating a lock or backup.
    $guardPaths = @($StateRelative, $TransactionRelative, $JournalRelative, 'FoALoader/state/FoALoader.migration.lock')
    $receiptPath = Join-Path $script:root $StateRelative
    if (Test-Path -LiteralPath $receiptPath -PathType Leaf) {
        $receipt = Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
        $guardPaths += @($receipt.managedFiles | Where-Object { (Test-RuntimePath $_.path) -or (Test-SupportPath $_.path) } | ForEach-Object { $_.path })
    }
    foreach ($path in $guardPaths) { $script:vortexGuard.AssertPath((Resolve-SafePath $script:root $path)) }
    Assert-GameStopped
    $lockPath = Resolve-SafePath $script:root 'FoALoader/state/FoALoader.migration.lock'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $lockPath)) | Out-Null
    $lockStream = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    if ($Mode -eq 'Backup') {
        New-Backup
        $summary = "Loader backup created at $script:backupRoot. Select Validate Backup next."
    } else {
        $backup = Read-Backup
        $journal = $backup.journal
        if ($Mode -eq 'ValidateBackup') {
            if ($journal.state -notin @('BACKED_UP','VALIDATED')) { throw 'This transaction has already started. Use Roll Back Loader for recovery.' }
            Assert-BeforeSnapshot $backup.record
            # Rehearse restoration from the backup on the same volume, without
            # touching active files. Both backup hashes and copied bytes must pass.
            foreach ($entry in $backup.record.entries) {
                if ($null -eq $entry.beforeHash) { continue }
                $destination = Resolve-SafePath $script:backupRoot ('rehearsal/' + $entry.path)
                $script:vortexGuard.AssertPath($destination)
                [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
                [IO.File]::Copy((Resolve-SafePath $script:backupRoot ('before/' + $entry.path)), $destination, $true)
                if ((Get-Hash $destination) -ne $entry.beforeHash) { throw "Rollback rehearsal failed: $($entry.path)" }
            }
            $journal.state = 'VALIDATED'; Save-Journal $journal
            $summary = "Backup and restoration rehearsal passed. Select Migrate Backend to switch $($backup.record.fromBackend) to $($backup.record.toBackend)."
        } elseif ($Mode -eq 'Rollback') {
            if (-not $ConfirmRollback) { throw 'Rollback requires explicit confirmation (-ConfirmRollback).' }
            if ($journal.state -notin @('MIGRATING','MIGRATED','ROLLING_BACK','RECOVERY_REQUIRED','ROLLED_BACK')) { throw 'Migration has not started; the original loader is unchanged.' }
            Restore-Backup $backup
            $summary = "Original $($backup.record.fromBackend) loader files restored and hashes verified. The game branch and user plugins are unchanged."
        } else {
            if (-not $ConfirmMigration) { throw 'Migration requires explicit confirmation (-ConfirmMigration).' }
            if ($journal.state -ne 'VALIDATED') { throw 'Select Back Up Loader, then Validate Backup before migrating.' }
            $detector = Get-Detector
            if ($detector.runtime -ne $backup.record.toBackend -or $detector.declaredBackend -ne $backup.record.fromBackend -or
                $detector.loaderState -notin @('FOA_LOADER_MONO','FOA_LOADER_IL2CPP')) { throw 'Runtime or loader identity changed after backup. Create a new backup.' }
            Assert-BeforeSnapshot $backup.record
            Assert-Unlocked $backup.record.entries
            $journal.state = 'MIGRATING'; Save-Journal $journal
            try {
                $entries = @($backup.record.entries)
                for ($index = 0; $index -lt $entries.Count; $index++) {
                    Assert-GameStopped
                    $journal.touched = @($journal.touched) + @($index)
                    Save-Journal $journal
                    Set-EntryBytes $entries[$index] 'after'
                    if ($SimulateFailureAfterPath -and $entries[$index].path -ieq $SimulateFailureAfterPath.Replace('\','/')) {
                        throw "Simulated migration failure after $SimulateFailureAfterPath"
                    }
                }
                $after = Get-Detector
                $expectedState = if ($backup.record.toBackend -eq 'Mono') { 'FOA_LOADER_MONO' } else { 'FOA_LOADER_IL2CPP' }
                if ($after.loaderState -ne $expectedState -or $after.runtime -ne $backup.record.toBackend) { throw "Post-migration loader validation failed: $($after.loaderState)." }
                $journal.state = 'MIGRATED'; Save-Journal $journal
                $summary = "$($backup.record.toBackend) loader installed and file/detector checks passed. Run Game Check next. Plugins and configuration were preserved; plugin compatibility needs a separate check."
            } catch {
                $failure = $_.Exception.Message
                try {
                    # Re-read and hash the persisted backup before restoring it.
                    Restore-Backup (Read-Backup)
                } catch {
                    $journal.state = 'RECOVERY_REQUIRED'; $journal.error = "$failure; rollback: $($_.Exception.Message)"; Save-Journal $journal
                    throw "Migration failed; recovery is required. $($journal.error). Backup: $script:backupRoot"
                }
                throw "Migration failed and original loader files were restored: $failure"
            }
        }
    }
    $result = [pscustomobject]@{ status = 'PASS'; mode = $Mode; summary = $summary; backupPath = $script:backupRoot; vortex = $script:vortexGuard.State; findings = @() }
} catch {
    $message = $_.Exception.Message
    $result = [pscustomobject]@{
        status = 'FAIL'; mode = $Mode; summary = $message; backupPath = $script:backupRoot
        findings = @([pscustomobject]@{ severity = 'Error'; code = 'MIG-001'; stage = $Mode; path = $DeploymentRoot; message = $message })
    }
} finally {
    if ($null -ne $lockStream) { $lockStream.Dispose() }
}
if ($AsJson) { $result | ConvertTo-Json -Depth 8 } else { $result }
if ($result.status -eq 'FAIL' -and -not $NoThrow) { throw $result.summary }
