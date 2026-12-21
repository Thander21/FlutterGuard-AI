---
spec_version: "openspec-1.0"
id: "SPIKE-ARCH-001"
title: "Provider-mediated persistence access (chartered: config-named providers)"
status: "chartered"
kind: "system"
---

# 1. Problem

Field 2026-11-20 (F-030): `web_login_page.dart:120,161,171`
call `ref.read(supabaseClientProvider).auth.*` inside the
widget — a real UI→persistence path — while FG-ARCH-003
tracks denylisted package imports only. The provider
(`Provider<SupabaseClient>` returning
`Supabase.instance.client`) launders the access through
project-owned code, so the rule is blind to it. This spike
asks what a per-file parse-only detector can see, and
charters the buildable subset.

# 2. Interface / Schema

## The breach, decomposed

Two conjuncts: (a) a use site in a widget file shaped
`ref.read(<provider>).<client>...` where the member chain
reaches persistence operations; (b) the provider resolving
to a persistence client.

- (a) is per-file detectable: `ref.read`/`ref.watch` calls
  with a dotted member chain are plain AST. But the chain
  alone proves nothing — `ref.read(themeProvider).name`
  has the same shape.
- (b) needs the provider's type: the declaration
  (`Provider<SupabaseClient>`, `StateProvider`, riverpod
  generators, hand-rolled holders) usually lives in another
  file, and the type argument needs import resolution
  (`SupabaseClient` could be anyone's). Per-file
  parse-only cannot do this; a project-wide provider-type
  census could (DRY-style root walk — non-eval advisory
  at best, never a graded rule, per the SPIKE-YAGNI-001
  ceiling argument).

## Candidate subsets

- Config-named providers (CHARTERED): an `arch_providers:`
  list names the project's client-bearing providers
  (`[supabaseClientProvider]`); any `ref.read`/`ref.watch`
  of a listed name in a widget file flags at the use
  site. Per-file checkable (identifier match, no
  resolution), project-owned, precise, fail-closed
  within the listed set. The project already centralizes
  its clients exactly to make this list short.
- Name-shape heuristic (`*supabase*Provider`,
  `*db*Provider`, ...): DROPPED — narrow, gameable
  (rename to evade), and FP-prone
  (`supabaseStatusProvider` holding a bool would flag).
- Project-wide provider-type census: PARKED as non-eval
  re-entry (needs reference indexing; advisory-only).

## Remedy proportionality

The remedy matches FG-ARCH-003's: move the access behind
the data layer (repository/provider method returning
domain values, not the raw client). Flagging at the
`ref.read` site with the same message keeps one doctrine
across direct and mediated access.

## Disposition: CHARTER

Build the config-named subset as a TS-05 amendment
(`arch_providers` section, SYS-CLI-001a §2 parameters):
widget-file `ref.read`/`ref.watch` of a listed provider
MUST flag at the use site; unlisted providers stay
silent (fail-open — the list is the oracle).

# 3. File Placement

- `specs/system/SPIKE-ARCH-001-provider-mediated-access.md`
  (this record; `SPIKE-` prefix marks research records).
- No `lib/`, `bin/`, or `test/` files yet: the chartered
  TS-05 amendment ships them via `fg-visitor`.

# 4. Evidence Wiring

Emits no `evidence.jsonl`: no gate runs (spike only).

# 5. Errors and Edges

- `ref.watch` of a listed provider in `build()`: flags
  (same breach, subscribed).
- Aliased reads (`final c = ref.read(p); c.auth...`):
  out of v1 (needs dataflow); the direct-chain shape is
  the chartered subset.
- `select()`/`.notifier` suffixes on a listed provider:
  still a listed-provider read — flags.
- Non-widget files reading listed providers: silent
  (ARCH scope is UI-layer only).
- Re-entry: a resolved-analysis engine with project-wide
  reference indexing could auto-derive the provider list
  (the parked census) — the config list then becomes a
  pin/override, not the oracle.

# 6. Contradictions Resolved

- Import-tracking vs mediated access (TS-05 says imports):
  the rule's doctrine is UI→persistence decoupling, and
  the provider path breaches it as directly as an import
  — the chartered subset extends the trigger without
  changing the doctrine.
- Config-driven vs zero-config (ARCH is config-free):
  the provider names are project vocabulary no static
  trigger carries — configuration is the only precise
  oracle, so this extension is config-driven by
  necessity, defaulting to current behavior (empty
  list = import-only rule, unchanged).
