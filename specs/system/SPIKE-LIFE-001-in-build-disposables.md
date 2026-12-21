---
spec_version: "openspec-1.0"
id: "SPIKE-LIFE-001"
title: "In-build disposable constructions (chartered: TS-04 amendment)"
status: "chartered"
kind: "system"
---

# 1. Problem

Field 2026-11-20 (F-034): `app_shell_page.dart:418` builds
`FocusNode(skipTraversal: true)` inline in `build()` with no
dispose — a real leak (recreated every build, never
released). FG-LIFE-001 tracks releasable *fields* only, so
in-`build()` constructions are invisible to it. This spike
asks whether the in-build shape is per-file detectable with
acceptable precision, and charters the subset.

# 2. Interface / Schema

## The leak, decomposed

Two conjuncts: (a) a construction of a dispose-type
(`FocusNode`, `TextEditingController`,
`AnimationController`, `PageController`, `ScrollController`,
`TabController` — the TS-04 `_disposeTypes` set) lexically
inside a `build()` method; (b) no release possible — locals
and temporaries created during `build()` have no dispose
hook, so any in-build construction of these types leaks by
construction (recreated per build AND never disposed).

- (a) is per-file detectable: `MethodDeclaration[name ==
  'build']` subtree containing an
  `InstanceCreationExpression` of a listed type (simple
  name, prefix-agnostic — same matching as the field
  rule).
- (b) needs no analysis: it follows from (a). Framework
  ownership is caller-side — widgets receiving
  `focusNode:`/`controller:` never dispose them — so no
  "transferred ownership" carve-out applies (unlike the
  Autocomplete shape TS-04 already documents for fields).

## Candidate subsets

- In-build constructions of dispose-types (CHARTERED):
  any listed-type construction lexically inside
  `build()` (argument, local, field assignment —
  assignment target irrelevant, since assignment in
  `build()` recreates without disposing the old value)
  MUST flag at the construction. Nested closures
  inside `build()` (`Builder(builder: ...)` bodies)
  count as in-build (still build-time).
- Helper methods called from `build()`: OUT of v1
  (needs call-graph following — the S6 same-file
  callee machinery answers the reverse direction
  only). Re-entry with a bounded same-file pass.
- `State.initState`/`didChangeDependencies`
  constructions without dispose: already covered when
  assigned to fields (existing rule); bare temporaries
  there are dead code, not leaks — no new trigger.

## Remedy proportionality

The remedy is hoisting: create once in `initState` (or
as a late field) and dispose in `dispose()` — the exact
shape the existing field rule then verifies. Flagging
at the construction with a hoist message keeps one
doctrine across field and inline leaks.

## Disposition: CHARTER

Build the in-build subset as a TS-04 amendment:
constructions of `_disposeTypes` lexically inside
`build()` MUST flag at the construction. Corpus bound:
10 `FocusNode(` creations on the field corpus — the
first re-run measures the yield.

# 3. File Placement

- `specs/system/SPIKE-LIFE-001-in-build-disposables.md`
  (this record; `SPIKE-` prefix marks research records).
- No `lib/`, `bin/`, or `test/` files yet: the chartered
  TS-04 amendment ships them via `fg-visitor`.

# 4. Evidence Wiring

Emits no `evidence.jsonl`: no gate runs (spike only).

# 5. Errors and Edges

- Field assignment in `build()` (`_node = FocusNode()`):
  flags here (construction) AND under the field rule if
  unreleased (two verdicts, two lines — both true).
- `if (_node == null) _node = FocusNode()` lazy init in
  `build()`: flags here (still build-time construction);
  the field rule judges the release independently.
- `const` constructions: impossible for these types
  (no const ctors) — no carve needed.
- `build()` overrides with other signatures
  (`build(BuildContext)` variants): matched by method
  name only.
- Disposed-locals via `StatefulBuilder`/`dispose`
  closures: no framework hook disposes build-locals —
  no carve-out in v1.
- Re-entry: helper-method constructions (same-file
  bounded pass) and `Timer`/`StreamSubscription` in
  build (same theorem, `_cancelTypes` set — include
  or split per the amendment turn's judgment).

# 6. Contradictions Resolved

- Fields-only (TS-04 says fields) vs inline leaks:
  the rule's doctrine is release symmetry, and an
  in-build construction is symmetry violated at the
  creation site (no release point exists) — the
  chartered subset extends the trigger without
  changing the doctrine.
- Double-flag with the field rule (assigned fields):
  accepted — the two verdicts judge different sites
  (creation vs declaration) and both hold.
