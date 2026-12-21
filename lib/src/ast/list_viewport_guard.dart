// FG-LAY-004: forbid unbounded scrollables inside Column/Row and bare
// Text inside Row.
//
// A Column passes unbounded height (a Row, unbounded width) to its
// children, so a bare ListView/GridView/CustomScrollView in `children`
// — directly or through Padding/Center/Align — throws the
// unbounded-viewport error at runtime. The scrollable must be wrapped
// in Expanded/Flexible, given a bounded height/width, or — in Column
// only — declare `shrinkWrap: true` (the Row axis ignores shrinkWrap:
// probed on Flutter 3.47.9). Since v4 a bare Text/Text.rich in Row
// children (same transparency) stripes RenderFlex — also probed, no
// argument exempts. Parsing only (no type resolution), so vectors
// need no dependencies.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'rule_violation.dart';
import 'widget_shape.dart';

/// Flex containers whose `children` are judged.
const _flexNames = <String>{'Column', 'Row'};

/// Scrollable widgets flagged as direct flex children.
const _scrollableNames = <String>{'ListView', 'GridView', 'CustomScrollView'};

/// Transparent wrappers descended through into `child` (closed v3 set,
/// probed on Flutter 3.47.9 — all pass unbounded constraints through).
const _transparentNames = <String>{'Padding', 'Center', 'Align'};

/// Named constructors parsed as invocations on the widget target.
const _listViewCtors = <String>{'builder', 'separated', 'custom'};
const _gridViewCtors = <String>{'builder', 'count', 'extent', 'custom'};

/// A single FG-LAY-004 violation.
class ListViewportViolation implements RuleViolation {
  const ListViewportViolation({required this.line, required this.message});

  /// 1-based line number of the offending scrollable creation.
  @override
  final int line;

  @override
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-LAY-004 violation found.
List<ListViewportViolation> analyzeListViewportFile(String path) {
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final guard = ListViewportGuard(result.lineInfo);
  result.unit.accept(guard);
  return guard.violations..sort((a, b) => a.line.compareTo(b.line));
}

/// Flags unbounded scrollables in flex `children: …` and bare Text in
/// Row `children: …`.
///
/// Scope (v4): every `Column`/`Row` creation (explicit, bare, or
/// prefixed call) is judged independently. Its `children` argument
/// is walked through collection literals, `if`/`for` elements,
/// spreads, and conditionals, then transitively through transparent
/// wrappers (`Padding`/`Center`/`Align`) into `child`; a
/// ListView/GridView/CustomScrollView creation found there is flagged
/// unless it sets `shrinkWrap: true` in a Column (the Row axis ignores
/// `shrinkWrap`), and a Text/Text.rich creation found there in a Row
/// is flagged with no exemption. Other widget creations are never
/// descended into, so opaquely wrapped children stay clean.
class ListViewportGuard extends RecursiveAstVisitor<void> {
  ListViewportGuard(this._lineInfo);

  final LineInfo _lineInfo;
  final List<ListViewportViolation> violations = [];

  /// True while scanning a `Row` children list. Safe as a field:
  /// collection scans never recurse into nested flexes (other
  /// widget creations are opaque), so no scan overlaps another.
  bool _inRow = false;

  /// Prefix of the flex under scan (null when bare). Same
  /// field-safety argument as [_inRow].
  String? _rowPrefix;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final split = splitPrefixedCreation(node.constructorName.type.toSource());
    if (_flexNames.contains(split.$2)) {
      _checkChildren(
        node.argumentList,
        isRow: split.$2 == 'Row',
        rowPrefix: split.$1,
      );
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if ((target == null || target is SimpleIdentifier) &&
        _flexNames.contains(node.methodName.name)) {
      _checkChildren(
        node.argumentList,
        isRow: node.methodName.name == 'Row',
        rowPrefix: target is SimpleIdentifier ? target.name : null,
      );
    }
    super.visitMethodInvocation(node);
  }

  void _checkChildren(
    ArgumentList arguments, {
    required bool isRow,
    required String? rowPrefix,
  }) {
    _inRow = isRow;
    _rowPrefix = rowPrefix;
    for (final argument in arguments.arguments) {
      if (argument is NamedArgument && argument.name.lexeme == 'children') {
        _scanCollectionValue(argument.argumentExpression);
      }
    }
    _rowPrefix = null;
  }

