# FoA Upstream Integration Policy

Status: mandatory for FoA/Tainted work in this repository.

## Purpose

`theb0yys/BepInEx-Tainted-Grail` is maintained as an upstream-tracking integration fork of BepInEx. The repository must remain able to consume future upstream BepInEx changes without accumulating broad FoA-specific merge debt.

The governing objective is simple:

> **Upstream changes are absorbed at an adapter/contract boundary, not propagated throughout FoA/Tainted feature code.**

## Architecture boundary

Preferred path:

```text
FoA/Tainted feature code
    -> FoA-owned semantic contract/facade
    -> FoA-owned adapter
    -> supported BepInEx extension seam
    -> upstream BepInEx implementation
```

If an upstream-supported seam cannot satisfy the requirement and a core/internal patch is genuinely unavoidable:

```text
FoA/Tainted feature code
    -> FoA-owned semantic contract/facade
    -> FoA-owned adapter / contract implementation
    -> smallest justified BepInEx-facing patch
    -> BepInEx internals
```

The patched BepInEx surface is an implementation detail. FoA/Tainted consumer code does not depend on it directly.

## Upstream ownership boundary

Treat the following as upstream-owned implementation surfaces unless a future upstream change establishes another owner:

```text
BepInEx.Core/
BepInEx.Preloader.Core/
Runtimes/NET/
Runtimes/Unity/
```

Their source is available for inspection and, when strictly necessary, a narrow patch. Availability of source does not make these directories the default location for FoA product behavior.

FoA-specific policy and semantics belong outside generic upstream core, including:

- FoA game/runtime product identity;
- FoA Loader deploy/repair/migration policy;
- FoA compatibility declarations/results/reason codes;
- Tainted Framework service/capability semantics;
- FoA Mod Manager presentation/aggregation semantics;
- FoA support-bundle or privacy policy;
- other game-specific behavior that is not a generic BepInEx concern.

## Adapter-first decision ladder

### A. `UPSTREAM_UNCHANGED`

An existing supported BepInEx seam satisfies the requirement and no upstream source change is required.

This is the preferred state.

### B. `UPSTREAM_EXTENSION`

The requirement is satisfied by FoA-owned adapter/extension code using a current BepInEx seam. Upstream implementation remains unchanged.

This is also preferred.

### C. `NARROW_UPSTREAM_PATCH_BEHIND_CONTRACT`

Evidence establishes that no existing BepInEx seam can provide the required capability. A minimal upstream-facing patch may be introduced only when:

1. the FoA-facing semantic contract/facade is defined first;
2. FoA/Tainted consumers reference that contract, not the patched symbol;
3. the adapter/contract implementation contains the upstream knowledge;
4. the patch is the smallest implementation change necessary;
5. FoA-specific policy remains outside upstream core;
6. adjacent upstream code is not refactored or reformatted unnecessarily;
7. the expected upstream synchronization cost is documented;
8. build/runtime proof required by the capability is defined.

### D. `HIGH_CONFLICT_UPSTREAM_PATCH`

A proposed design requires any of the following:

- broad changes across BepInEx core/preloader/runtime internals;
- duplicated or replaced chainloader/preloader lifecycle machinery;
- pervasive FoA-specific conditional branches in generic upstream code;
- public FoA/Tainted APIs exposing BepInEx internal/private implementation types;
- FoA/Tainted consumers directly referencing a fork-specific internal patch;
- large unrelated refactors required only to make FoA integration convenient.

This classification is **not implementation-ready**. Return to architecture/research and find another adapter or contract seam unless the repository owner explicitly authorizes a bounded exception.

## Contract requirements

A FoA-owned contract/facade must represent stable semantic needs, not the shape of today's BepInEx implementation.

Preferred contract concepts include, where actually required:

```text
runtime/backend identity
plugin lifecycle observations
backend/runtime capabilities
runtime diagnostics
loader environment observations
```

Avoid contract surfaces equivalent to:

