# FoA Dual-Backend Loader Plan

Document control:
- Date: 2026-08-29
- Status: `PLANNING_ONLY`
- Authority state: `NOT_IMPLEMENTATION_AUTHORITY`
- Target repository: `D:/documents/GitHub/Tainted-Grail-The-Fall-of-Avalon-mods/BepInEx-Tainted-Grail`
- Target repository commit inspected before this plan: `12e20360ee1ef8991509b6820b7386bb4c6435c8`
- Current branch inspected: `codex/foa-v5-loader-framework`
- Current user instruction: define the dual-backend loader plan in this repository path

This plan defines the route for FoA Loader support for both current FoA runtime families. It does not implement the IL2CPP lane, mutate the current Mono loader, publish a package, claim release readiness, claim runtime compatibility, or approve migration of an installed game root.

## Document Reference Ledger

| Source | Locator | Controls | Limits |
| --- | --- | --- | --- |
| Current user instruction | 2026-08-29 task text naming `D:\documents\GitHub\Tainted-Grail-The-Fall-of-Avalon-mods\BepInEx-Tainted-Grail` | Authorizes placing this planning artifact in the nested loader repository path. | Does not authorize package/code mutation, release, runtime launch, or installed-game mutation. |
| Root repository process | `../AGENTS.md`, research-before-action, source-authority, protected-file, workflow sections | Requires researched, scoped, evidence-bound action and protected-path avoidance. | Does not prove loader behavior. |
| Planning process | `../documents/process/planning/planning-process.md` lines 48-63 | Defines planning output fields: scope, intended paths, owner, approach, evidence, prerequisites, validation, rollback, out-of-scope, and status. | Planning only; successful planning is not implementation permission by itself. |
| Research authority lock | `../documents/AGENTS.md`, `../documents/research/AGENTS.md` | Keeps unreviewed or inferred claims out of authoritative surfaces. | Does not restrict this explicitly named target path, but still limits authority claims. |
| Current Mono loader docs | `docs/FOA_MONO_LOADER.md` lines 3-15 and 109-155 | Establishes the existing Mono track as BepInEx 5.4.23.5, UnityDoorstop 4.5.0, Windows x64 Unity Mono, latest documented package 1.13.1, and v5 API preservation. | Does not prove IL2CPP support or live launch state. |
| Current Mono build/package source | `build.cake` lines 7-10, 100-151, and 330-386 | Shows current package identity, helper scripts, diagnostics roots, installed-state fields, and Mono package layout. | Current source inspection only; no build or package validation was run for this plan. |
| Current Mono static package gate | `scripts/foa-loader/Test-FoAMonoLoaderPackageLayout.ps1` lines 34-38, 117-128, 342-432, 508-565, 668-701 | Keeps the current lane pinned to BepInEx 5.4.23.5 and rejects mixed v6 Mono preloader markers in the v5 layout. | Mono static gate; no IL2CPP lane exists here yet. |
| Universal loader packaging intake | `../documents/research/intake/universal-foa-loader-packaging-runtime-detection-cleaned-derivative-2026-08-27.md` lines 65-77, 277-291, 320-331, 690-708, 814-846 | Supports one offline adaptive distribution as a research hypothesis, one active payload, fail-closed states, file ownership receipts, and rejection of whole-`BepInEx/` ownership. | Intake is not product decision, release approval, or implementation authority. |
| Universal state-machine and interop intake | `../documents/research/intake/universal-foa-loader-state-machine-interop-lifecycle-cleaned-derivative-2026-08-27.md` lines 291-318, 320-337, 474-504, 504-537, 964-980, 1029-1056 | Supports component-specific ownership, transition matrix, stock/custom takeover limits, BepInEx 6 IL2CPP interop source facts, and required future proof. | Intake explicitly does not unblock implementation by itself. |
| BepInEx upstream release state | `https://github.com/BepInEx/BepInEx/releases` inspected 2026-08-29 | Shows BepInEx 5.4.23.5 as latest v5 LTS and BepInEx 6.0.0-pre.2 as pre-release; v6 pre-release warns BepInEx 5 plugins do not work with it. | Upstream public state only; no FoA runtime proof. |
| BepInEx IL2CPP installation docs | `https://docs.bepinex.dev/master/articles/user_guide/installation/unity_il2cpp.html` inspected 2026-08-29 | Documents distinct Unity IL2CPP packages and first-run generation behavior. | Generic BepInEx guidance, not FoA-specific proof. |
| BepInEx IL2CPP interop source | `https://raw.githubusercontent.com/BepInEx/BepInEx/master/Runtimes/Unity/BepInEx.Unity.IL2CPP/Il2CppInteropManager.cs` inspected 2026-08-29 | Shows `UpdateInteropAssemblies`, `UnityBaseLibrariesSource`, local `unity-libs` zip support, `GlobalMetadataPath`, `GameAssemblyPath`, Cpp2IL, Il2CppInterop generator, and `assembly-hash.txt`. | Upstream source behavior only; exact FoA IL2CPP build remains unproven. |

