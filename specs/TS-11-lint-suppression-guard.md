---
spec_version: "openspec-1.0"
id: "FG-LINT-009"
title: "Forbid bare suppressions and empty catch blocks"
status: "approved"
severity: "error"
analysis: "parse-only"
ast_nodes:
  - "Token.precedingComments[type='//']"
  - "CatchClause[body empty]"
invariant: "No single-line comment MUST contain a bare 'ignore:' or 'ignore_for_file:' (a suppression without same-line rationale, preceding-line marker rationale, or full waive-token cover); no catch clause MUST have an empty body. Fully-empty catches and bare suppressions are errors; comment-only catches are warnings."
fp_limits:
  - "justified suppressions (directive + same-line rationale — //, spaced dash, marker word, or non-code comma item — or preceding-line marker rationale carrying a waiver marker word)"
  - "suppressions whose every code is a waive_tokens entry (SYS-CLI-001a §2)"
  - "doc (///) and block (/* */) comments mentioning ignore"
  - "comments mentioning ignore without the colon"
  - "non-empty catch blocks (handle or rethrow)"
  - "empty non-catch bodies"
golden_vectors:
  failing: "benchmark/vectors/TC-11_lint.bad.dart"
  passing: "benchmark/vectors/TC-11_lint.good.dart"
auto_heal_strategy: "remove_suppression_and_fix"
---

# 1. Anti-Pattern Diagnosis

`// ignore:` silences the exact signal the gate exists to emit, and an
empty `catch` buries the failure the user will report next week:
both trade a compile-time finding for a production incident.
AI-generated code leans on both because the happy path never trips the
lint and never throws. This rule enforces Root Cause Only: fix the
finding, handle the error, or `rethrow` — never suppress, never swallow.
A suppression that carries its rationale on the same line
(`// ignore: x // why`) is a reviewed decision, not a silencing:
the gate spares it (SYS-CAL-002 P1-5), as do the other
same-line shapes real projects write (§3). A waiver marker
(`justificativa:`/`rationale:`/`reason:`/`motivo:` plus
non-blank text — the universal-waiver words) on the immediately
preceding own-line `//` comment justifies too; plain prose
above does NOT (field 2026-11-20: the any-comment rule judged
byte-identical suppressions oppositely by adjacent comment
flavor — F-033). A catch holding only a comment warns where a
fully-empty catch errors.

# 2. Canonical Auto-Heal Recipe (Before / After)

```diff
   void load() async {
     try {
       await fetch();
-    } catch (_) {}
+    } catch (error) {
+      debugPrint('load failed: $error');
+      rethrow;
     }
   }
```

(And every bare `// ignore:` line is deleted, with the underlying
finding fixed at its root cause.)

# 3. Edge Cases and Non-Compliance

Comments are walked from the token stream (`precedingComments`), not
the AST: any `//` line comment containing the directive text without
same-line rationale, preceding-line marker rationale, or full
waive-token cover is flagged, anywhere in the file. Same-line
rationale, after the directive, is any of:

- a second `//` followed by non-blank text;
- a spaced dash separator (` - `, ` – `, ` — `) followed by
  non-blank text;
- a marker word `justificativa:`, `rationale:`, `reason:`, or
  `motivo:` (case-insensitive) followed by non-blank text;
- a comma-separated item (after the first) that is not a
  diagnostic code. Codes are lower_snake identifiers, optionally
  `key=value` (`type=lint`); a lone marker word is empty
  rationale. `// ignore: a, b` therefore stays bare, while
  `// ignore: a, justificativa: why` does not.

A catch body
counts as empty when every statement is an `EmptyStatement` (bare
`;` still swallows).

- Own-line `// ignore: x`: MUST be flagged. [eval: TC-11.bad]
- `// ignore_for_file: x` (any position): MUST be flagged.
  [eval: TC-11.bad]
- Empty `catch (_) {}`: MUST be flagged as error.
  [eval: TC-11.bad]
- Comment-only catch: MUST be flagged as warning (R2-2
  channel). [eval: TC-11.bad]
- Non-empty catch (log + `rethrow`): MUST NOT be flagged.
  [eval: TC-11.good]
- `///` doc comment containing `ignore:`: MUST NOT be flagged (the
  analyzer does not honor it). [eval: TC-11.good]
- Empty function body: MUST NOT be flagged (catch-only scope).
  [eval: TC-11.good]
- Trailing `code; // ignore: x`: MUST be flagged. [eval: unit fixture]
- Block comment containing `ignore:`: MUST NOT be flagged.
  [eval: unit fixture]
- Empty `on` clause without `catch`: MUST be flagged.
  [eval: unit fixture]
- `catch (e) { ; }`: MUST be flagged (empty statement). [eval: unit fixture]
- Uppercase `IGNORE:`: MUST NOT be flagged (not honored).
  [eval: unit fixture]
- `// ignore: x // rationale`: MUST NOT be flagged (justified).
  [eval: TC-11.good]
- `// ignore_for_file: x // rationale`: MUST NOT be flagged.
  [eval: TC-11.good]
- `// ignore: x //` (empty rationale): MUST be flagged (bare).
  [eval: unit fixture]
- `// ignore: x, justificativa: why`, `// ignore: x - why`,
  `// ignore: x — why`, `// ignore: x, y, free text`,
  `// ignore: x Reason: why`, `// ignore: x // Justificativa:
  why`, `// ignore_for_file: x // Justificativa: why`: MUST
  NOT be flagged (same-line rationale). [eval: unit fixture]
- `// ignore: a, b` (code list), `// ignore: x -` (empty
  dash), `// ignore: x, justificativa:` (empty marker),
  `// ignore: a, b,`, `// ignore_for_file: type=lint`: MUST
  be flagged (bare). [eval: unit fixture]
- Preceding-line marker rationale (a waiver marker word plus
  non-blank text on the immediately preceding own-line `//`,
  non-doc, non-ignore, no blank gap): MUST NOT be flagged.
  [eval: TC-11.good]
- Preceding-line plain prose (no marker word), `///`,
  `// ignore:`, empty `//`, or blank-gap lines do NOT justify:
  MUST be flagged. [eval: unit fixture]
- Bare STYLE-lint suppressions (`use_setters_to_change_properties`,
  `specify_nonobvious_property_types`, ...): MUST be flagged —
  bare is bare (the rule cannot categorize lints parse-only);
  the rationale escape is the reviewed-decision channel.
  [eval: unit fixture]
- Suppression whose every code is a `waive_tokens` entry:
  MUST NOT be flagged. [eval: unit fixture (temp project)]
- Mixed waived + unwaived codes: MUST be flagged
  (fail-closed — partly unaccounted). [eval: unit fixture]
- `ignore` without the colon: MUST NOT be flagged. [eval: unit fixture]
- Print-only catch: clean (non-empty by design). [unevaluated]

`remove_suppression_and_fix` is model-owned per the SYS-HEAL-001 closed
fast-path list (deleting the comment is trivial; fixing the underlying
finding takes judgment); the harness never attempts it as a fast-path
patch. [unevaluated]
