# Build And Verification

## Source Identity

Build the release from commit:

```text
6d61aa53b0e63eab691ffe4a20006f194ae521a7
```

Repository origin:

```text
https://github.com/theb0yys/BepInEx-Tainted-Grail.git
```

The repository contains the `submodules/BepInEx.Harmony` git submodule. A Git archive records the gitlink but does not embed that submodule's files, so initialize submodules before building a cloned checkout:

```powershell
git submodule update --init --recursive
```

## Toolchain

- Windows x64
- Git with submodule support
- A .NET SDK capable of building the repository projects
- Windows PowerShell 5.1 for helper-script validation
- Cake.Tool 2.0.0, restored from `.config/dotnet-tools.json`

`build.ps1` sets the repository as its working directory, disables .NET first-run and telemetry output, restores the local Cake tool, and passes supplied arguments to Cake.

## Pinned Components

| Component | Selection |
| --- | --- |
| FoA Loader | 1.13.1 |
| BepInEx Mono | 5.4.23.5 |
| UnityDoorstop | 4.5.0, Windows verbose |
| BepInEx IL2CPP | `bepinex_be/785`, commit `6abdba4` |
| BepInEx IL2CPP asset | `BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.785+6abdba4.zip` |
| IL2CPP asset SHA-256 | `2a7cbf74d26abe4765c3e662db1721b923bac39849ebfef2ca5dc7de7e2d9b7f` |

The selected IL2CPP asset is downloaded only during the build. `build.cake` hashes it before extraction and aborts if the digest differs.

## Build

From the repository root:

```powershell
.\build.ps1 --target=Pack
```

Primary outputs:

```text
bin/dist/win_x64/
bin/dist/win_x64_universal/
bin/dist/FoA_Mono_Loader_win_x64_v1.13.1_BepInEx_5.4.23.5.zip
bin/dist/FoA_Universal_Loader_win_x64_v1.13.1_BepInEx5_5.4.23.5_BepInEx6_v6.0.0-be.785+6abdba4.zip
```

The Pack task also writes `.sha256` and `.attestation.json` beside both FoA release archives. Do not recompress or modify the ZIP after those sidecars are generated.

The desktop application is framework-dependent and multi-file. Single-file publishing, self-extraction, trimming, and ReadyToRun are disabled. `FoALoader.Tools.exe` must remain beside its `.dll`, `.deps.json`, `.runtimeconfig.json`, and `FoALoader/scripts` directory.

## Verify Archive Identity

```powershell
$zip = '.\bin\dist\FoA_Universal_Loader_win_x64_v1.13.1_BepInEx5_5.4.23.5_BepInEx6_v6.0.0-be.785+6abdba4.zip'
(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
Get-Content -LiteralPath "$zip.sha256"
Get-Content -LiteralPath "$zip.attestation.json"
```

Expected archive SHA-256:

```text
d7a6eba9847a1a233ab90eb8a45b024dab6e7f87a5434e1cd8d8bb09db670cfd
```

## Static Package Gates

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Test-FoAUniversalLoaderPackageLayout.ps1 -RepositoryRoot $PWD -PackageRoot .\bin\dist\win_x64_universal

powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Test-FoALoaderRuntimeDetectorFixtures.ps1 -RepositoryRoot $PWD

powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Verify-FoAMonoLoaderPackage.ps1 -PackageRoot .\bin\dist\win_x64

powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\foa-loader\Test-FoAMonoLoaderReleaseGate.ps1 -RepositoryRoot $PWD -PackageRoot .\bin\dist\win_x64 -ArtifactPath .\bin\dist\FoA_Mono_Loader_win_x64_v1.13.1_BepInEx_5.4.23.5.zip
```

The universal package gate verifies inactive backend layout, pinned component identities, manifests, desktop-tool files, helper-script integrity declarations, and the one-backend activation model. Detector fixtures exercise every defined runtime and installed-loader state without changing a real game directory.

## Script Security Inspection

The script sources are under `scripts/foa-loader`. Useful negative-pattern checks are:

```powershell
rg -n "Invoke-Expression|\biex\b|-EncodedCommand|FromBase64String" .\scripts\foa-loader
rg -n "Invoke-WebRequest|WebClient|HttpClient|Start-BitsTransfer" .\scripts\foa-loader
rg -n "Set-MpPreference|Add-MpPreference" .\scripts\foa-loader
```

An empty result is expected for all three commands. The full script purposes and mutation boundaries are documented in `SCRIPT_REFERENCE.md`.

## Microsoft Defender Scan

After building, scan both the archive and extracted directory with current definitions:

```powershell
$defender = "$env:ProgramFiles\Windows Defender\MpCmdRun.exe"
& $defender -SignatureUpdate
& $defender -Scan -ScanType 3 -File (Resolve-Path $zip)
& $defender -Scan -ScanType 3 -File (Resolve-Path '.\bin\dist\win_x64_universal')
```

Record the definition version and scan result with the moderation submission. A clean local scan is evidence for that scanner and definition set; it is not a guarantee that every host will make the same reputation decision.

## Runtime Validation Scope

The included IL2CPP evidence applies to Steam public build `24246014`, game version `1.25.029`, Unity `6000.0.64f1`, and BepInEx build 785. The evidence records loader startup, plugin load, and generated interop receipts for that captured build. Runtime validation does not authorize an automatic migration over an existing opposite backend unless rollback-backed migration is separately implemented and proven.

