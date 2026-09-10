# FoA Mono Loader

This fork is the Tainted Grail: The Fall of Avalon Mono loader track. Phase 1 keeps the BepInEx v5 plugin API intact and hardens the loader package around upstream BepInEx 5.4.23.5 and UnityDoorstop 4.5.0.

## Baseline

- BepInEx: 5.4.23.5
- UnityDoorstop: 4.5.0 official Windows verbose build
- Runtime: Windows x64 Unity Mono
- Doorstop target: `BepInEx\core\BepInEx.Preloader.dll`
- Doorstop output redirection: `redirect_output_log = true`
- Doorstop disable-switch handling: `ignore_disable_switch = true`
- Doorstop Mono search path override: `dll_search_path_override = BepInEx\core`

The current FoA Mono mod ecosystem expects the v5 assembly surface, especially `BepInEx.dll`, `BepInPlugin`, and `BaseUnityPlugin`. Do not migrate this loader track to BepInEx 6 without a separate compatibility plan.

## Phase 1 Guarantees

- The `win_x64` loader package includes `BepInEx\core`, `BepInEx\plugins`, and `BepInEx\patchers`.
- The `win_x64` loader package includes `FoALoader.manifest.json`.
- The manifest records package identity, FoA loader version, BepInEx version, Doorstop version, source commit, and SHA-256 hashes for packaged files.
- The manifest records required package directories so installer repair/deploy can recreate empty `BepInEx\plugins` and `BepInEx\patchers` directories.
- The `BepInEx\plugins` and `BepInEx\patchers` directories contain manifest-attested `.foa-loader-keep` placeholders so zip extraction preserves the directories.
- The package includes helper PowerShell scripts under `FoALoader\scripts`, not loose in the game/package root.
- The package includes `FoALoader\scripts\Verify-FoAMonoLoaderPackage.ps1` for file layout, hash, Doorstop config, x64 proxy, mixed-version, and Zone.Identifier checks.
- The package includes `FoALoader\scripts\Test-FoAMonoLoaderPlugins.ps1` for plugin DLL inventory, Zone.Identifier, duplicate identity, and missing-reference checks.
- The package includes `FoALoader\scripts\Resolve-FoAMonoLoaderDuplicatePlugins.ps1` for guided duplicate GUID/assembly quarantine under `FoALoader\quarantine\plugins`.
- The package includes `FoALoader\scripts\Test-FoAMonoLoaderLogDiagnostics.ps1` for deterministic `BepInEx\LogOutput.log` rule diagnostics.
- The package includes `FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1` for current unsigned-development and future signed-release Authenticode checks.
- The package includes `FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1` for redacted support bundles under `FoALoader\support-bundles`.
- The package includes `FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1` for one-shot health, package, plugin, log, and support-bundle diagnostics.
- The package includes `FoALoader.Tools.exe` plus `FoALoader.Tools.dll`, `.deps.json`, and `.runtimeconfig.json`, a framework-dependent Windows desktop repair/validation tool targeting `net8.0-windows` and the installed Microsoft Windows Desktop runtime.
- The desktop tool embeds its Dark Fantasy UI images and theB0yys teal logo into the desktop tool assembly; the package must not expose loose `FoALoader.Tools.assets` image files.
- Full diagnostics writes both JSON and human-readable text summaries, including `FoALoaderDiagnostics_latest.txt`.
- The package includes `FoALoader.upload-checklist.txt`, `FoALoader.security-notes.txt`, and `README_FIRST_EXTRACT_ALL.txt` for upload hosts and users launching the desktop tool from the extracted package.
- The release zip has a `.sha256` sidecar and `.attestation.json` record for archive-level verification.
- The preloader writes `FoALoader\logs\bootstrap\FoALoader.bootstrap.log` before normal BepInEx logging is guaranteed.
- The Windows native Doorstop proxy is the official verbose build and writes `doorstop_<tick>.log` before managed BepInEx diagnostics can run.

## Phase 2 Failure Injection

`Test-FoAMonoLoaderFailureInjection.ps1` mutates repo-local copies of the built `win_x64` package under `bin\foa-loader-failure-injection` and asserts that the validator reports the expected earliest failure stage. Covered cases include missing/corrupt `winhttp.dll`, invalid `doorstop_config.ini`, missing/stale/mixed preloader core files, and injected preloader exception diagnostics.

