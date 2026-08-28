# FoA BepInEx Integration Instructions

This repository is an upstream-tracking BepInEx integration fork. Future upstream BepInEx changes must remain reasonably consumable without broad FoA-specific merge debt.

## Mandatory architecture rule

All FoA/Tainted integration goes through **FoA-owned adapters**.

FoA/Tainted consumer code must not depend directly on BepInEx internals or on FoA-specific patches to BepInEx internals.

Required dependency direction:

```text
FoA/Tainted feature code
    -> FoA-owned semantic contract/facade
    -> FoA-owned adapter
    -> supported BepInEx seam
    -> BepInEx implementation
```

If a BepInEx seam is genuinely insufficient and a core/internal patch is unavoidable, the boundary remains:

```text
FoA/Tainted feature code
    -> FoA-owned semantic contract/facade
    -> FoA-owned adapter / contract implementation
    -> smallest justified BepInEx patch
    -> BepInEx internals
```

The contract/facade must exist **in front of** the patched internal surface before FoA/Tainted consumers use that capability.

## Non-negotiable rules

1. **Adapter first.** Inspect and use existing BepInEx extension seams before proposing internal edits.
2. **No FoA semantics in generic core.** FoA runtime identity, Loader policy, Tainted capabilities, compatibility semantics, Mod Manager behavior, migration policy, and support policy belong outside generic BepInEx core.
3. **Contract before unavoidable core coupling.** If an internal patch is required, FoA/Tainted callers depend on a FoA-owned semantic contract/facade, never the patched internal method/field/type directly.
4. **Contracts describe semantics, not implementation shape.** Do not mirror BepInEx private/internal object graphs, chainloader dictionaries, field layouts, or concrete implementation classes as the FoA-facing contract.
5. **Keep upstream delta minimal.** No drive-by refactors, formatting sweeps, directory moves, renames, or unrelated dependency updates in an FoA integration patch.
6. **Future upstream updates are a design constraint.** A BepInEx update should normally require changing only the adapter/contract implementation and any narrow retained patch, not broad FoA/Tainted feature code.
7. **Prefer less fork delta over time.** If upstream later exposes a sufficient seam, remove the retained core patch and move the implementation back behind the upstream seam.
8. **Broad surgery is blocked.** A design that requires pervasive BepInEx core/preloader/runtime rewrites, widespread FoA-specific branches, or direct downstream dependence on patched internals must return to architecture/research rather than proceed as an implementation shortcut.

## Required change classification

Every FoA-facing change must be classified as one of:

```text
UPSTREAM_UNCHANGED
UPSTREAM_EXTENSION
NARROW_UPSTREAM_PATCH_BEHIND_CONTRACT
HIGH_CONFLICT_UPSTREAM_PATCH
```

`HIGH_CONFLICT_UPSTREAM_PATCH` is not an implementation-ready state. It requires a redesigned adapter seam or explicit owner authorization for a named bounded exception.

## Required review evidence

Every FoA-facing pull request must state:

- upstream BepInEx baseline/ref/commit being tracked;
- existing extension seam inspected;
- FoA-owned contract/facade used by consumers;
- FoA-owned adapter implementing it;
- any BepInEx-owned files changed;
- change classification;
- why any internal patch is unavoidable;
- how a future upstream change is contained at the adapter/contract implementation boundary;
- build/runtime validation required by the capability.

Review must reject changes where FoA/Tainted feature code directly references a FoA-patched BepInEx internal surface or where the contract simply exposes the current internal implementation shape.

## Detailed policy

Read and apply `docs/FOA-UPSTREAM-INTEGRATION-POLICY.md` for all FoA/Tainted work in this repository.

## One-sentence rule

**Adapters first; if BepInEx internals must change, put a FoA-owned semantic contract in front of the change so future upstream updates are absorbed at the adapter boundary rather than throughout the product.**