  void _scanCollectionValue(Expression value) {
    if (value is ListLiteral) {
      for (final element in value.elements) {
        _scanElement(element);
      }
    } else if (value is ConditionalExpression) {
      _scanCollectionValue(value.thenExpression);
      _scanCollectionValue(value.elseExpression);
    } else {
      _checkWidget(value);
    }
  }

  void _scanElement(CollectionElement element) {
    if (element is Expression) {
      _checkWidget(element);
    } else if (element is IfElement) {
      _scanElement(element.thenElement);
      final elseBranch = element.elseElement;
      if (elseBranch != null) _scanElement(elseBranch);
    } else if (element is ForElement) {
      _scanElement(element.body);
    } else if (element is SpreadElement) {
      _scanCollectionValue(element.expression);
    }
  }

  void _checkWidget(Expression widget) {
    final descended = _descendTransparent(widget);
    final scrollable = _scrollableName(descended.target);
    if (scrollable != null) {
      if (!_inRow && _hasShrinkWrapTrue(descended.target)) return;
      _flag(descended, scrollable);
      return;
    }
    if (!_inRow) return;
    final text = _textName(descended.target);
    if (text == null) return;
    if (_ownedByPrinting(descended)) return;
    _flag(descended, text);
  }

  /// True when the flagged Text pair belongs to FG-LAY-035: the
  /// row, every transparent wrapper, and the Text all carry the
  /// same non-null prefix (F-035 split — the PDF overflow model
  /// differs, so the pair flags once, as a warning, over there).
  bool _ownedByPrinting(
    ({Expression target, List<String> chain, List<Expression> wrappers})
    descended,
  ) {
    final row = _rowPrefix;
    if (row == null) return false;
    final prefixes = <String?>[
      for (final wrapper in descended.wrappers) creationPrefixOf(wrapper),
      creationPrefixOf(descended.target),
    ];
    return prefixes.every((prefix) => prefix == row);
  }

