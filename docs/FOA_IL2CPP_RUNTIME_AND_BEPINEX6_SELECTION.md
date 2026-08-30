# FoA IL2CPP Runtime Fingerprint and BepInEx6 Source Selection

## Document Control

```text
date: 2026-08-30
status: RUNTIME_FINGERPRINT_AND_PAYLOAD_LAYOUT_CAPTURED
authority: PLANNING_AND_STATIC_DETECTOR_INPUT_ONLY
repository: BepInEx-Tainted-Grail
observed_branch: codex/foa-v5-loader-framework
scope: FoA Loader IL2CPP backend planning and detector marker selection
runtime_compatibility_claim: NOT_ESTABLISHED
release_claim: NOT_ESTABLISHED
```

This record captures the exact owner-local FoA IL2CPP runtime fingerprint and the inspected BepInEx6 IL2CPP upstream payload layout required before IL2CPP package implementation. It does not prove BepInEx6 launch, plugin load, generated interop completeness, migration/rollback safety, or release readiness.

## Authority Ledger

| Source | Use | Limit |
| --- | --- | --- |
| `docs/FOA_DUAL_BACKEND_LOADER_PLAN.md` | Controls the one-backend-active plan, loader state taxonomy, ownership separation, and next task chain. | Planning only; no release/runtime proof. |
| `docs/FOA_MONO_LOADER.md` | Preserves current Mono lane identity: BepInEx 5.4.23.5, UnityDoorstop 4.5.0, Windows x64 Unity Mono, v5 plugin API. | Mono lane only. |
| `docs/evidence/foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json` | Immutable local runtime fingerprint for the current Steam public FoA IL2CPP install. | Owner-local static/runtime-file evidence only; no launch or compatibility proof. |
| `docs/evidence/bepinex6-il2cpp-v6.0.0-pre.2-payload-layout-2026-08-30.json` | Download hash, extracted layout, Doorstop/CoreCLR config, and detector-required marker hashes for the selected BepInEx6 IL2CPP zip. | Static payload inspection only; no FoA deployment proof. |
| `../documents/research/intake/universal-foa-loader-packaging-runtime-detection-cleaned-derivative-2026-08-27.md` | Research context for one adaptive distribution, fail-closed detection, stock/custom/mixed states, and ownership receipts. | E1 intake; exact detector/release still require validation. |
| `../documents/research/intake/universal-foa-loader-state-machine-interop-lifecycle-cleaned-derivative-2026-08-27.md` | Research context for component ownership, rollback, BepInEx IL2CPP interop generation, cache invalidation inputs, and exact FoA fingerprint requirement. | E1 intake; no runtime behaviour proof. |
| BepInEx GitHub release page for `v6.0.0-pre.2` | Public upstream release candidate identity: tag `v6.0.0-pre.2`, commit `5362580`, pre-release state, and v5 plugin incompatibility warning. | Upstream release metadata only. |
| BepInEx Unity IL2CPP installation docs | Confirms Unity IL2CPP package family and first-run interop generation behavior. | Generic BepInEx docs; not FoA-specific proof. |
| BepInEx `Il2CppInteropManager.cs` at `v6.0.0-pre.2` | Confirms upstream generation inputs: `GameAssembly.dll`, `global-metadata.dat`, Unity base libraries, Cpp2IL, Il2CppInterop generator, and `assembly-hash.txt`. | Source behavior only; does not prove FoA output completeness. |

## FoA IL2CPP Runtime Fingerprint

```text
fingerprint_status: ESTABLISHED_OWNER_LOCAL_STEAM_PUBLIC_IL2CPP
evidence_record: docs/evidence/foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json
steam_appid: 1466060
steam_name: Tainted Grail: The Fall of Avalon
steam_buildid: 24246014
steam_target_buildid: 24246014
steam_beta_key_user_config: public
steam_beta_key_mounted_config: public
steam_install_dir: Tainted Grail FoA
game_root: S:\SteamLibrary\steamapps\common\Tainted Grail FoA
runtime: IL2CPP
game_assembly_sha256: 87174a7945c8f1cd25d3ec37f53059533b9c81a9e325225c4c9f24c1aaf233c0
global_metadata_sha256: 5bd1062c152fdc069a03e3eef87d0f6aaa5e6094d921a6d4f9b54bd0ed2094d7
```

Runtime identity:

| Field | Value |
| --- | --- |
| Executable | `Fall of Avalon.exe` |
| Executable SHA-256 | `e01f1a4cfa8ebb93f7d5c9ea3925cef2883e1d230741ede76ad4f4c7d1bcd594` |
| Data directory | `Fall of Avalon_Data` |
| `GameAssembly.dll` | present, SHA-256 `87174a7945c8f1cd25d3ec37f53059533b9c81a9e325225c4c9f24c1aaf233c0` |
| `global-metadata.dat` | present, SHA-256 `5bd1062c152fdc069a03e3eef87d0f6aaa5e6094d921a6d4f9b54bd0ed2094d7` |
| `Assembly-CSharp.dll` Mono marker | absent |
| `Assembly-CSharp-firstpass.dll` Mono marker | absent |

