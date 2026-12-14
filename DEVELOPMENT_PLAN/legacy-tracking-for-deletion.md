# Infernix Legacy Tracking For Deletion

**Status**: Authoritative source
**Referenced by**: [README.md](README.md), [development_plan_standards.md](development_plan_standards.md)

> **Purpose**: Provide the explicit ledger of obsolete paths, duplicate guidance, and outstanding
> cleanup work in `infernix`.

## Scope

- this ledger tracks implementation placeholders, compatibility shims, duplicate definitions, and
  stale guidance that still exists in the worktree or tracked index
- ordinary UI placeholder copy is not tracked here unless it preserves a fallback behavior or
  masks a live platform failure

## Pending Removal

Every row below names a surface that **still exists** and must be removed. When a removal lands
the row is deleted, not moved: per Section D of
[development_plan_standards.md](development_plan_standards.md) the plan carries no history, and a
surface that no longer exists is not something a reader of this plan needs told about.

| Existing surface | Location | Removal condition | Owning sprint |
|------------------|----------|-------------------|---------------|
| Whole-suite browser and mixed unit owner tags | `src/Infernix/Validation.hs`, `src/Infernix/CLI.hs` | Earlier prefix survives a later fixture failure; missing earlier evidence fails it | 1.63 |
| Implicit CPU selection on accelerator paths | `python/adapters/diffusers_python.py`, `python/adapters/pytorch_python.py` | Backend-loss controls require placement failure | 4.54 |
| Output shape and inequality sufficient for semantic success | `src/Infernix/Runtime/Realness.hs`, `test/integration/Spec.hs` | Family oracles reject echoes, fixed valid artifacts and copied stems | 4.55 |
| Evidence-field substitutions counted as runtime controls | `test/unit/Spec.hs` | Runtime substitution executes with unchanged collector; keep predicate tests | 4.56 |
| Chat result nodes with metadata alone | `web/src/Infernix/Web/Chat.purs` | A real media or download action consumes authorized bytes | 5.14 |
| Picker expectations read from the deployed API | `web/playwright/inference.spec.js` | Removing a row from both surfaces fails against independent inventory | 5.15 |
| Per-model browser loop accepts refusals for every row | `web/playwright/inference.spec.js` | Required successful IDs enforced in receipts and verified through authenticated result controls | 6.57, 7.36 |

The ledger lists only surfaces that still exist. That is a statement about the ledger, not a claim
that the repository is free of everything a future sprint may name.

Rows identify implementation surfaces, not whole files to delete. Keep legitimate tests and
supported behavior while removing the named shortcuts. Missing historical evidence is tracked in
the cohort waves, not as a fictitious code surface here. The orphan-backup compatibility path is
not listed because the implementation already refuses it.

## Cross-References

- [README.md](README.md)
- [00-overview.md](00-overview.md)
- [development_plan_standards.md](development_plan_standards.md)
- [cohort-validation-waves.md](cohort-validation-waves.md)