## Phase 3 Installer Health

The desktop **Vortex & Links** action now reads Vortex deployment records and
reports hardlinks, symlinks and junctions. Loader mutations preserve linked or
Vortex-owned files; unrelated Vortex plugins can coexist with a private loader.
See [Vortex deployment recognition](FOA_VORTEX_INTEGRATION.md) for ownership
conflicts, supported operations, source references and validation limits.

`FoALoader\scripts\Test-FoAMonoLoaderDeployment.ps1` is packaged with `win_x64` and is the installer/Vortex health entry point. It reads `FoALoader.manifest.json`, verifies deployed file hashes through `FoALoader\scripts\Verify-FoAMonoLoaderPackage.ps1`, allows expected runtime-generated logs/configs, and reports `healthState` as structured JSON.

`FoALoader.vortex.contract.json` describes the installer contract. It explicitly marks `BepInEx-directory-presence` as a disallowed health signal; installers must treat the manifest/hash/doorstop/proxy checks as the deploy signal instead.

Runtime health also understands native `doorstop*.log` output. A native log with disable, missing target, IAT hook, assembly load, or entrypoint errors reports `NATIVE_BOOTSTRAP_REPORTED_ERROR`. A native log with no managed FoA bootstrap marker or BepInEx chainloader log reports `NATIVE_PROXY_ONLY` as a warning, which means the proxy ran but the managed loader has not been proven.

`FoALoader\scripts\Invoke-FoAMonoLoaderInstaller.ps1` is the package-local adapter for installers that do not embed a full Vortex extension. It calls the deployment health script, writes `FoALoader\logs\installer\FoALoader.installer.log`, emits JSON for UI/log consumers, and supports `Check`, `Repair`, `Deploy`, `Unblock`, `OrganizeLogs`, `CleanDiagnostics`, and `Uninstall` modes. Repair/deploy copies only files listed in `FoALoader.manifest.json` from a package source into the deployment root through a transaction: existing files are replaced through `System.IO.File.Replace`, new files are staged first, and failures trigger rollback. Successful repair/deploy writes ownership state to `FoALoader\state\FoALoader.installed-state.json` and last-operation evidence to `FoALoader\state\FoALoader.last-transaction.json`. Safe uninstall reads that ownership state and removes only matching loader-owned files, preserving modified files, user plugins, and non-empty plugin folders. Repair, deploy, and unblock remove `Zone.Identifier` alternate data streams so downloaded plugin DLLs are not left in a Windows-blocked state. `CleanDiagnostics` archives old root logs, stale timestamped reports, old support bundles, and excess Doorstop logs under `FoALoader\archives\diagnostics` while preserving plugins, configs, latest report aliases, and the newest support bundle. A missing deployment root reports `FOA-001` instead of creating a new directory.

`FoALoader.Tools.exe` is the user-facing desktop adapter over the same contract. It provides full diagnostics, validate, repair, deploy, unblock, package-verify, plugin-inventory, guided duplicate-plugin resolution, quarantine-manager restore, log-diagnostics, support-bundle, organize-logs, clean-diagnostics, run-game loader check, signing-status, log-folder, report-folder, support-bundle-folder, and latest release-gate evidence actions without requiring users to invoke PowerShell directly. It also includes an in-app report viewer with tabs for command output, the latest diagnostics summary, plugin inventory, duplicate resolver output, quarantine manager output, plugin compatibility summary, log diagnostics, package health, signing readiness, and loader check output, plus a one-click copy action for the latest support bundle path. The tool embeds the Dark Fantasy UI PNGs and theB0yys teal logo as .NET resources in `FoALoader.Tools.dll`, so release packages ship the normal framework-dependent desktop files without a loose UI asset directory.

## Polish Utilities

FoA Mono Loader owns two diagnostic areas: `FoALoader\logs` and `FoALoader\reports`.

