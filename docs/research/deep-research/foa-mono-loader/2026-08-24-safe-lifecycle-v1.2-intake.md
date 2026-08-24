# Deep Research Intake - FoA Mono Loader Safe Lifecycle v1.2

## Intake Metadata

- Source title: Executive Summary - FoA Mono Loader safe lifecycle v1.2
- Source kind: User-provided pasted Deep Research-style report
- Source attachment ID: `9fca190f-8ac8-4c79-bbb1-5768c6a27e17/pasted-text.txt`
- Raw source byte count: `35968`
- Raw source SHA-256: `8899d246bfeb7ba38c573d17de64ec44d46b894a31477d22a8d02f7c29189f76`
- Raw source last-write timestamp: `2026-08-23T23:56:33Z`
- Intake date: `2026-08-24`
- Intake repository branch: `codex/foa-v5-loader-framework`
- Intake repository commit inspected: `e390d6101e82550f07e7ea2b77874334d74d1427`
- Derivative status: cleaned derivative and intake summary, not a byte-for-byte copy
- Authority state: `intake`
- Allowed usage: discovery, indexing, backlog triage, planning-only leads
- Forbidden usage: implementation authority, runtime claim, compatibility claim, release readiness, public-current claim, silent promotion

## Scope And Staleness

The report describes FoA Mono Loader `v1.1.3` and recommends a `v1.2` safe lifecycle. The inspected loader repository is already at `1.6.1` in `build.cake`, the package layout gate, the Vortex contract, and the FoA loader documentation. Therefore the report is stale as a snapshot of current functionality.

This intake preserves useful direction, but every recommendation remains a candidate task until checked against current source and validated.

## Source Review

The pasted report states that it cites the Nexus page, BepInEx/UnityDoorstop documentation, Windows/.NET documentation, and modding references. The pasted artifact does not include durable URLs or line-level citations for those references. Underlying public sources were not resolved during this intake.

Repository evidence inspected during intake:

| Evidence | Locator | What It Establishes | Limit |
| --- | --- | --- | --- |
| Current loader release docs | `docs/FOA_MONO_LOADER.md` | Current package is `1.6.1`; support bundles, plugin inventory, report viewer, log organization, Zone.Identifier removal, and release gate are already documented. | Documentation does not prove live game runtime. |
| Installer wrapper source | `scripts/foa-loader/Invoke-FoAMonoLoaderInstaller.ps1` | Current installer modes are `Check`, `Repair`, `Deploy`, `Unblock`, and `OrganizeLogs`; repair/deploy use `Copy-Item` through `Copy-ManifestFiles`. | This source inspection does not prove failure behavior under locked files or power loss. |
| Package layout gate | `scripts/foa-loader/Test-FoAMonoLoaderPackageLayout.ps1` | Current gates assert `1.6.1`, report viewer support, installed-runtime desktop target, Zone.Identifier handling, and current installer modes. | Static gate does not prove transactional rollback. |
| Installer integration gate | `scripts/foa-loader/Test-FoAMonoLoaderInstallerIntegration.ps1` | Current tests cover manifest repair/deploy, Zone.Identifier removal, plugin inventory, and support utilities. | Existing tests do not establish File.Replace rollback semantics. |

## Retained Planning Leads

| Lead ID | Report Recommendation | Current Intake Disposition | Allowed Use |
| --- | --- | --- | --- |
| `DR-FOA-SAFE-001` | Transactional deploy/repair with rollback using atomic replace and backups. | Still a strong candidate. Current installer source uses `Copy-Item` for manifest files and has no inspected transaction journal. | Planning lead for a P0 lifecycle implementation task. |
| `DR-FOA-SAFE-002` | Managed-file ownership tracking and safe uninstall. | Still a candidate. Current installer mode set does not include `Uninstall`; no installed-state ownership record was identified in the inspected paths. | Planning lead for ownership/uninstall design and tests. |
| `DR-FOA-SAFE-003` | Automatic target/runtime detection before mutation. | Candidate with unresolved scope. Current intake did not complete a full game-root detector review. | Planning lead only. Requires source review and validation design. |
| `DR-FOA-SAFE-004` | Layered health-check UI. | Partially superseded by current `1.6.1` report viewer/package-health work. Full stage checklist status is not assessed here. | UX backlog lead after source review. |
| `DR-FOA-SAFE-005` | One-click support report. | Substantially superseded by current `1.6.1` support-bundle and diagnostics utilities. | Historical/context only unless a gap is identified. |
| `DR-FOA-SAFE-006` | Self-contained .NET build. | Conflicts with the current explicit installed-runtime lane documented and gated for `net8.0-windows`. | Deferred. Needs a new user decision before changing package size/runtime policy. |
| `DR-FOA-SAFE-007` | Code signing and signed manifests. | Useful but not evidenced or implemented by this intake. | Security backlog lead only. |

## Blocked Or Unsupported Claims

- The report's public-source citations are not durable in the pasted copy. Any claim depending on Nexus, BepInEx, Doorstop, Windows, .NET, or licensing sources needs source inspection before promotion.
- The report cannot prove FoA runtime behavior, live plugin loading, installer failure atomicity, power-loss behavior, or antivirus behavior.
- The report cannot authorize implementation by itself. It is an `E1` research context artifact.

## Candidate Next Task

Implement the P0 safe lifecycle foundation in the current `1.6.1` loader line:

- add transactional deploy/repair file replacement with per-operation rollback evidence;
- add an installed-state ownership record for managed files;
- add a safe uninstall or undo path that removes/restores only loader-owned files and preserves plugins/user files;
- update installer integration tests to inject mid-operation failures and prove rollback/state records.

This candidate task still requires current source inspection, an implementation plan, scoped mutation, and validation against the final source state.