  /// Records one unbounded-child finding (scrollable or Text).
  /// Shared emit: one definition serves both paths so the
  /// message block never twins (SYS-DRY-001).
  void _flag(
    ({Expression target, List<String> chain, List<Expression> wrappers})
    descended,
    String name,
  ) {
    final axis = _inRow
        ? 'Row() has unbounded width'
        : 'Column() has unbounded height';
    final via = descended.chain.isEmpty
        ? 'directly inside $axis'
        : 'inside $axis (through ${descended.chain.join(' > ')})';
    violations.add(
      ListViewportViolation(
        line: _lineInfo.getLocation(descended.target.offset).lineNumber,
        message: '$name() $via; wrap it in Expanded',
      ),
    );
  }
}

/// Descends [widget] transitively through transparent wrappers into
/// `child`, recording the wrapper chain and nodes. Stops at the
/// first non-transparent creation (judged as a scrollable or
/// ignored) or when `child:` is absent.
({Expression target, List<String> chain, List<Expression> wrappers})
_descendTransparent(Expression widget) {
  final chain = <String>[];
  final wrappers = <Expression>[];
  var target = widget;
  while (true) {
    final wrapper = _transparentName(target);
    if (wrapper == null) break;
    final child = _childArgument(target);
    if (child == null) break;
    chain.add(wrapper);
    wrappers.add(target);
    target = child;
  }
  return (target: target, chain: chain, wrappers: wrappers);
}

/// Transparent wrapper created by [widget], or null when it creates
/// none. Covers explicit creations, bare calls, and import-prefixed
/// shapes; named-constructor and call-chain forms are excluded
/// (Padding/Center/Align ship no named constructors that matter).
String? _transparentName(Expression widget) {
  if (widget is InstanceCreationExpression) {
    final name = _simpleName(widget.constructorName.type.toSource());
    return _transparentNames.contains(name) ? name : null;
  }
  if (widget is! MethodInvocation) return null;
  final target = widget.target;
  final method = widget.methodName.name;
  if (target == null) {
    return _transparentNames.contains(method) ? method : null;
  }
  // Prefixed default (`widgets.Padding()`): an UpperCamelCase
  // method on a SimpleIdentifier target is a prefix, not a call.
  if (target is SimpleIdentifier && _transparentNames.contains(method)) {
    return method;
  }
  return null;
}

/// Value of the wrapper's `child:` argument, or null when absent.
/// Shared scan with FG-LAY-035 (SYS-DRY-001: no twin scans).
Expression? _childArgument(Expression widget) =>
    namedArgumentValueOf(widget, 'child');

/// Scrollable widget created by [widget], or null when it creates
/// none. Covers explicit creations, bare calls, named constructors
/// (invocation form when unresolved), and import-prefixed shapes;
/// call chains (`a().ListView()`) are excluded as method calls.
String? _scrollableName(Expression widget) {
  if (widget is InstanceCreationExpression) {
    final name = _simpleName(widget.constructorName.type.toSource());
    return _scrollableNames.contains(name) ? name : null;
  }
  if (widget is! MethodInvocation) return null;
  final target = widget.target;
  final method = widget.methodName.name;
  if (target == null) {
    return _scrollableNames.contains(method) ? method : null;
  }
  if (target is SimpleIdentifier) {
    final targetName = _simpleName(target.name);
    if (targetName == 'ListView' && _listViewCtors.contains(method)) {
      return 'ListView';
    }
    if (targetName == 'GridView' && _gridViewCtors.contains(method)) {
      return 'GridView';
    }
    // Prefixed default (`widgets.ListView()`): an UpperCamelCase
    // method on a SimpleIdentifier target is a prefix, not a call.
    if (_scrollableNames.contains(method)) return method;
    return null;
  }
  if (target is PrefixedIdentifier) {
    // Prefixed named ctor (`widgets.ListView.builder`).
    final property = target.identifier.name;
    if (property == 'ListView' && _listViewCtors.contains(method)) {
      return 'ListView';
    }
    if (property == 'GridView' && _gridViewCtors.contains(method)) {
      return 'GridView';
    }
    return null;
  }
  if (target is PropertyAccess) {
    // Deep-prefixed named ctor (`x.y.ListView.builder`).
    final property = target.propertyName.name;
    if (property == 'ListView' && _listViewCtors.contains(method)) {
      return 'ListView';
    }
    if (property == 'GridView' && _gridViewCtors.contains(method)) {
      return 'GridView';
    }
  }
  return null;
}

/// Text widget created by [widget] (default or `.rich`), or null
/// when it creates none. Covers explicit creations, bare calls,
/// and import-prefixed shapes including prefixed `.rich`;
/// call chains (`a().Text()`) are excluded as method calls.
/// Arguments never exempt (v4 probe: overflow/softWrap/maxLines
/// still stripe without bounded width).
String? _textName(Expression widget) {
  if (widget is InstanceCreationExpression) {
    final name = _simpleName(widget.constructorName.type.toSource());
    return name == 'Text' ? name : null;
  }
  if (widget is! MethodInvocation) return null;
  final target = widget.target;
  final method = widget.methodName.name;
  if (target == null) {
    return method == 'Text' ? method : null;
  }
  if (target is SimpleIdentifier) {
    if (target.name == 'Text' && method == 'rich') return 'Text';
    // Prefixed default (`widgets.Text()`): an UpperCamelCase
    // method on a SimpleIdentifier target is a prefix, not a call.
    if (method == 'Text') return method;
    return null;
  }
  if (target is PrefixedIdentifier) {
    // Prefixed named ctor (`widgets.Text.rich`).
    if (target.identifier.name == 'Text' && method == 'rich') {
      return 'Text';
    }
    return null;
  }
  if (target is PropertyAccess) {
    // Deep-prefixed named ctor (`x.y.Text.rich`).
    if (target.propertyName.name == 'Text' && method == 'rich') {
      return 'Text';
    }
  }
  return null;
}

/// True when the scrollable [widget] sets `shrinkWrap: true`.
bool _hasShrinkWrapTrue(Expression widget) {
  final value = namedArgumentValueOf(widget, 'shrinkWrap');
  return value is BooleanLiteral && value.value;
}

/// Simple type name (`ListView` for `ListView.builder`, prefixes and type
/// arguments stripped).
String _simpleName(String source) {
  final base = source.split('<').first.trim();
  final dot = base.lastIndexOf('.');
  return dot == -1 ? base : base.substring(dot + 1);
}