- Installer wrapper logs live at `FoALoader\logs\installer\FoALoader.installer.log`.
- Managed bootstrap diagnostics live at `FoALoader\logs\bootstrap\FoALoader.bootstrap.log`.
- Emergency preloader exception logs live at `FoALoader\logs\bootstrap\preloader_*.log`.
- Doorstop and Unity redirected logs are organized under `FoALoader\logs\doorstop\doorstop*.log` and `FoALoader\logs\doorstop\output_log*.txt`.

The organizer recognizes legacy root-level `FoALoader.installer.log`, `FoALoader.bootstrap.log`, `preloader_*.log`, `doorstop*.log`, and `output_log*.txt` files and moves only those known log files into category folders. `Clean Diagnostics` archives the same root-level Doorstop backlog plus stale organized Doorstop spam under `FoALoader\archives\diagnostics`. `BepInEx\LogOutput.log` remains in the BepInEx-owned path because existing tools and mods expect it there.

Report files live under:

- `FoALoader\reports\plugin-inventory` for plugin inventory JSON/CSV reports.
- `FoALoader\reports\duplicate-resolver` for duplicate plugin resolver JSON/text reports.
- `FoALoader\reports\log-diagnostics` for deterministic BepInEx log diagnostics JSON/text reports.
- `FoALoader\reports\diagnostics` for full diagnostics JSON reports and text summaries.

## Support Utilities

`Test-FoAMonoLoaderPlugins.ps1` scans `BepInEx\plugins` and reports:

- plugin DLL paths, file sizes, SHA-256 hashes, assembly names, and assembly versions;
- `Zone.Identifier` streams that can block downloaded plugins;
- duplicate managed assembly names and duplicate `BepInPlugin` GUIDs;
- missing referenced assemblies after checking BepInEx core, plugin folders, and the game managed assembly folder when present.

The plugin inventory does not copy or execute plugin DLLs.

With `-WriteReport`, plugin inventory writes timestamped JSON and CSV files plus `FoALoaderPluginInventory_latest.json` and `FoALoaderPluginInventory_latest.csv` under `FoALoader\reports\plugin-inventory`.

`Resolve-FoAMonoLoaderDuplicatePlugins.ps1` consumes the plugin inventory `compatibilitySummary`, lists duplicate `BepInPlugin` GUID and duplicate assembly-name groups, chooses one survivor by existing file, newest write time, size, then path, and previews the files it would quarantine. It only considers files under `BepInEx\plugins`; with `-Apply`, it moves extra copies to `FoALoader\quarantine\plugins\<timestamp>` and leaves plugin configs alone. With `-WriteReport`, it writes timestamped JSON/text files plus `FoALoaderDuplicateResolver_latest.json` and `FoALoaderDuplicateResolver_latest.txt` under `FoALoader\reports\duplicate-resolver`.

`Test-FoAMonoLoaderLogDiagnostics.ps1` reads `BepInEx\LogOutput.log` without executing plugins and reports deterministic runtime-log evidence. A clean package that has never launched reports `LOG_NOT_RUN`. Runtime evidence with no BepInEx log reports `FOA-LDR-01`; common plugin/runtime patterns report codes such as `FOA-PLG-04`, `FOA-PLG-05`, `FOA-LOG-01`, `FOA-ENV-02`, and `FOA-CFG-01`. With `-WriteReport`, it writes timestamped JSON/text reports plus `FoALoaderLogDiagnostics_latest.json` and `FoALoaderLogDiagnostics_latest.txt` under `FoALoader\reports\log-diagnostics`.

`FoALoader\scripts\Invoke-FoAMonoLoaderDiagnostics.ps1` runs deployment health, package verification, plugin inventory with report output, log diagnostics with report output, and support-bundle creation. It writes `FoALoaderDiagnostics_<timestamp>.json`, `FoALoaderDiagnostics_latest.json`, `FoALoaderDiagnostics_<timestamp>.txt`, and `FoALoaderDiagnostics_latest.txt` under `FoALoader\reports\diagnostics`, then returns `diagnosticsState`, report paths, summary paths, plugin report paths, log diagnostics report paths, support-bundle path, component summaries, and findings. The text summary is for users who just need status, component state, findings, and artifact paths without reading JSON.

