# PowerShell Script Reference

## Execution Security Model

The scripts are deliberately shipped as readable `.ps1` files. They are not embedded, encrypted, obfuscated, converted to Base64, or extracted to a temporary directory at launch.

Desktop execution follows this path:

```text
FoALoader.Tools.exe
  -> ToolProcess
  -> require -File and reject -Command / -EncodedCommand
  -> resolve %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe
  -> verify every .ps1 in the selected script directory
     against FoALoader.Tools.Security.TrustedScripts.json
     embedded in FoALoader.Tools.dll
  -> start hidden, non-interactive PowerShell with redirected output
```

Before PowerShell starts, `EmbeddedScriptIntegrity.VerifyDirectory`:

1. Requires the invoked path to exist and end in `.ps1`.
2. Enumerates every top-level `.ps1` in that helper directory.
3. Refuses any script name absent from the embedded trust manifest.
4. Computes SHA-256 for every script and refuses a digest mismatch.
5. Refuses an invoked script not named in the manifest.

This guard protects desktop-tool execution. Direct PowerShell or Vortex execution is outside the compiled guard, so verify the release ZIP SHA-256 first.

## Shipped At The Universal Root

| Script | Purpose | File-changing behavior |
| --- | --- | --- |
| `Invoke-FoALoaderRuntimeDetector.ps1` | Classifies the game runtime, installed loader, declared backend, and permitted next action. | Read-only. May emit JSON to stdout or a caller-selected report path. |
| `Invoke-FoAUniversalLoaderInstaller.ps1` | Selects one packaged backend from detector evidence and performs supported deploy, validation, repair, or state actions. | Mutating actions stage and copy selected loader-owned files, preserve user/foreign paths, and write manifests, installed-state, transaction, backup, and report evidence. Refuses mixed, custom, unknown, or unsafe migration states. |
| `Test-FoAUniversalLoaderPackageLayout.ps1` | Validates the inactive universal package, backend payloads, versions, manifests, scripts, and activation rules. | Test output only under a caller-selected work directory. It does not deploy into a game. |
| `Test-FoALoaderRuntimeDetectorFixtures.ps1` | Builds synthetic fixtures for every detector state and checks expected classification/action. | Test fixture output only under repository `bin`; it does not inspect or change a real game. |

The same four universal scripts are included with the IL2CPP backend so that an extracted backend retains its detector and package-validation tools.

## Shipped With The Mono Backend

| Script | Purpose | File-changing behavior |
| --- | --- | --- |
| `Invoke-FoALoaderRuntimeDetector.ps1` | Shared runtime and loader-state detector. | Read-only except optional report output. |
| `Invoke-FoAUniversalLoaderInstaller.ps1` | Shared one-backend deployment front door. | Same guarded installer behavior described above. |
| `Invoke-FoAMonoLoaderInstaller.ps1` | Mono-specific Check, Deploy, Repair, Unblock, OrganizeLogs, CleanDiagnostics, and Uninstall workflow. | Only mutating modes change manifest-scoped loader files, loader state/backups, Mark-of-the-Web streams, or loader-owned diagnostics. It does not claim ownership of arbitrary plugins/configs. |
| `Invoke-FoAMonoLoaderDiagnostics.ps1` | Orchestrates deployment, package, plugin, log, signing, and support-bundle checks. | Writes reports and may invoke explicitly selected repair/support actions; diagnostics alone do not silently deploy. |
| `Verify-FoAMonoLoaderPackage.ps1` | Checks package identity, PE architecture, manifests, file hashes, layout, helper scripts, and expected runtime-file policy. | Read-only except optional JSON report output. |
| `Test-FoAMonoLoaderDeployment.ps1` | Checks a game root against loader manifests, Doorstop configuration, state, and expected files. | Read-only except report output. |
| `Test-FoAMonoLoaderPlugins.ps1` | Inventories plugin assemblies and compatibility using Mono.Cecil metadata inspection. | Does not reflection-load or execute plugin assemblies. Writes inventory reports only. |
| `Test-FoAMonoLoaderLogDiagnostics.ps1` | Parses BepInEx and Doorstop logs for known startup, type-load, plugin, and runtime failures. | Read-only except report output. |
| `Test-FoALoaderSigningReadiness.ps1` | Reports Authenticode status and hashes for release-sensitive executables and DLLs. | Read-only except report output. |
| `Resolve-FoAMonoLoaderDuplicatePlugins.ps1` | Detects duplicate plugin identities and provides preview/apply resolution. | Preview is read-only. Apply moves only selected extra duplicate DLLs into loader quarantine and writes a receipt; it does not delete them. |
| `Manage-FoAMonoLoaderPluginQuarantine.ps1` | Lists quarantined plugins and restores an explicitly selected item. | Restore moves the selected quarantined DLL back only when the destination is safe; it refuses overwrite conflicts and records the operation. |
| `New-FoAMonoLoaderSupportBundle.ps1` | Creates a support ZIP containing redacted loader state, reports, inventories, and relevant logs. | Writes a support bundle under the loader support area. It excludes raw plugin DLL payloads and redacts machine-specific paths where supported. |

