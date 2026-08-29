# FoA IL2CPP Runtime Fingerprint and BepInEx6 Source Selection

## Document Control

```text
date: 2026-08-29
status: SOURCE_SELECTION_CANDIDATE_AND_RUNTIME_FINGERPRINT_BLOCKER
authority: PLANNING_AND_DETECTOR_FIXTURE_INPUT_ONLY
repository: BepInEx-Tainted-Grail
observed_branch: codex/foa-v5-loader-framework
scope: FoA Loader IL2CPP backend planning and detector fixtures
runtime_compatibility_claim: NOT_ESTABLISHED
release_claim: NOT_ESTABLISHED
```

This record answers the current researched task as far as current evidence allows: select the BepInEx6 IL2CPP source/build candidate, define the exact FoA IL2CPP runtime fingerprint packet that must be captured, and bind the first detector fixture harness. It does not prove FoA IL2CPP launch support, approve migration, ship a BepInEx6 payload, or replace the current Mono/BepInEx5 loader lane.

## Authority Ledger

| Source | Use | Limit |
| --- | --- | --- |
| `docs/FOA_DUAL_BACKEND_LOADER_PLAN.md` | Controls the one-backend-active plan, loader state taxonomy, ownership separation, and next task. | Planning only; no release/runtime proof. |
| `docs/FOA_MONO_LOADER.md` | Preserves current Mono lane identity: BepInEx 5.4.23.5, UnityDoorstop 4.5.0, Windows x64 Unity Mono, v5 plugin API. | Mono lane only. |
| `../documents/research/intake/universal-foa-loader-packaging-runtime-detection-cleaned-derivative-2026-08-27.md` | Research context for one adaptive distribution, fail-closed detection, stock/custom/mixed states, and ownership receipts. | E1 intake; exact detector and release remain unresolved. |
| `../documents/research/intake/universal-foa-loader-state-machine-interop-lifecycle-cleaned-derivative-2026-08-27.md` | Research context for component ownership, rollback, BepInEx IL2CPP interop generation, cache invalidation inputs, and unresolved exact FoA fingerprint. | E1 intake; no runtime proof. |
| Local Steam appmanifest `S:\SteamLibrary\steamapps\appmanifest_1466060.acf` inspected 2026-08-29 | Proves the currently installed local FoA app state found during this task: app `1466060`, build `24270691`, `BetaKey` `mono`, install dir `Tainted Grail FoA`. | Local machine evidence only; proves the installed branch is Mono, not IL2CPP. |
| Local detector run against `S:\SteamLibrary\steamapps\common\Tainted Grail FoA` inspected 2026-08-29 | Confirms the local install currently classifies as `runtime=Mono` and `loaderState=FOA_LOADER_MONO`. | Local installed-loader state only; not an IL2CPP launch or compatibility claim. |
| BepInEx GitHub release page for `v6.0.0-pre.2` | Public upstream release candidate identity: tag `v6.0.0-pre.2`, commit `5362580`, pre-release state, and v5 plugin incompatibility warning. | Upstream release metadata only; package asset digest still must be captured before payload lock. |
| BepInEx Unity IL2CPP installation docs | Confirms Unity IL2CPP package family and first-run interop generation behavior. | Generic BepInEx docs; not FoA-specific proof. |
| BepInEx `Il2CppInteropManager.cs` at `v6.0.0-pre.2` | Confirms upstream generation inputs: `GameAssembly.dll`, `global-metadata.dat`, Unity base libraries, Cpp2IL, Il2CppInterop generator, and `assembly-hash.txt`. | Source behavior only; does not prove FoA output completeness. |

## BepInEx6 IL2CPP Candidate

```text
candidate_status: SELECTED_FOR_FIRST_FOA_IL2CPP_EXPERIMENTS
upstream_project: BepInEx/BepInEx
tag: v6.0.0-pre.2
commit: 5362580
runtime_package_family: Unity.IL2CPP-win-x64
expected_asset_name: BepInEx-Unity.IL2CPP-win-x64-6.0.0-pre.2.zip
asset_digest: NOT_CAPTURED
release_state: PRE_RELEASE
v5_plugin_compatibility: NOT_COMPATIBLE
payload_lock: NOT_ESTABLISHED
```

Selection rationale:

- `v6.0.0-pre.2` is the current public BepInEx 6 IL2CPP pre-release candidate identified from the upstream release surface during this task.
- It is selected for the IL2CPP lane because the current Mono lane must stay on BepInEx 5 and the IL2CPP lane must use a separate BepInEx 6/CoreCLR payload.
- The candidate remains a source/build selection, not a bundled payload. Before packaging, the exact zip must be downloaded from the upstream release, SHA-256 hashed, layout-inspected, license-notice captured, and validated against FoA detector/package gates.

## FoA IL2CPP Runtime Fingerprint

```text
fingerprint_status: NOT_ESTABLISHED_INSTALLED_STEAM_BRANCH_IS_MONO
reason: A local FoA Steam install was found, but its appmanifest records BetaKey=mono and the install lacks GameAssembly.dll plus il2cpp_data/Metadata/global-metadata.dat.
local_search_scope:
  - BepInEx-Tainted-Grail docs and scripts
  - documents/runtime-evidence/game-builds
  - documents/runtime-evidence/loader
  - documents/research/intake
  - common Steam library manifest locations under C: and D:
  - Steam registry InstallPath under HKLM
  - Steam libraryfolders under D:\Program Files\STEAM\steamapps
blocked_claims:
  - verified FoA IL2CPP runtime identity
  - verified FoA IL2CPP launch support
  - verified IL2CPP interop generation completeness
  - safe Mono-to-IL2CPP migration on a real FoA install
```