The desktop report viewer reads `FoALoaderDiagnostics_latest.txt`, `FoALoaderDiagnostics_latest.json`, `FoALoaderPluginInventory_latest.json`, `FoALoaderDuplicateResolver_latest.*`, and `FoALoaderLogDiagnostics_latest.*` from the selected deployment root. The main window exposes compact report-page launcher buttons for command output, diagnostics summary, plugin inventory, plugin compatibility, duplicate resolver, quarantine manager, log diagnostics, package health, signing readiness, and loader check output. Each button opens the full-size report reader directly on that page instead of rendering a cramped embedded report strip. `View Gate Evidence` opens the latest release-gate report-page PNG folder `desktop-tool-report-page-navigation-regression.pages` and JSON summary `desktop-tool-report-page-navigation-regression.json` when those evidence files exist under `bin\foa-loader-release-gate\evidence`. The top-level health dashboard summarizes `Loader`, `Package`, `Plugins`, and `Logs` as `PASS`, `WARN`, or `FAIL`, with guided buttons for diagnostics, package verification, plugin inventory, and log diagnostics. `Package Health` combines manifest identity, component versions, latest diagnostics component status, findings, and the latest support bundle path. `Copy Bundle Path` uses the most recent command output, latest diagnostics JSON, or newest `FoALoaderSupport_*.zip` under `FoALoader\support-bundles`.

`Run Game Check` launches FoA, waits briefly, inspects the running process for the local `winhttp.dll`, and reads Doorstop, bootstrap, and `BepInEx\LogOutput.log` evidence. The report tab includes `Loader entered process: YES/NO` so users can distinguish native injection failure from later preloader or plugin failures.

`Plugin Compatibility` groups plugin inventory evidence into missing dependencies, duplicate plugin IDs, duplicate assembly names, blocked files, metadata read failures, and a top-10 risky plugin list. The inventory JSON also includes `compatibilitySummary` for support bundles and external installers. Plugin inventory reads managed metadata through the packaged `BepInEx\core\Mono.Cecil.dll` when available, so `netstandard` runtime references do not create false `PLG-001` metadata warnings. The desktop `Resolve Duplicates` action previews duplicate GUID/assembly groups and asks before moving any extra DLL into `FoALoader\quarantine\plugins`.

`Signing Readiness` is a visible unsigned-development versus future signed-release checklist. It lists `FoALoader.Tools.exe`, `FoALoader.Tools.dll`, and `winhttp.dll` status with SHA-256 and timestamp readiness so release hosts and users can see what is intentionally unsigned in development packages.

`FoALoader\scripts\New-FoAMonoLoaderSupportBundle.ps1` creates `FoALoader\support-bundles\FoALoaderSupport_<timestamp>.zip`. It includes redacted text evidence only: deployment health JSON, plugin inventory JSON, log diagnostics JSON, quarantine manager JSON, duplicate-resolution before/after evidence JSON, package verification JSON, manifest/config files, organized logs, collected FoALoader report JSON/CSV/TXT files, legacy root logs, `BepInEx\LogOutput.log`, and file-hash rows. It redacts the deployment root, package root, Windows user profile, and username. It does not intentionally include raw plugin DLLs, saves, screenshots, or AppData.

## Phase 5 Release Gate

`Test-FoAMonoLoaderReleaseGate.ps1` exercises the actual packaged installer/Vortex distribution path by reading `FoALoader.vortex.contract.json` from `bin\dist\win_x64` and invoking the packaged PowerShell commands from that package root. It also extracts the release zip and runs the extracted desktop tool in screenshot-capture mode, so the gate catches archives whose `FoALoader.Tools.exe` cannot open after download/extraction. The gate runs a tiny-paint regression for startup/resize drawing crashes, a report-page navigation screenshot regression for every full-size report page, and records signing-readiness output for `FoALoader.Tools.*`. It captures structured UI JSON, `desktop-tool-report-page-navigation-regression.json`, the copied `desktop-tool-report-page-navigation-regression.pages` PNG folder, and organized installer-log evidence under `bin\foa-loader-release-gate\evidence`.