Unity/version evidence:

| Source | Value |
| --- | --- |
| `Fall of Avalon.exe` product version | `6000.0.41f1 (46e447368a18)` |
| `Fall of Avalon.exe` file version | `6000.0.41.4645959` |
| `UnityPlayer.dll` product version | `6000.0.64f1 (5360b7cd7953)` |
| `UnityPlayer.dll` file version | `6000.0.64.5464247` |
| `Fall of Avalon_Data\boot.config` build GUID | `c3aeed062e794ca1b7c1be507d97e6b8` |
| `Fall of Avalon_Data\StreamingAssets\vc.info` | `development\|6058d9b23cc59bd88a3bec15e4b1294ca0a8dc60` |

The Unity version signals intentionally remain source-specific because the executable and `UnityPlayer.dll` report different Unity product versions.

## Loader State Before Mutation

```text
detector_version: foa-loader-runtime-detector-v1
detector_runtime: IL2CPP
detector_loader_state: FOA_LOADER_MONO
declared_backend: Mono
desired_backend_default: IL2CPP
default_action: REQUIRE_CONFIRMED_MONO_TO_IL2CPP_MIGRATION
doorstop_target_assembly: BepInEx\core\BepInEx.Preloader.dll
bepinex5_complete: true
bepinex6_complete: false
foa_manifest_present: true
foa_manifest_backend: Mono
installed_state_present: false
```

This is the exact hazard the dual-backend detector is meant to catch: the game runtime is IL2CPP, but the installed loader lane is still Mono/BepInEx5. No IL2CPP backend should be activated over this root without the later confirmed migration and rollback path.

## BepInEx6 IL2CPP Payload Selection

```text
candidate_status: PAYLOAD_DOWNLOADED_HASHED_AND_LAYOUT_INSPECTED
upstream_project: BepInEx/BepInEx
tag: v6.0.0-pre.2
commit: 5362580
runtime_package_family: Unity.IL2CPP-win-x64
asset_name: BepInEx-Unity.IL2CPP-win-x64-6.0.0-pre.2.zip
asset_sha256: 616ec7eb06cf11b2a0000e8fcef04d1b12bb58e84a2e0bdac9523234fc193ceb
asset_length_bytes: 34146254
payload_layout_record: docs/evidence/bepinex6-il2cpp-v6.0.0-pre.2-payload-layout-2026-08-30.json
release_state: PRE_RELEASE
v5_plugin_compatibility: NOT_COMPATIBLE
payload_lock: STATIC_LAYOUT_CAPTURED_NOT_RELEASE_LOCKED
```

Extracted payload summary:

```text
file_count: 226
directory_count: 5
top_level_entries:
  - .doorstop_version
  - BepInEx/
  - changelog.txt
  - doorstop_config.ini
  - dotnet/
  - winhttp.dll
doorstop_target_assembly: BepInEx\core\BepInEx.Unity.IL2CPP.dll
il2cpp_coreclr_path: dotnet\coreclr.dll
il2cpp_corlib_dir: dotnet
dotnet_version_file:
  - 0ec02c8c96e2eda06dc5b5edfdbdba0f36415082
  - 6.0.7
```

## Detector Marker Set

The detector's BepInEx6 IL2CPP required marker set is now sourced from the inspected `v6.0.0-pre.2` `Unity.IL2CPP-win-x64` payload:

```text
BepInEx\core\BepInEx.Core.dll
BepInEx\core\BepInEx.Preloader.Core.dll
BepInEx\core\BepInEx.Unity.Common.dll
BepInEx\core\BepInEx.Unity.IL2CPP.dll
BepInEx\core\BepInEx.Unity.IL2CPP.dll.config
BepInEx\core\Cpp2IL.Core.dll
BepInEx\core\Il2CppInterop.Common.dll
BepInEx\core\Il2CppInterop.Generator.dll
BepInEx\core\Il2CppInterop.HarmonySupport.dll
BepInEx\core\Il2CppInterop.Runtime.dll
BepInEx\core\LibCpp2IL.dll
BepInEx\core\dobby.dll
dotnet\.version
dotnet\coreclr.dll
dotnet\hostpolicy.dll
```

The detector also requires the root `winhttp.dll` and `doorstop_config.ini` to target `BepInEx\core\BepInEx.Unity.IL2CPP.dll` before classifying a BepInEx6 IL2CPP install as complete.

`BepInEx\core\BepInEx.Unity.IL2CPP.Hook.dll` was removed as a marker because it is absent from the inspected `v6.0.0-pre.2` archive.

## Remaining Limits

- This record proves local FoA IL2CPP file identity, not BepInEx6 launch.
- It proves upstream payload hash/layout, not successful FoA deployment.
- It updates static detection markers, not install, migration, rollback, or interop generation code.
- It does not approve mutating the live current game root.

## Next Researched Task

- Implement the IL2CPP package manifest/install-receipt lane and migration guard on a disposable copy of the captured Steam public IL2CPP build, using the captured BepInEx6 payload marker set and refusing the live `FOA_LOADER_MONO` on IL2CPP state until rollback evidence exists.
