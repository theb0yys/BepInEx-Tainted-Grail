# FoA Loader Signing And Upload Checklist

This package intentionally contains a BepInEx/Doorstop proxy DLL and repair scripts. Some upload hosts and antivirus systems treat that shape as suspicious even when the files are expected for Unity Mono mod loading.

## Current State

- FoA Loader `1.13.1` treats `FoALoader.Tools.exe` and `FoALoader.Tools.dll` as `UnsignedDev` until a trusted publisher certificate is supplied.
- `winhttp.dll` is the UnityDoorstop proxy DLL required for BepInEx bootstrap.
- `FoALoader\scripts` contains plain-text PowerShell repair, validation, log organization, plugin inventory, duplicate-plugin resolver, and support bundle tools.
- `FoALoader.manifest.json`, the `.sha256` sidecar, and `.attestation.json` provide file-level and archive-level provenance.
- The desktop tool uses framework-dependent multi-file packaging. Single-file, trimming, ReadyToRun, and self-extracting content modes are disabled.
- PowerShell scripts remain plain text for moderator and user inspection. `FoALoader.Tools.dll` embeds only their SHA-256 allowlist and refuses modified, unexpected, command-mode, or encoded-command execution.
- Current helper scripts contain no `Invoke-Expression`, encoded command, download client, or Microsoft Defender preference/exclusion changes.

Embedding or encoding the scripts themselves is not used. It would hide reviewable behavior and require extraction or decoding at runtime. The current design keeps the scripts visible while binding GUI execution to the compiled allowlist.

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
8. Scan both the final zip and its extracted directory with current antivirus definitions after signing and manifest regeneration.

A self-signed certificate is not a public-release mitigation. Use one consistent CA-trusted publisher identity; changing identities prevents publisher reputation from carrying forward. A valid signature improves publisher attribution, but a new binary can still show a SmartScreen warning while reputation accumulates.

## Clean Upload Checklist

- State that `winhttp.dll` is UnityDoorstop for BepInEx, not a network payload.
- State that the package targets Tainted Grail: The Fall of Avalon Windows x64 Unity Mono.
- Include the exact BepInEx and UnityDoorstop versions from `FoALoader.manifest.json`.
- Include the release SHA-256 and attestation JSON.
- Include `FoALoader.security-notes.txt`.
- Include `FoALoader.upload-checklist.txt`.
- Include `README_FIRST_EXTRACT_ALL.txt`.
- Confirm no loose `FoALoader.Tools.assets` directory is present.
- Confirm helper scripts are under `FoALoader\scripts`, not dumped in the package root.
- Confirm the desktop tool is framework-dependent multi-file and users must extract the whole zip before launching `FoALoader.Tools.exe`.
- Confirm `TrustedScripts.json` is embedded in `FoALoader.Tools.dll`, is not shipped as a loose trust file, and every packaged script matches the embedded digest.
- If the host flags the archive, submit the security notes, manifest, release hash, attestation, and signing-readiness output as the false-positive packet.

## User Launch Rule

Do not run only `FoALoader.Tools.exe` from inside the compressed zip view. Extract the whole archive first so these adjacent files stay beside it:

- `FoALoader.Tools.dll`
- `FoALoader.Tools.deps.json`
- `FoALoader.Tools.runtimeconfig.json`
- `FoALoader\scripts\...`

If those files are missing beside the executable, the desktop tool cannot start correctly.

## Microsoft References

- SmartScreen reputation: https://learn.microsoft.com/windows/apps/package-and-deploy/smartscreen-reputation
- PowerShell execution policies and the application-owned security-model use of `Bypass`: https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies
- .NET single-file extraction behavior: https://learn.microsoft.com/dotnet/core/deploying/single-file/overview