## Goal

FoA Loader begins dual-backend support as one product line:

1. Preserve the proven Mono/BepInEx5 package lane for Windows x64 Unity Mono.
2. Add a separate IL2CPP/BepInEx6 package lane for Windows x64 Unity IL2CPP.
3. Allow one adaptive FoA Loader distribution to contain both backend payloads when approved.
4. Activate exactly one backend in the game root after detection and explicit desired-state reconciliation.
5. Refuse ambiguous, mixed, custom, or unsafe states instead of overwriting them.

## Non-Goals

- Do not migrate the Mono track to BepInEx 6.
- Do not load Mono and IL2CPP backends simultaneously.
- Do not treat `BepInEx/` as a loader-owned directory.
- Do not delete or rewrite user plugins, configs, cache, generated interop output, or foreign files without explicit adoption policy and receipts.
- Do not ship pregenerated FoA IL2CPP interop proxies until legal redistribution, cache binding, and exact build-fingerprint questions are resolved.
- Do not claim IL2CPP support, migration safety, or release readiness until the required proof lanes pass.

## Backend Lanes

### Mono lane

Current baseline:

```text
product: FoA Mono Loader
runtime: Windows x64 Unity Mono
BepInEx: 5.4.23.5
Doorstop: 4.5.0 official Windows verbose build
package docs: docs/FOA_MONO_LOADER.md
current documented package version: 1.13.1
plugin API surface: BepInEx v5, BepInEx.dll, BepInPlugin, BaseUnityPlugin
```

The Mono lane remains stable. Future work may add shared FoA Loader front-door detection and state records around it, but must not change the v5 assembly surface or redirect this lane to BepInEx 6.

### IL2CPP lane

Candidate baseline:

```text
product: FoA Loader IL2CPP backend
runtime: Windows x64 Unity IL2CPP
BepInEx: BepInEx 6 IL2CPP line, exact build to be selected
interop: BepInEx IL2CPP local generation unless a later decision approves pregenerated proxies
package docs: not yet created
plugin API surface: BepInEx 6 IL2CPP, not BepInEx 5 compatibility
```

The IL2CPP lane is a new backend lane, not a rewrite of the Mono lane. It must have its own payload manifest, package validation, runtime log diagnostics, interop completeness checks, and launch receipts.

## Package Shape

Preferred research direction:

```text
FoA_Loader_win_x64_<version>.zip
  FoALoader/
    tools/
    scripts/
    payloads/
      mono-bepinex5/
      il2cpp-bepinex6/
    state/
    logs/
    reports/
```

The release archive may contain both payloads. The deployed game root must not activate both. `FoALoader.Tools.exe` and package-local scripts should be the front door for detection, deployment, repair, migration, diagnostics, and support bundles.

## Runtime Detection

Detection must be multi-signal and fail closed. Candidate state domain:

```text
NO_LOADER
FOA_LOADER_MONO
FOA_LOADER_IL2CPP
KNOWN_STOCK_BEPINEX5
KNOWN_STOCK_BEPINEX6
CUSTOM_BEPINEX
PARTIAL_OR_CORRUPT
MIXED_BACKENDS
UNKNOWN_LOADER
```

Detector inputs must remain separated:

```text
game_runtime:
  - verified executable path
  - Data folder identity
  - Mono managed assemblies or IL2CPP GameAssembly/global-metadata evidence
  - exact file hashes and timestamps

loader_install:
  - root proxy identity
  - Doorstop config target
  - BepInEx core file identities
  - FoALoader manifest and installed-state receipt
  - BepInEx v5/v6 marker files

desired_backend:
  - explicit user/tool selection
  - auto-selected only when game runtime is unambiguous and installed loader state is safe
```

Absent `GameAssembly.dll` must not alone prove Mono. Present `GameAssembly.dll` must not alone prove FoA IL2CPP. A missing or contradictory signal returns `UNKNOWN_LOADER`, `PARTIAL_OR_CORRUPT`, or `MIXED_BACKENDS` with diagnostics rather than mutation.

## Ownership Model

Release manifests and install receipts have different jobs:

```text
release_manifest:
  - lists package payload files and expected hashes
  - records component identity, source commit, backend lane, license notice, and package version

install_receipt:
  - records files actually deployed to a game root
  - records original file hashes when replacing/adopting known stock files
  - records owner class per file or component
  - records backend lane, detector state, transaction ID, and validation evidence
```

Allowed owner classes:

```text
COMMON_OWNED
MONO_OWNED
IL2CPP_OWNED
GENERATED_OWNED
ADOPTED_LEGACY_OWNED
PRESERVED_USER_PATH
FOREIGN_OBSERVED
UNKNOWN_OBSERVED
MIXED_CONFIGURABLE_PATH
```

Ownership is file/component-specific. `BepInEx/plugins`, `BepInEx/config`, `BepInEx/cache`, `BepInEx/interop`, and unknown files under `BepInEx/core` are not loader-owned merely because they live under `BepInEx/`.

## State Machine

Default transition matrix:

| Current install | Verified game runtime | Desired backend | Default action |
| --- | --- | --- | --- |
| `NO_LOADER` | Mono | Mono | Deploy Mono candidate. |
| `NO_LOADER` | IL2CPP | IL2CPP | Deploy IL2CPP candidate. |
| `FOA_LOADER_MONO` | Mono | Mono | Validate or repair Mono only. |
| `FOA_LOADER_IL2CPP` | IL2CPP | IL2CPP | Validate or repair IL2CPP only. |
| `FOA_LOADER_MONO` | IL2CPP | IL2CPP | Migration candidate with confirmation and rollback. |
| `FOA_LOADER_IL2CPP` | Mono | Mono | Migration candidate with confirmation and rollback. |
| `KNOWN_STOCK_BEPINEX5` | Mono | Mono | Adoption candidate with confirmation and backup. |
| `KNOWN_STOCK_BEPINEX6` | IL2CPP | IL2CPP | Adoption candidate with confirmation and backup. |
| `CUSTOM_BEPINEX` | Any | Any | Refuse by default; expert workflow only. |
| `PARTIAL_OR_CORRUPT` | Any | Any | Diagnose and recover from receipt/journal if possible. |
| `MIXED_BACKENDS` | Any | Any | Refuse activation; require guided cleanup or recovery. |
| `UNKNOWN_LOADER` | Unknown | Any | Refuse mutation. |

No transition may use a whole-directory `BepInEx/` replacement as the default operation.

## Transaction Model

Each mutating operation must follow this shape:

1. Preflight no active FoA process and no active lock on target files.
2. Capture detector state, selected backend, package manifest hash, source commit, and current file inventory.
3. Stage selected backend payload outside active target paths.
4. Verify staged file hashes against the release manifest.
5. Back up replaced/adopted files with original hashes and restore paths.
6. Replace only loader-owned or explicitly adopted files.
7. Preserve user and foreign paths.
8. Write `FoALoader/state/FoALoader.installed-state.json`.
9. Write `FoALoader/state/FoALoader.last-transaction.json`.
10. Run backend-specific package/deployment health checks.
11. On failure, roll back changed files and write failed transaction evidence.

Rollback must not depend on the release archive still existing. The installed-state receipt and backup records must be sufficient to repair or undo the last operation.

## IL2CPP Interop Policy

Initial IL2CPP backend design should use BepInEx's normal IL2CPP interop generation flow:

```text
GameAssembly.dll
global-metadata.dat
Unity base libraries
Cpp2IL
Il2CppInterop generator
BepInEx/interop
assembly-hash.txt
```

Offline operation can be supported by bundling or directing the user to place the matching Unity base-libraries zip under `unity-libs`, because upstream BepInEx supports local zip use through `UnityBaseLibrariesSource`.

FoA Loader must add its own interop completeness receipt before declaring IL2CPP readiness. The BepInEx `assembly-hash.txt` is useful but not sufficient as a full FoA Loader receipt because it does not prove every file expected by FoA Loader exists, nor does it replace the install receipt.

Candidate FoA interop fingerprint fields:

```text
game_assembly_sha256
global_metadata_sha256
unity_version
bepinex_il2cpp_component_version_or_commit
cpp2il_version
il2cppinterop_generator_version
unity_base_libraries_zip_sha256
unity_base_libraries_extracted_hashes
rename_map_sha256
interop_output_inventory_hashes
foa_loader_backend_manifest_sha256
```

## Tooling Impact

Future implementation should extend the existing FoA Loader tool contract rather than fork user workflows:

```text
FoALoader.Tools.exe:
  - Detect Runtime
  - Select Backend
  - Validate Active Backend
  - Repair Active Backend
  - Migrate Backend
  - Recover Last Transaction
  - Unblock Files
  - Run Game Check
  - Support Bundle

FoALoader/scripts:
  - detector script
  - state/receipt script
  - transaction script
  - backend-specific package verifier
  - backend-specific deployment health script
  - migration/recovery script
```

Mono commands may keep their existing names for compatibility. Shared commands should be introduced only after the state model is implemented and tests prove compatibility with existing Mono package behavior.

## Validation Plan

Static/document validation:

```text
docs exist and identify authority limits
Mono lane still pins BepInEx 5.4.23.5 and Doorstop 4.5.0
IL2CPP lane docs identify exact BepInEx6 source/build before packaging
manifest schema distinguishes release manifest from install receipt
detector fixtures cover every state
```

Package validation:

```text
Mono-only package gate remains green
dual-payload archive validates both payload manifests
active install contains one backend target only
mixed v5/v6 active files fail validation
missing/corrupt proxy, config, preloader, core, interop files produce deterministic findings
```

Transaction validation:

```text
clean deploy
idempotent validate
repair corrupted owned file
preserve modified user plugin/config
rollback mid-operation failure
recover from failed last transaction
safe uninstall removes only loader-owned files
stock BepInEx adoption requires confirmation and backup
custom BepInEx refuses by default
```

Runtime validation:

```text
Mono launch records Doorstop/native proxy evidence
Mono launch records BepInEx chainloader log evidence
Mono plugin-load readiness requires CHAINLOADER_LOG_PRESENT
IL2CPP launch records BepInEx6 IL2CPP bootstrap evidence
IL2CPP first run records interop generation or valid cache evidence
IL2CPP plugin-load readiness is proven separately from Mono
migration Mono->IL2CPP and IL2CPP->Mono is tested on disposable installs
```

Support validation:

```text
support bundle redacts deployment root and username
support bundle includes detector, manifest, receipt, transaction, package, plugin, log, and interop evidence
support bundle does not include raw plugin DLLs, saves, screenshots, or AppData
```

## Implementation Sequence

1. Add detector/state model design and fixtures without changing deployment behavior.
2. Add release-manifest versus install-receipt schema and tests.
3. Refactor existing Mono deploy/repair/uninstall code to use the shared transaction model while preserving the current Mono package contract.
4. Add shared FoA Loader tool front-door UI for detection, backend identity, and active-backend health.
5. Add IL2CPP backend source identity, license notices, and package payload manifest.
6. Add IL2CPP package/deployment verification.
7. Add IL2CPP interop fingerprint/completeness receipt.
8. Add migration and recovery flows after both backend lanes validate independently.
9. Add disposable-install runtime launch proof for Mono and IL2CPP.
10. Only after all required gates pass, prepare release notes and public support wording.

## Blockers Before Implementation

- Exact IL2CPP FoA runtime fingerprint is recorded in `docs/evidence/foa-il2cpp-runtime-fingerprint-steam-public-build-24246014-2026-08-30.json` for Steam app `1466060`, public build `24246014`.
- BepInEx6 IL2CPP source/build selection has a hashed payload and runtime record in `docs/evidence/bepinex6-il2cpp-be785-payload-layout-and-runtime-2026-08-30.json`: upstream bleeding-edge build `785` at commit `6abdba4`, asset SHA-256 `2a7cbf74d26abe4765c3e662db1721b923bac39849ebfef2ca5dc7de7e2d9b7f`; it parsed FoA metadata `31.1`, generated interop assemblies, loaded all three packaged FoA plugins, and reached chainloader startup complete.
- IL2CPP interop strategy is not accepted beyond the initial local-generation candidate.
- Pregenerated proxy redistribution is not approved.
- Detector fixture set is implemented as the first synthetic classification harness in `scripts/foa-loader/Test-FoALoaderRuntimeDetectorFixtures.ps1`; it does not prove runtime compatibility.
- Release-manifest and install-receipt schemas are not implemented.
- Transaction/failure-injection tests for backend migration are not implemented.
- No live IL2CPP FoA launch proof exists in this repository.

## Planning Disposition

```text
planning_status: RESEARCH_REQUIRED
implementation_authority: NOT_GRANTED_BY_THIS_PLAN
mono_lane: PRESERVE_CURRENT_V5_TRACK
il2cpp_lane: ADD_SEPARATE_V6_BACKEND_AFTER_SOURCE_AND_RUNTIME_PROOF
package_model: ONE_ARCHIVE_MAY_CONTAIN_BOTH_PAYLOADS
activation_model: EXACTLY_ONE_BACKEND_ACTIVE
ownership_model: FILE_OR_COMPONENT_SCOPED
whole_bepinex_swap: REJECTED_AS_DEFAULT
runtime_claim: NOT_ESTABLISHED
release_claim: NOT_ESTABLISHED
detector_fixture_status: SYNTHETIC_CLASSIFICATION_HARNESS_UPDATED_FROM_INSPECTED_BEPINEX6_PAYLOAD
```

Next researched task:
- Implement the IL2CPP package manifest/install-receipt lane and migration guard on a disposable copy of the captured Steam public IL2CPP build, using the captured BepInEx6 payload marker set and refusing the live `FOA_LOADER_MONO` on IL2CPP state until rollback evidence exists.