## Source-Only Test Harnesses

These scripts are present in the source repository for build and regression validation but are not shipped as operational helpers in the release root or backend script folders:

| Script | Purpose |
| --- | --- |
| `Test-FoAMonoLoaderFailureInjection.ps1` | Exercises rollback and failure paths against controlled test roots. |
| `Test-FoAMonoLoaderInstallerIntegration.ps1` | Runs installer state transitions against generated integration fixtures. |
| `Test-FoAMonoLoaderPackageLayout.ps1` | Enforces Mono package layout, security declarations, tool metadata, and expected script inventory. |
| `Test-FoAMonoLoaderReleaseGate.ps1` | Aggregates package, installer, diagnostics, integrity, startup, and release artifact checks. |

`Add-Type` appears only in test/inspection code that creates controlled fixtures or reads native details. It is not used to download or inject a runtime payload.

## Why Some Scripts Mutate Files

A loader installer must place or repair the selected BepInEx/Doorstop files beside the game. Mutation is limited to explicit installer, repair, unblock, log-organization, quarantine, duplicate-resolution, support-bundle, and uninstall actions.

The design uses these controls:

- Detector first, mutation second.
- Exactly one selected backend.
- Fail closed on unknown, mixed, custom, or partial states.
- Manifest-scoped file ownership rather than deleting the whole `BepInEx` directory.
- Transaction and installed-state receipts.
- Backups before replacing supported owned/adopted files.
- Quarantine by move with a receipt instead of deletion.
- Explicit action modes; diagnostics and preview modes do not silently repair.
- Package hashes and an archive-level attestation.

## Intentionally Absent Behavior

The production helper scripts do not:

- download code or payloads from the internet
- execute text with `Invoke-Expression`
- run PowerShell command strings or encoded commands
- modify Microsoft Defender settings
- install services, scheduled tasks, shell extensions, or startup entries
- collect credentials, browser data, tokens, or unrelated user documents
- contact an analytics, telemetry, licensing, or update endpoint
- execute plugin assemblies during inventory
- delete all of `BepInEx`, `plugins`, `config`, `cache`, or generated IL2CPP interop content

## Review Locations

| Review target | Source location |
| --- | --- |
| All PowerShell sources | `scripts/foa-loader/*.ps1` |
| Desktop process launcher and integrity guard | `FoALoader.Tools/Program.cs`, `ToolProcess` and `EmbeddedScriptIntegrity` classes |
| Embedded trusted-script digests | `FoALoader.Tools/TrustedScripts.json` |
| Embedded-resource declaration | `FoALoader.Tools/FoALoader.Tools.csproj` |
| Package composition and upstream pinning | `build.cake` |
| Mod-manager command contract | `scripts/foa-loader/FoALoader.vortex.contract.json` |
| Runtime/upstream evidence | `docs/FOA_IL2CPP_RUNTIME_AND_BEPINEX6_SELECTION.md` and `docs/evidence/*.json` |

