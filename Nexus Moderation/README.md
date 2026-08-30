# FoA Universal Loader - Nexus Moderation Packet

This directory documents the source and release artifacts submitted for inspection. It is intended to let a moderator verify exactly what is shipped, how it is built, why PowerShell is present, and which files can change a game installation.

## Canonical Release Identity

| Field | Value |
| --- | --- |
| Product | FoA Universal Loader |
| Version | 1.13.1 |
| Target game | Tainted Grail: The Fall of Avalon |
| Target runtimes | Windows x64 Unity Mono and Windows x64 Unity IL2CPP |
| Source commit | `6d61aa53b0e63eab691ffe4a20006f194ae521a7` |
| Mono backend | BepInEx 5.4.23.5, UnityDoorstop 4.5.0 Windows verbose x64 |
| IL2CPP backend | BepInEx 6.0.0-be.785+6abdba4, official Unity.IL2CPP win-x64 asset |
| Release archive | `FoA_Universal_Loader_win_x64_v1.13.1_BepInEx5_5.4.23.5_BepInEx6_v6.0.0-be.785+6abdba4.zip` |
| Release SHA-256 | `d7a6eba9847a1a233ab90eb8a45b024dab6e7f87a5434e1cd8d8bb09db670cfd` |
| Activation model | Exactly one backend active |
| Signing state | Unsigned development build |

The `.sha256` and `.attestation.json` files beside the release archive are part of the release. A ZIP whose digest does not match the value above is not this attested build.

## Packet Contents

```text
Nexus Moderation/
  README.md
  BUILD_AND_VERIFICATION.md
  SCRIPT_REFERENCE.md
  VALIDATION_RECEIPT.md
  PACKET_CONTENTS.sha256
  docs/
    upstream and runtime selection records
    runtime fingerprint evidence
    signing and upload notes
  release/
    FoA_Universal_Loader_...zip
    FoA_Universal_Loader_...zip.sha256
    FoA_Universal_Loader_...zip.attestation.json
  source/
    FoA_Universal_Loader_source_v1.13.1_commit_6d61aa5.zip
    FoA_Universal_Loader_source_v1.13.1_commit_6d61aa5.zip.sha256
```

The separately copied full repository checkout may contain local `.git`, `bin`, `obj`, downloaded upstream payloads, and test output. It is useful as working context but is not the canonical source upload. The clean source ZIP and its digest are the review input for source commit `6d61aa5`.

## What The Loader Does

The archive contains two inactive backend payloads. The root archive does not place an active Doorstop proxy beside the game executable. The runtime detector classifies the game as Mono or IL2CPP and classifies the installed loader state. The universal installer may deploy a backend only when those results permit an unambiguous action.

- Mono games select BepInEx 5.4.23.5.
- IL2CPP games select BepInEx 6 build 785.
- Both backends are never intentionally activated together.
- Mixed, partial, custom, unknown, or unsafe migration states are refused.
- Installer-owned files are recorded in manifests and transaction receipts.
- Plugin, config, cache, generated interop, and unrelated foreign files are not treated as owned merely because they are under `BepInEx`.

The IL2CPP selection is tied to the captured Steam public build `24246014`, game version `1.25.029`, Unity `6000.0.64f1`, and the evidence included under `docs/evidence`. A different game build requires the detector and runtime evidence to be revalidated.

## Files Commonly Flagged By Scanners

`winhttp.dll` is the native UnityDoorstop proxy used to start BepInEx inside a Unity game process. It is not an HTTP client and the loader scripts do not use it for networking.

The package also contains plain-text `.ps1` helper scripts for runtime detection, deployment, repair, package verification, diagnostics, plugin inventory, quarantine, duplicate resolution, log organization, and support-bundle creation. They remain visible instead of being embedded, encrypted, encoded, or extracted at runtime so moderators and users can inspect them directly.

The shipped helper scripts contain no:

- `Invoke-Expression` or `iex`
- `-EncodedCommand` execution
- Base64 command decoding
- `Invoke-WebRequest`, `WebClient`, `HttpClient`, or BITS download code
- Microsoft Defender exclusions or preference changes
- persistence, scheduled-task, service, registry-run-key, credential, or browser-data behavior

The desktop tool starts only the absolute Windows PowerShell executable in `-File` mode. It refuses `-Command` and `-EncodedCommand`, verifies every `.ps1` in the selected helper directory against SHA-256 values embedded in `FoALoader.Tools.dll`, and refuses modified or unexpected scripts.

`-ExecutionPolicy Bypass` is used because execution policy is a host policy and downloaded archives may carry Mark-of-the-Web. It does not bypass the loader's own hash allowlist. Direct CLI or mod-manager execution does not pass through the desktop allowlist, so the release archive SHA-256 must be verified before direct execution.

## Network And Build Boundary

The installed loader does not download its backends at runtime. Both backend payloads are already present in the release archive.

The build process downloads official UnityDoorstop assets and the selected official BepInEx 6 IL2CPP asset. The IL2CPP asset is pinned to SHA-256 `2a7cbf74d26abe4765c3e662db1721b923bac39849ebfef2ca5dc7de7e2d9b7f`; the build stops on a mismatch. Build and verification commands are listed in `BUILD_AND_VERIFICATION.md`.

## Signing Status

`FoALoader.Tools.exe`, `FoALoader.Tools.dll`, and the native Doorstop proxy are not Authenticode-signed in this build. The package reports `UnsignedDev` rather than presenting a self-signed certificate as public trust. SHA-256 sidecars, the package attestation, embedded script digests, plain-text scripts, pinned upstream identity, and reproducible validation provide inspection evidence, but they do not replace a future CA-issued publisher signature.
