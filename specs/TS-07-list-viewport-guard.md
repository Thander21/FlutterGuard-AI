---
spec_version: "openspec-1.0"
id: "FG-LAY-004"
title: "Forbid unbounded scrollables and bare Text directly inside Column/Row"
status: "approved"
severity: "error"
analysis: "parse-only"
ast_nodes:
  - "InstanceCreationExpression[type='Column|Row']"
  - "MethodInvocation[name='Column|Row',target=null]"
  - "NamedExpression[name='children']"
  - "ListLiteral / IfElement / ForElement / SpreadElement"
  - "InstanceCreationExpression[type='Padding|Center|Align']"
  - "NamedExpression[name='child']"
  - "InstanceCreationExpression[type='ListView|GridView|CustomScrollView']"
  - "InstanceCreationExpression[type='Text'] / Text.rich"
invariant: "A ListView, GridView, or CustomScrollView creation MUST NOT appear in a Column's or Row's 'children' list, either directly or through transparent wrappers (Padding/Center/Align, transitively); in Column, 'shrinkWrap: true' on the scrollable exempts (Row-axis ignores shrinkWrap — probed). A Text creation (default or .rich) MUST NOT appear in a Row's 'children' list, either directly or through transparent wrappers — no argument exempts (overflow/softWrap/maxLines still stripe — probed). An unbounded child MUST be wrapped in Expanded/Flexible or given a bounded height/width."
fp_limits:
  - "same-prefix <P>.Text in <P>.Row pairs (owned by FG-LAY-035 — package:printing layouts)"
  - "Scrollables wrapped in Expanded/Flexible/SizedBox (never descended into)"
  - "Scrollable(shrinkWrap: true) in Column (direct or through transparent wrappers)"
  - "Scrollables outside any Column/Row children list"
  - "Scrollables behind opaque wrappers (Container and other opaque creations — never descended into)"
  - "Text in Column (bounded width — probed clean)"
  - "Text wrapped in Expanded/Flexible/SizedBox or behind opaque wrappers in Row (never descended into)"
golden_vectors:
  failing: "benchmark/vectors/TC-07_lay.bad.dart"
  passing: "benchmark/vectors/TC-07_lay.good.dart"
auto_heal_strategy: "wrap_with_expanded"
---

# 1. Anti-Pattern Diagnosis

A `Column` passes unbounded height to its children. A `ListView` placed
directly in `children` therefore throws the classic
`Vertical viewport was given unbounded height` at runtime. AI-generated
screens routinely stack a header over a bare `ListView.builder` because
the preview renders once with few items and never overflows. The list
MUST be wrapped in `Expanded` (taking the remaining space) or declare
`shrinkWrap: true` (sizing to its content).

v2 (FORMAL-002 axes backlog) extends the same theorem to the Row
axis and the GridView/CustomScrollView widgets: a `Row` passes
unbounded width, so any scrollable directly in its `children`
throws the horizontal unbounded error; `GridView` and
`CustomScrollView` are viewports like `ListView` and throw
unbounded in `Column`. Runtime truth was probed on Flutter 3.47.9
(throwaway `viewport/test/zz_truth_probe_tmp.dart`, removed after
the probe): all six
flex×scrollable cells throw bare; `shrinkWrap: true` exempts only
in `Column` (all three Row+shrinkWrap shapes still throw);
`scrollDirection` is irrelevant (a horizontal list in `Column`
throws); `Expanded` fixes both axes.

v3 closes the transparent-wrapper gap: `Padding`, `Center`, and
`Align` pass unbounded constraints to `child` (probed on Flutter
3.47.9 — throwaway `viewport/test/zz_v3_probe_tmp.dart`, removed
after the probe — all three throw with a bare list on both axes;
`mainAxisSize: min` still throws, so it never exempts). The
visitor now descends transitively through that closed set into
`child`, judging the scrollable found there by the same rule
(`shrinkWrap: true` still exempts in `Column` only — probed
clean through `Padding`). `Container` stays opaque: boundedness
there depends on its own args (axis-aware analysis, future
work).