The gate requires a release zip that preserves deployable plugin/patcher paths, a clean health check, a clean wrapper `Check`, packaged framework-dependent desktop tool files (`FoALoader.Tools.exe`, `.dll`, `.deps.json`, and `.runtimeconfig.json`), a tiny-paint desktop regression pass, a report-page navigation screenshot regression pass, a signing-readiness report, contract-backed plugin inventory with report files, contract-backed duplicate resolver preview/apply quarantine, contract-backed quarantine manager list/restore with duplicate-resolution evidence export, contract-backed log diagnostics with report files, contract-backed full diagnostics, contract-backed redacted support bundle creation, contract-backed `OrganizeLogs` for legacy root logs, contract-backed `Unblock` of a `Zone.Identifier` stream, manifest-backed `Repair` of a corrupted `winhttp.dll`, and manifest-backed `Deploy` into an empty deployment root. Deploy must recreate both manifest-attested files and manifest-attested directories. A failed repair/redeploy leaves the release state at `RELEASE_BLOCKED`.

## Phase 6 Stable Release

FoA Mono Loader `1.13.1` is the script-integrity release for the FoA Windows x64 Unity Mono runtime. It preserves the existing v1.13.0 behavior and BepInEx v5 plugin API while adding publisher metadata, an embedded SHA-256 allowlist for plain-text helper scripts, refusal of modified or unexpected scripts, and explicit non-self-extracting desktop publish settings.

The v1.13.1 package still must ship the official Doorstop `winhttp.dll` proxy and readable repair scripts because they are required for BepInEx bootstrap and user repair. Upload reputation is handled by `docs/FOA_LOADER_SIGNING_AND_UPLOAD.md`, packaged security notes, manifest hashes, the `.sha256` sidecar, attestation JSON, antivirus scanning, and trusted Authenticode signing when a publisher certificate is available.

Stable release criteria:

