---
spec_version: "openspec-1.0"
id: "FG-LAY-035"
title: "Unbounded Text in package:printing layouts"
status: "approved"
severity: "warning"
analysis: "parse-only"
ast_nodes:
  - "InstanceCreationExpression[type='<P>.Row']"
  - "NamedExpression[name='children']"
  - "ListLiteral / IfElement / ForElement / SpreadElement"
  - "InstanceCreationExpression[type='<P>.Padding|<P>.Center|<P>.Align']"
  - "NamedExpression[name='child']"
  - "InstanceCreationExpression[type='<P>.Text']"
invariant: "A <P>.Text creation MUST NOT appear in a <P>.Row's 'children' list with the same prefix P, either directly or through same-prefix transparent wrappers (<P>.Padding/<P>.Center/<P>.Align, transitively); bare (unprefixed) pairs stay with FG-LAY-004."
fp_limits:
  - "bare Text in Row (owned by FG-LAY-004)"
  - "mixed-prefix pairs (fall back to FG-LAY-004 simple-name matching)"
  - "Text in Column (bounded width — same theorem)"
  - "Text wrapped in Expanded/Flexible/SizedBox or behind opaque wrappers (never descended into)"
golden_vectors:
  failing: "benchmark/vectors/TC-35_pw.bad.dart"
  passing: "benchmark/vectors/TC-35_pw.good.dart"
auto_heal_strategy: "wrap_with_expanded"
---

# 1. Anti-Pattern Diagnosis

`package:printing` mirrors Flutter's widget names (`pw.Row`,
`pw.Text`, `pw.Padding`) under an import prefix for PDF invoice
layouts. A numeric `pw.Text` sitting bare in a `pw.Row` next to
an `Expanded` sibling clips on narrow paper (field 2026-11-20:
danfe `:462`, confirmed real on 80mm — F-035). The failure mode
rhymes with FG-LAY-004's `RenderFlex` stripes but the overflow
model differs (fixed page, no flex errors), so the owning team
asked for a separate rule id at warning severity rather than
error-shaped Flutter verdicts. FG-LAY-004 keeps bare and
mixed-prefix pairs; this rule owns same-prefix pairs, so no
site ever flags twice.

# 2. Canonical Auto-Heal Recipe (Before / After)

```diff
   pw.Row(
     children: [
-      pw.Text('${item.qty} x ${item.price}'),
+      pw.Expanded(
+        child: pw.Text('${item.qty} x ${item.price}'),
+      ),
     ],
   )
```

# 3. Edge Cases and Non-Compliance

Detection mirrors FG-LAY-004 v4 restricted to same-prefix
pairs: the visitor finds every `<P>.Row` creation and walks its
`children` argument (collection literals, `if`/`for` elements,
spreads, conditionals), then transitively through same-prefix
transparent wrappers (`<P>.Padding`/`<P>.Center`/`<P>.Align`)
into `child` — but never into other widget creations.

- `pw.Text` as a direct `pw.Row` child: MUST be flagged.
  [eval: TC-35.bad]
- `pw.Text` through same-prefix transparent wrappers in
  `pw.Row`: MUST be flagged. [eval: TC-35.bad]
- `pw.Text` in `pw.Column`: MUST NOT be flagged (bounded
  width — same theorem). [eval: TC-35.good]
- `pw.Expanded`-wrapped `pw.Text` in `pw.Row`: MUST NOT be
  flagged (never descended into). [eval: TC-35.good]
- Bare `Text` in `Row`: MUST NOT be flagged here (FG-LAY-004
  owns it). [eval: unit fixture — a bare pair in TC-35.good
  would trip FG-LAY-004 under the full-check zero-FP pin]
- Mixed-prefix pairs (`a.Text` in `b.Row`): MUST NOT be
  flagged here (FG-LAY-004 simple-name matching owns them).
  [eval: unit fixture]
- `pw.Text` behind opaque wrappers (`pw.Container`,
  `pw.SizedBox`) in `pw.Row`: MUST NOT be flagged.
  [eval: unit fixture]
- `maxLines` / `softWrap` / `overflow` args on `pw.Text`:
  do NOT exempt in v1 (no PDF probe yet). [eval: unit
  fixture]
- Prefixed scrollables (`pw.ListView`, ...): out of scope
  v0, NOT flagged. [unevaluated]
- Non-`pw` shared prefixes (`pdf.Text` in `pdf.Row`): same
  rule (prefix-agnostic pairing). [eval: unit fixture]

`wrap_with_expanded` is model-owned per the SYS-HEAL-001 closed
fast-path list (two-sided edit); the harness never attempts it
as a fast-path patch. [unevaluated]
