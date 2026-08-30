# Moderation Packet Validation Receipt

Validation date: 2026-08-30

## Artifact Identity

| Check | Result |
| --- | --- |
| Release ZIP SHA-256 | `d7a6eba9847a1a233ab90eb8a45b024dab6e7f87a5434e1cd8d8bb09db670cfd` |
| Release `.sha256` matches | PASS |
| Release attestation matches | PASS |
| Attested source commit | `6d61aa53b0e63eab691ffe4a20006f194ae521a7` |
| Clean source ZIP SHA-256 | `43f8b5a2cfd0bb0e033a7adb0b3a32e5d09e1e5ac013cde2ab6b63721a708c69` |
| Source `.sha256` matches | PASS |

## Static Validation

| Check | Result |
| --- | --- |
| Universal package layout | PASS |
| Runtime detector fixtures | PASS, 10 cases |
| PowerShell parsing | PASS, 18 scripts, 0 parse errors |
| Clean source archive | PASS, 177 entries, no `.git`, `bin`, or `obj` entries |
| Clean source contains build source | PASS, `build.cake` present |
| Clean source contains helper source | PASS, 18 PowerShell scripts present |
| Clean source contains desktop-tool source | PASS, `FoALoader.Tools/Program.cs` present |

Source inspection found no helper use of `Invoke-Expression`, `FromBase64String`, `Invoke-WebRequest`, `WebClient`, `HttpClient`, `Start-BitsTransfer`, `Set-MpPreference`, or `Add-MpPreference`. The only source-script text occurrence of `EncodedCommand` is an assertion in `Test-FoAMonoLoaderPackageLayout.ps1` requiring the desktop tool to refuse encoded-command mode.

## Microsoft Defender

| Field | Value |
| --- | --- |
| Engine | `1.1.26070.7` |
| Signature | `1.457.411.0` |
| Signature last updated | 2026-08-30 07:24:12 local time |
| Real-time protection | Enabled |
| Release ZIP result | No threats found, exit code 0 |
| Clean source ZIP result | No threats found, exit code 0 |

The scans used `MpCmdRun.exe -Scan -ScanType 3 -File ... -DisableRemediation` against the exact archives recorded above. This receipt records one local scanner and definition set; it does not claim universal antivirus or reputation approval.

## Known Release Condition

The build is Authenticode-unsigned and intentionally reports `UnsignedDev`. The archive hash, attestation, embedded script digest allowlist, plain-text scripts, and pinned upstream component identity improve inspectability but do not replace a future CA-issued publisher signature.