v4 extends the theorem to the campodeforca `LayoutPatterns`
gate (SYS-CAL-003 R2-5 tail T3): the "Defensive Text Pattern"
— a bare `Text` directly in `Row` children stripes
(`RenderFlex overflowed`) once the copy outgrows the
remaining width. Runtime truth was probed on Flutter 3.47.9
(throwaway `viewport/test/zz_textrow_probe_tmp.dart`, removed
after the probe): bare `Text` in `Row` throws; `Text.rich`
throws; `overflow: ellipsis`, `softWrap: false`, and
`maxLines` do NOT exempt (no bounded width to clip or wrap
against — still throw); `Padding`-wrapped `Text` throws
(same transparency); `Expanded`-wrapped `Text` is clean;
bare `Text` in `Column` is clean (bounded width). So the
rule flags `Text`/`Text.rich` in `Row` children — direct or
through transparent wrappers — with no argument-based
exemption, and stays silent in `Column`. Short labels that
never overflow still flag: that is the defensive pattern
the gate exists for (wrap once, never stripe), and legacy
trees ratchet it through the baseline. Cross-vector
maintenance: `TC-13_met.good:32` hung its depth-5-boundary
scaffolding on an incidental single-child `Row` + `Text`;
v4 re-hangs that line on `Column` (same depth, same params
— the MET oracle role is preserved exactly) since strict
v4 correctly flags it. Item-turn call (SYS-CAL-003 R2-5
tail T3); owner reviews at the §5 re-run.

# 2. Canonical Auto-Heal Recipe (Before / After)

```diff
   Column(
     children: [
       const HeaderWidget(),
+      Expanded(
+        child: ListView.builder(
+          itemCount: 10,
+          itemBuilder: (context, index) => Text('Item $index'),
+        ),
-      ListView.builder(
-        itemCount: 10,
-        itemBuilder: (context, index) => Text('Item $index'),
       ),
+      ),
     ],
   )
```

Row axis — same fix, horizontal (v2):

```diff
   Row(
     children: [
-      ListView(
-        children: [Text('a')],
-      ),
+      Expanded(
+        child: ListView(
+          children: [Text('a')],
+        ),
+      ),
     ],
   )
```

Transparent wrapper — bound the chain (v3):

```diff
   Column(
     children: [
-      Padding(
-        padding: const EdgeInsets.all(8),
-        child: ListView.builder(
-          itemCount: 10,
-          itemBuilder: (context, index) => Text('Item $index'),
-        ),
-      ),
+      Expanded(
+        child: Padding(
+          padding: const EdgeInsets.all(8),
+          child: ListView.builder(
+            itemCount: 10,
+            itemBuilder: (context, index) => Text('Item $index'),
+          ),
+        ),
+      ),
     ],
   )
```

Text in Row — wrap the copy (v4):

```diff
   Row(
     children: [
-      Text('Version 2.0 now available everywhere'),
+      Expanded(
+        child: Text('Version 2.0 now available everywhere'),
+      ),
     ],
   )
```

# 3. Edge Cases and Non-Compliance

Detection is per-flex (`Column`/`Row`): the visitor finds every flex
creation (explicit or bare call) and walks its `children` argument,
descending through collection literals, `if`/`for` elements,
spreads, and conditionals, then transitively through transparent
wrappers (`Padding`/`Center`/`Align`) into `child` — but never
into other widget creations, so opaquely wrapped scrollables stay
clean and nested flexes are judged independently.

- `ListView.builder` as a direct child: MUST be flagged.
  [eval: TC-07.bad]
- Default `ListView` as a direct child: MUST be flagged.
  [eval: TC-07.bad]
- `Expanded`-wrapped list: MUST NOT be flagged. [eval: TC-07.good]
- `ListView(shrinkWrap: true)`: MUST NOT be flagged. [eval: TC-07.good]
- `ListView(shrinkWrap: false)`: MUST be flagged.
  [eval: unit fixture]
- `physics`-only lists (no `shrinkWrap`): MUST be flagged.
  [eval: unit fixture]
- Collection-`if` / spread / `for` elements hiding a list: MUST be
  flagged. [eval: unit fixture]
- Nested `Column`: the inner list is flagged once, the outer `Column`
  is clean. [eval: unit fixture]
- `Row` + `ListView` (unbounded width): MUST be flagged.
  [eval: TC-07.bad]
- `Row` + `ListView(shrinkWrap: true)`: MUST be flagged
  (Row-axis ignores `shrinkWrap` — probed). [eval: TC-07.bad]
