# FoA Loader Signing And Upload Checklist

This package intentionally contains a BepInEx/Doorstop proxy DLL and repair scripts. Some upload hosts and antivirus systems treat that shape as suspicious even when the files are expected for Unity Mono mod loading.

## Current State

- `FoALoader.Tools.exe` and `FoALoader.Tools.dll` are currently treated as `UnsignedDev`.
- `winhttp.dll` is the UnityDoorstop proxy DLL required for BepInEx bootstrap.
- `FoALoader\scripts` contains plain-text PowerShell repair, validation, log organization, plugin inventory, duplicate-plugin resolver, and support bundle tools.
- `FoALoader.manifest.json`, the `.sha256` sidecar, and `.attestation.json` provide file-level and archive-level provenance.
- `scripts\foa-loader\FoALoader.nexus-reputation-lock.json` pins the latest accepted Nexus upload hash and the upload-sensitive hashes for `FoALoader.Tools.exe`, `FoALoader.Tools.dll`, `winhttp.dll`, and `FoALoader.manifest.json`.

## Nexus Reputation Lock

Unsigned upload reputation is hash-based. A small source edit can produce a new zip hash, a new manifest/changelog/attestation hash, or a new `FoALoader.Tools.*` hash. Nexus and antivirus scanners then treat the upload as a new unknown package.

Before uploading, run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Test-FoALoaderNexusReputationLock.ps1 -PackageRoot .\bin\dist\win_x64 -ArtifactPath .\bin\dist\FoA_Mono_Loader_win_x64_v1.13.0_BepInEx_5.4.23.5.zip
```

The release gate runs this by default. If it reports `REPUTATION_RESET_REQUIRED`, do not upload that rebuilt zip. Keep using the previously accepted artifact from `mod-releases` until a deliberate new scanner/reputation cycle is approved.

Only use the explicit override when a new public upload hash is intentional:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Test-FoAMonoLoaderReleaseGate.ps1 -PackageRoot .\bin\dist\win_x64 -AllowNexusReputationReset
```

`-SkipNexusReputationLock` is for non-upload local validation only. It must not be used to approve a Nexus upload candidate.

## Public Signed Release Path

1. Obtain an Authenticode code-signing certificate for the publisher identity.
2. Build the release package from a clean committed source state.
3. Sign `FoALoader.Tools.exe` and `FoALoader.Tools.dll`.
4. Timestamp both signatures.
5. Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\FoALoader\scripts\Test-FoALoaderSigningReadiness.ps1 -PackageRoot . -ExpectedState SignedRelease
```

6. Run the package verifier and release gate after signing so `FoALoader.manifest.json`, `.sha256`, and `.attestation.json` match the signed binaries.
7. Upload the zip, `.sha256`, `.attestation.json`, `FoALoader.security-notes.txt`, and signing-readiness output together.

## Clean Upload Checklist

- State that `winhttp.dll` is UnityDoorstop for BepInEx, not a network payload.
- State that the package targets Tainted Grail: The Fall of Avalon Windows x64 Unity Mono.
- Include the exact BepInEx and UnityDoorstop versions from `FoALoader.manifest.json`.
- Include the release SHA-256 and attestation JSON.
- Confirm `Test-FoALoaderNexusReputationLock.ps1` returns `NEXUS_ACCEPTED_HASH_MATCH`, or explicitly record that a new scanner/reputation cycle was approved.
- Include `FoALoader.security-notes.txt`.
- Include `FoALoader.upload-checklist.txt`.
- Include `README_FIRST_EXTRACT_ALL.txt`.
- Confirm no loose `FoALoader.Tools.assets` directory is present.
- Confirm helper scripts are under `FoALoader\scripts`, not dumped in the package root.
- Confirm the desktop tool is framework-dependent multi-file and users must extract the whole zip before launching `FoALoader.Tools.exe`.
- If the host flags the archive, submit the security notes, manifest, release hash, attestation, and signing-readiness output as the false-positive packet.

## User Launch Rule

Do not run only `FoALoader.Tools.exe` from inside the compressed zip view. Extract the whole archive first so these adjacent files stay beside it:

- `FoALoader.Tools.dll`
- `FoALoader.Tools.deps.json`
- `FoALoader.Tools.runtimeconfig.json`
- `FoALoader\scripts\...`

If those files are missing beside the executable, the desktop tool cannot start correctly.