- Product version is `1.13.1` in `build.cake`, `FoALoader.manifest.json`, `FoALoader.vortex.contract.json`, the zip filename, the `.sha256` sidecar, and `.attestation.json`.
- Source commit in `FoALoader.manifest.json` and `.attestation.json` matches the committed source used for packaging.
- Windows proxy is official UnityDoorstop `4.5.0` verbose build and emits `doorstop_*.log`.
- Doorstop config has `redirect_output_log = true`, `ignore_disable_switch = true`, and `dll_search_path_override = BepInEx\core`.
- `FoALoader.Tools.exe`, `FoALoader.Tools.dll`, `FoALoader.Tools.deps.json`, and `FoALoader.Tools.runtimeconfig.json` are present in the package, target the installed Microsoft Windows Desktop runtime through `net8.0-windows`, and keep all UI/logo images embedded in the desktop tool assembly.
- `README_FIRST_EXTRACT_ALL.txt` is present in the package root and explains that users must extract the whole archive before launching `FoALoader.Tools.exe`.
- `FoALoader.Tools.exe` exposes `--paint-tiny-regression`, and the release gate runs it to catch the `GraphicsPath.AddArc` invalid-rectangle crash seen during startup/resize painting.
- `FoALoader.Tools.exe` exposes `--report-page-navigation-regression`, and the release gate opens each full-size report page, confirms the selected title/content, and writes a PNG per page.
- `FoALoader.Tools.exe` exposes `View Gate Evidence`, which opens the latest copied report-page PNG folder and matching JSON summary from release-gate evidence when present.
- Desktop report JSON readers accept string, numeric, boolean, null, array, and object JSON field values so existing plugin inventory reports with numeric `pluginCount` cannot crash the window before it opens.
- `FoALoader.Tools.exe` catches UI-thread, AppDomain, and unobserved task exceptions and writes `FoALoader\logs\tools\FoALoader.Tools.crash.log`; if Windows blocks the adjacent log path, it falls back to the temp `FoALoader\logs\tools` crash log and keeps opening.
- Startup self-repair verifies adjacent desktop files, manifest, and helper scripts, then quarantines malformed or obsolete report JSON under `FoALoader\reports\quarantine` while preserving plugins/configs. Directory creation or quarantine write failures are reported as non-fatal startup warnings.
- The desktop tool opens with a top-level health dashboard for `Loader`, `Package`, `Plugins`, and `Logs`; each card links to report details and exposes a guided action.
- No `FoALoader.Tools.assets` directory is present in the package root.
- All helper PowerShell scripts are under `FoALoader\scripts`; package validation fails if they are dumped into the root.
- Before any GUI PowerShell launch, every script present in the selected helper directory must match the SHA-256 allowlist embedded in `FoALoader.Tools.dll`; unexpected scripts, changed scripts, `-Command`, and `-EncodedCommand` are refused.
- The installer contract and desktop tool expose guided duplicate plugin resolution; preview mode does not move files, and apply mode moves only extra duplicate DLLs from `BepInEx\plugins` to `FoALoader\quarantine\plugins`.
- The installer contract and desktop tool expose `Quarantine Manager`; list mode views quarantined duplicate plugin DLLs, restore mode moves a selected DLL only back under `BepInEx\plugins`, refuses overwrites, and writes JSON/text evidence under `FoALoader\reports\quarantine-manager`.
- The installer contract exposes `Unblock`; release tests prove `Zone.Identifier` streams are removed.
- The installer contract exposes `OrganizeLogs`; release tests prove legacy root-level loader logs move into `FoALoader\logs`.
- The installer contract exposes `CleanDiagnostics`; release tests prove stale diagnostics are archived under `FoALoader\archives\diagnostics` while plugins, configs, latest report aliases, and the newest support bundle are preserved.
- The desktop tool exposes `Run Game Check`; it reports `Loader entered process: YES/NO` from process-module, Doorstop, bootstrap, and BepInEx log evidence.
- The desktop tool exposes `Plugin Compatibility`; plugin inventory JSON contains grouped `compatibilitySummary` evidence.
- The desktop tool exposes `Duplicate Resolver`; duplicate resolver JSON/text reports live under `FoALoader\reports\duplicate-resolver`.
- The desktop tool exposes `Quarantine Manager`; quarantine-manager JSON/text reports live under `FoALoader\reports\quarantine-manager`.
- Plugin inventory uses Mono.Cecil metadata inspection to read type-level `BepInPlugin` GUID attributes without reflection-loading plugin dependencies.
- The desktop tool exposes `Log Diagnostics`; deterministic BepInEx log rules write JSON/text reports under `FoALoader\reports\log-diagnostics`.
- The desktop tool exposes `Signing Readiness`; it shows unsigned-dev versus signed-release readiness for the desktop tool files and the Doorstop proxy.
- The installer contract exposes transactional deploy/repair and safe uninstall; release tests prove ownership state, last-transaction evidence, and preservation of user plugin files during uninstall.
- `Open Logs`, `Open Reports`, and `Open Bundles` in the desktop tool open `FoALoader\logs`, `FoALoader\reports`, and `FoALoader\support-bundles`, creating those folders when needed.
- `Open Report Page` opens a full-size in-app report reader. Report text uses both vertical and horizontal scrolling so long plugin findings and paths remain readable.
- The main window has no embedded report text strip; `Report Pages` buttons open command output, diagnostics summary, plugin inventory, plugin compatibility, duplicate resolver, quarantine manager, log diagnostics, package health, signing readiness, or loader check as full-size pages.
- Release documentation files such as `changelog.txt`, `FoALoader.security-notes.txt`, `FoALoader.upload-checklist.txt`, and `README_FIRST_EXTRACT_ALL.txt` are required in strict package verification, but are optional for live deployment health checks. Missing release docs must not make an installed game-root deployment fail.
- The desktop tool's report viewer has custom-drawn, measured tab boxes for command output, latest diagnostics summary, plugin inventory, duplicate resolver, quarantine manager, log diagnostics, and package health, avoiding native tab-strip clipping and showing full labels under high-DPI scaling.
- `Refresh Reports`, `Open Report Page`, `Copy Bundle Path`, and report-page launch buttons use measured widths so labels are readable under high-DPI scaling.
- `Copy Bundle Path` copies the latest support bundle zip path when diagnostics or support-bundle evidence exists.
- The installer contract exposes full diagnostics, plugin inventory, duplicate resolver, quarantine manager, log diagnostics, and support bundle commands; release tests prove JSON/CSV/text report files are generated and the support bundle contains redacted JSON/log/report evidence, including duplicate-resolution before/after evidence, with no raw DLL files.
- Package validation, failure injection, installer integration, signing-readiness, desktop-tool startup smoke, desktop UI screenshot regression, report-page navigation screenshot regression, tiny-paint regression, and release gate all pass against the exact staged artifact.
- A live FoA Mono launch must report `CHAINLOADER_LOG_PRESENT` before claiming plugin-load readiness. If BepInEx reports `0 plugins to load`, the loader is working and the deployment contains no plugin DLLs.