- `GridView` in `Column`: MUST be flagged. [eval: TC-07.bad]
- `GridView(shrinkWrap: true)` in `Column`: MUST NOT be flagged.
  [eval: TC-07.good]
- `GridView` in `Row` (bare or `shrinkWrap` — Row-axis ignores
  it): MUST be flagged. [eval: TC-07.bad, unit fixture]
- `CustomScrollView` in `Column`: MUST be flagged.
  [eval: TC-07.bad]
- `CustomScrollView(shrinkWrap: true)` in `Column`: MUST NOT be
  flagged. [eval: TC-07.good]
- `CustomScrollView` in `Row` (bare or `shrinkWrap`): MUST be
  flagged. [eval: TC-07.bad, unit fixture]
- `Row` + `Expanded`-wrapped scrollable: MUST NOT be flagged.
  [eval: TC-07.good]
- `Flexible` / `SizedBox`-wrapped scrollables: MUST NOT be flagged
  (never descended into). [eval: TC-07.good]
- `scrollDirection` is ignored (a horizontal `ListView` in
  `Column` still throws — probed): MUST be flagged.
  [eval: unit fixture]
- `ListView.separated` / `.custom`: same named-constructor path.
  [eval: unit fixture]
- `GridView.builder` / `.count` / `.extent` / `.custom`: same
  named-constructor path. [eval: TC-07.bad, unit fixture]
- Prefixed forms (`widgets.Column`, `widgets.Padding`,
  `widgets.ListView.builder`): matched by simple name.
  [eval: unit fixture]
- Transparent wrappers (`Padding`/`Center`/`Align`, transitively
  nested, either axis): MUST be flagged. [eval: TC-07.bad,
  unit fixture]
- `Padding(child: ListView(shrinkWrap: true))` in `Column`:
  MUST NOT be flagged (the exemption survives descent —
  probed). [eval: TC-07.good]
- `Padding(child: ListView(shrinkWrap: true))` in `Row`: MUST
  be flagged (Row-axis ignores `shrinkWrap`). [eval: unit
  fixture]
- `mainAxisSize: min` does not exempt (still unbounded —
  probed). [eval: unit fixture]
- `Container(child: ListView(…))`: NOT traced (opaque;
  boundedness needs arg analysis). [unevaluated]
- Scrollable under a bounded grandchild (`Expanded(child:
  Column(children: [ListView]))`): still flagged (known false
  positive; flexes are judged independently). [unevaluated]
- `Text` as a direct `Row` child: MUST be flagged.
  [eval: TC-07.bad]
- `Text.rich` in `Row`: MUST be flagged. [eval: TC-07.bad]
- `Text(overflow: …)` / `softWrap: false` / `maxLines` in
  `Row`: MUST be flagged (no argument exempts — probed).
  [eval: TC-07.bad, unit fixture]
- `Text` through transparent wrappers in `Row`: MUST be
  flagged. [eval: TC-07.bad]
- `Text` in `Column`: MUST NOT be flagged (bounded width —
  probed). [eval: TC-07.good]
- `Expanded`/`Flexible`-wrapped `Text` in `Row`: MUST NOT be
  flagged (never descended into). [eval: TC-07.good]
- `Text` behind opaque wrappers (`Container`, `SizedBox`) in
  `Row`: MUST NOT be flagged. [eval: unit fixture]
- Prefixed forms (`widgets.Text`, `widgets.Text.rich`):
  matched by simple name. [eval: unit fixture]
- Same-prefix pairs (`pw.Text` in `pw.Row`, any shared
  prefix): MUST NOT be flagged here — owned by FG-LAY-035
  (split 2026-11-20, F-035; the PDF overflow model differs).
  [eval: unit fixture]
- Mixed-prefix pairs (`a.Text` in `b.Row`): matched by
  simple name (this rule). [eval: unit fixture]
- `RichText` / `SelectableText` in `Row`: out of scope v0
  (one-line follow-ups on the same theorem), NOT flagged.
  [unevaluated]
- `Flex(direction: Axis.horizontal)` + `Text`: out of scope
  v0 (direction needs arg analysis), NOT flagged.
  [unevaluated]

`wrap_with_expanded` is model-owned per the SYS-HEAL-001 closed
fast-path list (two-sided edit: insert the wrapper above plus close it
below); the harness never attempts it as a fast-path patch.
[unevaluated]
