# Vortex deployment recognition

Select **Vortex & Links** in FoA Loader Tools after selecting the game root. The
report identifies Vortex deployment records, mod names, deployment methods,
staging paths and Windows links. It is also available without the desktop UI:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File FoALoader/scripts/Get-FoALoaderVortexState.ps1 -DeploymentRoot 'D:\Games\Fall of Avalon' -AsJson
```

## Behaviour

The inspector reads `vortex.deployment.json` and typed
`vortex.deployment.<type>.json` records in the game root and physical directories
under `BepInEx`, `FoALoader` and `dotnet`. Inactive backend payloads and migration
backups are excluded. It does not traverse junctions or directory symlinks.
It does not search for a running Vortex process or infer ownership merely because
Vortex is installed.

Hardlink identity is checked using the Windows volume serial number, file index
and link count. Symlink targets are resolved separately. A manifest claim remains
protected when its file is missing or its current identity differs from staging;
move deployments therefore remain protected even though the deployed file looks
like an ordinary file. The report distinguishes a recorded claim from verified
link identity. Missing metadata never proves that an observed link is unmanaged.

Universal plan/deploy, Mono deploy/repair/uninstall, migration and rollback check
their destination paths before writes. These operations refuse Vortex-recorded
destinations, hardlinked files and paths through reparse points. Backup and
transaction records receive the same protection. Unblock preserves shared files'
Zone.Identifier streams; log cleanup, duplicate quarantine, plugin restore,
startup report quarantine and the Skip Intro action also guard the paths they
change. Unrelated Vortex plugins can coexist with a private loader. A layout
containing only Vortex-recorded plugins is not counted as an installed loader.

If a loader file is owned by Vortex, disable the affected loader mod and purge
its deployment in Vortex, then refresh the report before using the suite to
install or migrate a private loader. Keep deployment, purge and profile switches
idle during suite operations. The suite does not edit Vortex profiles, staging
files, deployment manifests or `.vortex_lnk` move markers, and does not transfer
ownership automatically. Existing stock-loader adoption and universal repair
limitations still apply: universal Repair remains the existing read-only Plan
action, while the Mono installer provides transactional repair.

## Evidence and scope ledger

This document describes the implementation and points to evidence; it is not a
research promotion or a live-game compatibility certification.

| Source / narrow locator | What it supports | Limit |
| --- | --- | --- |
| Current user request: recognise Vortex and account for its symlinks; subsequent “what get on with it” | Vortex work in the existing nested checkout, proceeding past the previously reported parent routing mismatch | No branch changes, merge, protected project edits or live game mutation |
| Parent `../AGENTS.md`, Repository Mutation and Pull Request Boundary; Required Workflow | Scoped local source changes, verification and commit on the existing authorised ref | The branch name itself is not evidence of compatibility |
| Parent `../documents/process/validation/validation-matrix.md`, Levels 1–2 and proof-lane separation | Build, filesystem fixtures, package and UI checks | Does not prove game runtime or plugin compatibility |
| [Vortex IDeploymentManifest](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/mod_management/types/IDeploymentManifest.ts), interface fields | Version, instance, method, staging path, target path and deployed file records | Optional fields may be absent |
| [Vortex activationStore](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/mod_management/util/activationStore.ts), CURRENT_VERSION, getManifestName, save/load activation; missing/outdated manifest comment | Version 1 JSON names, typed manifests, backup formats and limits of absent metadata | Staging msgpack backups are not parsed by this inspector |
| [Vortex LinkingDeployment](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/mod_management/LinkingDeployment.ts), activate, isDeployed, externalChanges, deployFile/removeDeployedFile | Destination = deployment root / optional target / relPath; source = staging / source / relPath | Does not establish current local deployment state |
| [Hardlink activator](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/hardlink_activator/index.ts), isLink/purgeLinks | Vortex identifies shared file identity and link count | A link by itself does not identify its manager |
| [Symlink activator](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/symlink_activator/index.ts), linkFile/isLink/unlinkFile | Symlink target semantics and elevated method compatibility | Windows symlink creation requires suitable privilege/settings |
| [Move activator](https://github.com/Nexus-Mods/Vortex/blob/ca92ee9fba915f1e77a69bcdc52982f461191baf/src/renderer/src/extensions/move_activator/index.ts), linkFile/unlinkFile | Move deployment places an ordinary file in the game and keeps a staging `.vortex_lnk` marker | Recognition here relies on the game-side manifest; no marker recovery is attempted |
| [Microsoft hardlinks and junctions](https://learn.microsoft.com/en-us/windows/win32/fileio/hard-links-and-junctions); [GetFileInformationByHandle](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getfileinformationbyhandle); [GetFinalPathNameByHandleW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getfinalpathnamebyhandlew) | Shared hardlink bytes, Windows identity and final path APIs | Preflight and rechecks cannot eliminate every concurrent filesystem race |
| Installed FoA Vortex extension 1.4.0, `index.js` lines 34–49, 60–78, 186–198 | Game ID `taintedgrailthefallofavalon`, `BepInEx/plugins` default target, BepInEx integration registrations | Read-only inspection of this installed extension, not proof of every extension/version |
| `scripts/foa-loader/FoALoader.Vortex.cs`, WindowsLinks / VortexDeployment / DeploymentGuard; `Test-FoALoaderVortex.ps1` | Shared desktop/Windows PowerShell implementation and reproducible filesystem cases | Synthetic Windows fixtures; no game launch |

## Validation and remaining limits

Run `scripts/foa-loader/Test-FoALoaderVortex.ps1` on Windows. It creates a fresh
repository-local fixture directory, preserving prior evidence. It tests hardlinks,
symlinks (including broken targets), junctions, malformed/stale manifests, default
and typed manifests, UTF-8 BOM, target subdirectories, path escapes, redeploy/purge,
plugin coexistence and installer/migration ownership refusal. The desktop build,
existing migration/detector/package suites and command rail checks cover integration.

On the current machine, both sandboxed and unsandboxed symlink creation returned
Windows error 1314 (`ERROR_PRIVILEGE_NOT_HELD`). The explicit
`-SkipSymbolicLinks` run reports `PASS_WITH_SKIPS`, never a full pass. Real symlink
and broken-symlink cases still need a host permitted to create them. Hardlink and
junction cases run without that privilege. Live Vortex deployment/purge and game
launch have not been exercised by these synthetic checks.

Next researched task: run the unskipped link suite on a symlink-capable Windows
host, then validate a disposable FoA installation through actual Vortex
deploy/purge/profile changes before claiming live interoperability.