## Failure Stage Codes

Later stages are `NOT_RUN` when an earlier stage fails.

| Code | Stage | Meaning |
| --- | --- | --- |
| `FOA-001` | Game branch | FoA executable or Mono branch is wrong or unknown. |
| `PKG-001` | Package | Required file is missing, hash mismatched, or package state is blocked. |
| `PKG-002` | Package | Mixed BepInEx generation or version layout detected. |
| `NAT-001` | Native proxy | `winhttp.dll` is missing, wrong architecture, or cannot be used. |
| `NAT-002` | Native proxy | Windows loads the system proxy instead of the local proxy. |
| `NAT-003` | Doorstop config | Doorstop config is missing, invalid, or not read. |
| `MON-001` | Mono runtime | Unity Mono runtime could not be located or loaded. |
| `MON-002` | Managed preloader | Managed preloader was not invoked, including native Doorstop evidence that stops before managed diagnostics. |
| `BEP-001` | Preloader | Required BepInEx preloader/core file is missing or wrong. |
| `BEP-002` | Preloader | Exception occurred before normal chainloader logging. |
| `BEP-003` | Chainloader | Chainloader did not start. |
| `PLG-001` | Plugins | Plugin discovery failed. |
| `PLG-002` | Plugins | Plugin dependency conflict. |
| `PLG-003` | Plugins | Plugin exception during load. |
| `FOA-LDR-01` | Runtime log | BepInEx log is missing after runtime evidence, unreadable, or lacks recognizable bootstrap markers. |
| `FOA-PLG-01` | Runtime log | Duplicate plugin identity reported by the chainloader. |
| `FOA-PLG-02` | Runtime log | Runtime assembly/dependency load failure. |
| `FOA-PLG-04` | Runtime log | `MissingMethodException`, usually a plugin/game version mismatch. |
| `FOA-PLG-05` | Runtime log | `TypeLoadException` or `ReflectionTypeLoadException`. |
| `FOA-LOG-01` | Runtime log | Harmony patch failure. |
| `FOA-ENV-02` | Runtime log | Blocked-file or Mark-of-the-Web evidence. |
| `FOA-CFG-01` | Runtime log | Malformed or unreadable config evidence. |
| `UPD-001` | Update | Unknown FoA build invalidates the loader manifest. |
| `UPD-002` | Update | Branch switch invalidated loader files. |

## Switching an existing FoA loader between Mono and IL2CPP

The universal suite exposes **Back Up Loader**, **Validate Backup**, **Migrate Backend**, and **Roll Back Loader** immediately below Deploy. The command list scrolls on smaller windows. Deploy continues to refuse an opposite active backend and directs the user to these controls.

The tools update includes `Start-FoALoaderTools.cmd`, which launches the same `FoALoader.Tools.dll` through the installed Microsoft .NET runtime. Use it when the standalone apphost cannot write files in the local environment. Both launchers use the same UI and verified PowerShell helpers.

Close the game, select its folder under **Game root**, and select the fully extracted universal distribution under **Package**. After changing the game branch, use Back Up Loader, Validate Backup, then Migrate Backend. The installed game must already identify unambiguously as the desired runtime; the suite does not change the Steam branch or convert the game itself.

The migration helper snapshots receipt-owned runtime files and stages the manifest-verified target payload under `FoALoader/backups/migration-<id>`. Validate Backup checks hashes and rehearses copying the original files back on the same volume. Migration requires explicit confirmation, a validated backup, unchanged original files, and matching runtime identity. It removes old owned backend files, installs the selected runtime, updates the ownership records and checks the resulting detector state. It also installs missing suite helpers, the installer contract, desktop files and package documentation required by the selected backend. Existing suite files must match the package and are left in place. Newly added support files are included in the same backup journal and are removed by rollback. User plugins, patchers, configuration, generated interop, caches, saves and game files are preserved. Exact package `.foa-loader-keep` markers under plugins/patchers may be added when missing or updated when their original bytes match the ownership receipt; rollback restores their original state. Unowned or modified files in runtime-only directories stop migration for review.

