---
spec_version: "openspec-1.0"
id: "SPIKE-LAY-001"
title: "Viewport text-source ranking (chartered: message enrichment)"
status: "chartered"
kind: "system"
---

# 1. Problem

Field 2026-11-20 (F-036): the owning team confirmed 2/2
sampled FG-LAY-004 verdicts but left the other 76
unjudged, asking for ranking by text source (user data >
l10n > literal) before judging the rest. Severity must
not change (every bare Text-in-Row still stripes); the
ask is triage order. This spike asks whether the source
is classifiable parse-only with acceptable precision,
and charters the enrichment.

# 2. Interface / Schema

## The classifier, decomposed

Input: the first positional argument of a flagged `Text`
creation. Three tiers, first match wins:

- `l10n`: `S.of(context)...` / `AppLocalizations.of(
  context)...` member chains (any method/property
  after the `.of(context)` call), `context.l10n...`
  shorthand, or a `.tr()`/`.trArgs()`/`.plural()`
  call (easy_localization/gettext shapes).
- `literal`: a plain string literal with no
  interpolation (`Text('Version 2.0')`), including
  adjacent-string concatenation of plain literals.
- `user-data`: everything else — variables, property
  accesses, method calls, string interpolation
  containing identifiers (`'User $name'`), conditional
  and null-aware expressions.

All three are per-file detectable (expression-shape
matching on the already-flagged node — no new walk).
Precision limits, all erring upward (toward
higher-ranked tiers), which is the safe direction for
triage-only output: a `kLabel` constant reads as
user-data (indistinguishable from variables
parse-only); an unknown l10n facade (`L10n.get(...)`)
reads as user-data; `const` constructor args are
still ranked by the same shapes.

## Candidate subsets

- Message enrichment + metadata (CHARTERED): every
  FG-LAY-004 finding gains a `[source: user-data |
  l10n | literal]` tag (message suffix) and the JSON
  finding gains a `source` key for sorting. Severity
  and verdicts unchanged — pure triage signal.
- Severity split by tier: DROPPED — the owning team
  asked for ranking, not re-severitying, and literals
  stripe exactly like user data once the copy grows.
- Auto-exemption of literals: DROPPED — contradicts
  the v4 defensive-pattern doctrine (TS-07 §1).

## Remedy proportionality

No remedy change: the heal stays `wrap_with_expanded`
for every tier. The enrichment only orders human
review (user-data first) and lets the owning team
judge the remaining 76 in risk order.

## Disposition: CHARTER

Build the enrichment as a TS-07 amendment: the §3
verdict bullets gain source-tier eval rows (each
pinned to a fixture), the message template gains
the tag, and the JSON schema gains the `source`
key (SYS-CLI-001a finding-shape note if one exists;
small additive field otherwise).

# 3. File Placement

- `specs/system/SPIKE-LAY-001-text-source-ranking.md`
  (this record; `SPIKE-` prefix marks research records).
- No `lib/`, `bin/`, or `test/` files yet: the chartered
  TS-07 amendment ships them via `fg-visitor`.

# 4. Evidence Wiring

Emits no `evidence.jsonl`: no gate runs (spike only).

# 5. Errors and Edges

- `Text.rich(...)` / `TextSpan(text: ...)`:
  classified from the span text expressions (first
  span wins; mixed spans take the highest tier).
- Empty-string literal (`Text('')`): literal tier
  (still flags — the defensive pattern).
- `textDirection`-style named args: ignored by the
  classifier (first positional only).
- Unknown l10n facades: user-data tier (fail upward);
  a project alias map is explicit non-goal in v1.
- JSON `source` key: additive — existing consumers
  ignore unknown keys (verify in the amendment turn).
- Re-entry: per-tier counts in `--by-gate` output
  (display-only follow-up once the tag ships).

# 6. Contradictions Resolved

- Ranking vs severity (ask says rank, gate says
  error): ranking wins as the only change — adding
  severity tiers would re-open the calibrated
  error/warning line for zero field demand.
- Classifier precision vs triage use: perfection
  unneeded — upward-erring tiers on unchanged
  verdicts cannot hide a real stripe, only order
  the queue.