```text
return this private chainloader dictionary
return this exact concrete BepInEx internal object
expose this FoA-patched internal field directly
```

A consumer should not need to change merely because upstream renames or reorganizes a concrete internal class while preserving the required semantic capability.

## Patch discipline

When BepInEx-owned source is changed:

- change only evidence-required files and symbols;
- do not combine FoA work with cleanup/refactoring/formatting churn;
- do not rename/move upstream types or directories unless the generic upstream-worthy change itself requires it;
- do not embed FoA-specific decision logic into generic chainloader/preloader/runtime code;
- keep comments and naming generic in upstream code when the patch represents a generic capability;
- keep game-specific translation inside the adapter/contract implementation;
- document upstream baseline identity and FoA delta in the PR.

## Upstream synchronization procedure

When synchronizing with a newer BepInEx upstream baseline:

1. establish the new upstream source/ref/commit being adopted;
2. inspect whether upstream now exposes a supported seam replacing any retained patch;
3. prefer deleting obsolete fork patches over carrying them forward;
4. update only the FoA adapter/contract implementation needed to map the new upstream behavior;
5. reapply a narrow internal patch only if it is still demonstrably necessary;
6. verify FoA/Tainted consumers do not gain direct dependency on new upstream internals;
7. rerun contract-level and claim-fit build/runtime validation;
8. record the new upstream baseline and retained FoA delta.

The expected long-term direction is **reduced fork delta**, not cumulative permanent modification of upstream internals.

## Pull-request checklist

Every FoA-facing PR in this repository must answer:

### Upstream identity

- Which upstream BepInEx ref/commit is this branch based on or intended to track?
- Does this PR modify upstream-owned files?

### Seam analysis

- Which existing BepInEx extension/API/lifecycle seam was inspected?
- Why is that seam sufficient or insufficient?

### FoA boundary

- What FoA-owned semantic contract/facade do consumers use?
- What FoA-owned adapter implements the contract?
- Do any FoA/Tainted consumers directly reference an internal/private or FoA-patched BepInEx symbol? The required answer is **no**, unless an explicit owner exception exists.

### Classification

Record exactly one:

```text
UPSTREAM_UNCHANGED
UPSTREAM_EXTENSION
NARROW_UPSTREAM_PATCH_BEHIND_CONTRACT
HIGH_CONFLICT_UPSTREAM_PATCH
```

### Patch justification

If upstream-owned files changed:

- why is the patch unavoidable?
- why is it generic/narrow enough to live at that point?
- what would be changed when future upstream internals move?
- why do consumers not need to change?

### Conflict surface

- Is there formatting/refactor/directory churn unrelated to the capability? The required answer is **no**.
- What files/symbols constitute the retained upstream delta?

### Validation

- What proves the FoA semantic contract still behaves correctly?
- What build/runtime validation is required for the changed capability?
- What verifies the adapter rather than today's incidental internal implementation shape?

## Review rejection conditions

Request changes when any of the following are true:

- a usable upstream seam was ignored in favor of modifying core;
- FoA-specific semantics appear in generic BepInEx core without a generic upstream reason;
- feature code bypasses the FoA-owned adapter/contract;
- the contract mirrors BepInEx internals rather than semantic project needs;
- an upstream patch is broader than required;
- unrelated upstream refactoring or formatting increases merge debt;
- a future upstream change would require broad consumer rewrites;
- a stale patch is retained even though upstream now provides the needed seam.

## Exception rule

Only the repository owner may authorize an exception for an explicitly named and bounded change.

The exception must document:

- why the adapter/contract-contained alternatives are not viable;
- exact upstream files/symbols involved;
- direct consumer impact;
- expected upstream synchronization cost;
- rollback/removal plan;
- required independent review and validation.

An exception does not establish precedent for another feature or patch.

## One-sentence rule

**Use adapters for all FoA/BepInEx integration; when a core patch cannot be avoided, hide it behind a FoA-owned semantic contract so future BepInEx changes require replacing the adapter/implementation rather than rebuilding the product around upstream internals.**