`FoALoader/state/FoALoader.migration.json` is a durable write-ahead journal. A failed migration attempts to restore each touched file and verifies the original hashes. If interrupted or unable to finish restoration, Roll Back Loader resumes from the journal. Rollback requires confirmation and does not require the original package; run the new suite from its extracted folder and retain its helper scripts. It refuses to overwrite files edited after migration. Backups remain on disk, and empty directories created during migration may remain after rollback. Restoring a loader does not restore the game branch or make incompatible plugins compatible.

CLI equivalents use `Invoke-FoALoaderMigration.ps1 -DeploymentRoot <game> -PackageRoot <universal-package> -Mode Backup`, followed by `-Mode ValidateBackup`, `-Mode Migrate -ConfirmMigration`, or `-Mode Rollback -ConfirmRollback`. Only Backup needs PackageRoot. The universal installer also forwards those four modes with `-Backend Auto`.

Implementation evidence is in `scripts/foa-loader/Invoke-FoALoaderMigration.ps1` and `FoALoader.Tools/Program.cs` (`RunMigrationModeAsync`). Windows filesystem replacement follows the existing Mono transaction approach and [Microsoft File.Replace semantics](https://learn.microsoft.com/en-us/dotnet/api/system.io.file.replace). Separate runtime families remain as documented by [BepInEx installation guidance](https://docs.bepinex.dev/master/articles/user_guide/installation/). Neither source establishes FoA startup or plugin compatibility after migration.

Run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/foa-loader/Test-FoALoaderMigration.ps1` for synthetic Windows migration, preservation, failure and restoration cases. Results stay under `bin/foa-loader-migration-tests/results.json`. Run the built tool with `--migration-controls-regression <output.json>` to verify visible controls and scroll access and capture a PNG. These checks do not substitute for a real game launch.

For a tools-only rebuild with an existing universal distribution, run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/Build-FoALoaderToolsUpdate.ps1`. It updates the trusted-script hashes, rebuilds the desktop tool, and refreshes both backend manifests plus the universal manifest in `bin/dist/win_x64_universal_migration`. It preserves the original distribution and records the original manifest hash and changed source hashes. The ZIP and SHA-256 sidecar are written under `bin/dist`; `-SkipArchive` produces just the runnable directory. Backend runtime payloads are reused, so this command does not establish new runtime readiness.

## Validation

Static Windows package-layout gate:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderPackageLayout.ps1
```

Built package gate:

```powershell
.\scripts\foa-loader\Verify-FoAMonoLoaderPackage.ps1 -PackageRoot .\bin\dist\win_x64
```

Failure-injection gate:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderFailureInjection.ps1 -PackageRoot .\bin\dist\win_x64
```

Installer-integration gate:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderInstallerIntegration.ps1 -PackageRoot .\bin\dist\win_x64
```

Plugin inventory utility:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderPlugins.ps1 -DeploymentRoot .\bin\dist\win_x64 -WriteReport
```

Duplicate resolver preview utility:

```powershell
.\scripts\foa-loader\Resolve-FoAMonoLoaderDuplicatePlugins.ps1 -DeploymentRoot .\bin\dist\win_x64 -WriteReport
```

Log diagnostics utility:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderLogDiagnostics.ps1 -DeploymentRoot .\bin\dist\win_x64 -WriteReport
```

Full diagnostics utility:

```powershell
.\scripts\foa-loader\Invoke-FoAMonoLoaderDiagnostics.ps1 -DeploymentRoot .\bin\dist\win_x64 -PackageRoot .\bin\dist\win_x64
```

Support bundle utility:

```powershell
.\scripts\foa-loader\New-FoAMonoLoaderSupportBundle.ps1 -DeploymentRoot .\bin\dist\win_x64 -PackageRoot .\bin\dist\win_x64
```

Release gate:

```powershell
.\scripts\foa-loader\Test-FoAMonoLoaderReleaseGate.ps1 -PackageRoot .\bin\dist\win_x64
```

These checks prove only source/package structure and package-level native diagnostics configuration. They do not prove live plugin load or gameplay behavior until a live launch produces BepInEx/managed runtime evidence.