Observed local FoA install:

```text
steam_appid: 1466060
steam_name: Tainted Grail: The Fall of Avalon
steam_buildid: 24270691
steam_target_buildid: 24270691
steam_beta_key: mono
steam_install_dir: Tainted Grail FoA
game_root: S:\SteamLibrary\steamapps\common\Tainted Grail FoA
detector_runtime: Mono
detector_loader_state: FOA_LOADER_MONO
detector_default_action: VALIDATE_OR_REPAIR_MONO_ONLY
game_assembly_present: false
global_metadata_present: false
mono_managed_evidence:
  - Fall of Avalon_Data\Managed\Assembly-CSharp.dll
  - Fall of Avalon_Data\Managed\Assembly-CSharp-firstpass.dll
```

Observed local file hashes:

| File | Present | SHA-256 |
| --- | --- | --- |
| `S:\SteamLibrary\steamapps\appmanifest_1466060.acf` | yes | `d38f1be8d58ee4c619bda411df88a19b73bda5af54e0b460dacefa14aea44658` |
| `Fall of Avalon.exe` | yes | `e01f1a4cfa8ebb93f7d5c9ea3925cef2883e1d230741ede76ad4f4c7d1bcd594` |
| `Fall of Avalon_Data\Managed\Assembly-CSharp.dll` | yes | `15313601ea176eae6c6c4656ebe3d804695ec9430bb4bede24450f24b47622d0` |
| `Fall of Avalon_Data\Managed\Assembly-CSharp-firstpass.dll` | yes | `66de1d58ae6fcf015b6f9eb87dfcf0486795d063db3a1b1adbe4ddd471766425` |
| `GameAssembly.dll` | no | n/a |
| `Fall of Avalon_Data\il2cpp_data\Metadata\global-metadata.dat` | no | n/a |
| `FoALoader.manifest.json` | yes | `1565c62eeea65b60093910a4578e9bee7494f218723552597d83e2132a6331b9` |
| `winhttp.dll` | yes | `88527343fb10c69819be9a8eb53cc8cfea9730be0759d402dcb9c3e3f35b99ca` |
| `BepInEx\core\BepInEx.dll` | yes | `0d58ad52f96e52b84b1c474d6b4eb7776bf114444a70f55fa0ba552d5c6ccd54` |
| `BepInEx\core\BepInEx.Preloader.dll` | yes | `0e290ffdea80fd2a5ed084fdf8cd5b1fbce25cd20d05130b993e20de044f3192` |

Required fingerprint packet:

```text
schemaVersion: foa-il2cpp-runtime-fingerprint-v1
capturedAtUtc: <UTC timestamp>
captureHost: <machine or redacted stable host id>
distribution: <Steam/GOG/other>
gameRoot: <redacted or local path>
executablePath: <relative FoA executable path>
executableSha256: <sha256>
gameAssemblyPath: GameAssembly.dll
gameAssemblySha256: <sha256>
globalMetadataPath: <Data folder>/il2cpp_data/Metadata/global-metadata.dat
globalMetadataSha256: <sha256>
dataDirectory: <Data folder name>
unityVersionSource: <file or metadata source used>
unityVersion: <exact Unity version, if recoverable>
steamAppManifestPath: <if Steam>
steamBuildId: <if Steam>
loaderStateBeforeMutation: <detector output>
detectorVersion: foa-loader-runtime-detector-v1
```

The detector may treat `GameAssembly.dll` plus `<Data folder>\il2cpp_data\Metadata\global-metadata.dat` as generic IL2CPP runtime evidence. It must not turn that generic evidence into verified FoA IL2CPP support without the fingerprint packet above.

## Detector Fixture Set

The fixture harness is:

```text
script: scripts/foa-loader/Test-FoALoaderRuntimeDetectorFixtures.ps1
detector: scripts/foa-loader/Invoke-FoALoaderRuntimeDetector.ps1
workRoot: bin/foa-loader-runtime-detector-fixtures
schema: foa-loader-runtime-detector-v1
```

Covered states:

| Fixture | Expected runtime | Expected loader state |
| --- | --- | --- |
| `no-loader-mono` | `Mono` | `NO_LOADER` |
| `no-loader-il2cpp` | `IL2CPP` | `NO_LOADER` |
| `foa-loader-mono` | `Mono` | `FOA_LOADER_MONO` |
| `foa-loader-il2cpp` | `IL2CPP` | `FOA_LOADER_IL2CPP` |
| `stock-bepinex5-mono` | `Mono` | `KNOWN_STOCK_BEPINEX5` |
| `stock-bepinex6-il2cpp` | `IL2CPP` | `KNOWN_STOCK_BEPINEX6` |
| `custom-bepinex-il2cpp` | `IL2CPP` | `CUSTOM_BEPINEX` |
| `partial-or-corrupt-mono` | `Mono` | `PARTIAL_OR_CORRUPT` |
| `mixed-backends-il2cpp` | `IL2CPP` | `MIXED_BACKENDS` |
| `unknown-loader` | `Unknown` | `UNKNOWN_LOADER` |

Fixture limits:

- The fixture roots are synthetic and only validate detector state classification logic.
- The v6 marker set is a planning marker set until the selected upstream zip is downloaded and layout-inspected.
- Passing these fixtures does not prove FoA IL2CPP runtime compatibility, launch, interop generation, package install, migration, rollback, or release readiness.

## Next Researched Task

- Switch or provide a disposable FoA Steam install on the non-`mono` IL2CPP branch, capture the immutable IL2CPP runtime fingerprint packet, download and hash the selected BepInEx6 IL2CPP zip, inspect its extracted layout, and update the detector marker set from the real upstream payload before any IL2CPP package implementation.
