// FG-LAY-035: unbounded Text in package:printing layouts.
//
// `package:printing` mirrors Flutter's widget names under an import
// prefix for PDF layouts. A bare `<P>.Text` in a `<P>.Row` with the
// same prefix clips on narrow paper (field 2026-11-20: danfe `:462`,
// real on 80mm). The failure rhymes with FG-LAY-004 stripes but the
// overflow model differs (fixed page, no flex errors), so this rule
// owns same-prefix pairs at warning severity; bare and mixed-prefix
// pairs stay with FG-LAY-004 and never flag twice. Parsing only
// (no type resolution), so vectors need no dependencies.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import 'rule_violation.dart';
import 'widget_shape.dart';

/// Transparent wrappers descended through into `child` (same
/// prefix required — mirrors the FG-LAY-004 closed set).
const _transparentNames = <String>{'Padding', 'Center', 'Align'};

/// A single FG-LAY-035 violation.
class PrintingLayoutViolation implements RuleViolation {
  const PrintingLayoutViolation({required this.line, required this.message});

  /// 1-based line number of the offending Text creation.
  @override
  final int line;

  @override
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-LAY-035 violation found.
List<PrintingLayoutViolation> analyzePrintingLayoutFile(String path) {
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final guard = PrintingLayoutGuard(result.lineInfo);
  result.unit.accept(guard);
  return guard.violations..sort((a, b) => a.line.compareTo(b.line));
}

/// Flags same-prefix `<P>.Text` in `<P>.Row` children.
///
/// Scope (v1): every prefixed `Row` creation (explicit or call)
/// is judged independently under its own prefix. Its `children`
/// argument is walked through collection literals, `if`/`for`
/// elements, spreads, and conditionals, then transitively
/// through same-prefix transparent wrappers into `child`; a
/// same-prefix `Text` creation found there is flagged (no
/// argument exempts in v1). Bare rows, mixed-prefix pairs, and
/// other widget creations are never descended into.
class PrintingLayoutGuard extends RecursiveAstVisitor<void> {
  PrintingLayoutGuard(this._lineInfo);

  final LineInfo _lineInfo;
  final List<PrintingLayoutViolation> violations = [];

  /// Prefix of the `Row` under scan (null outside a scan).
  String? _rowPrefix;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final split = splitPrefixedCreation(node.constructorName.type.toSource());
    if (split.$2 == 'Row' && split.$1 != null) {
      _checkChildren(node.argumentList, split.$1!);
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if (target is SimpleIdentifier && node.methodName.name == 'Row') {
      _checkChildren(node.argumentList, target.name);
    }
    super.visitMethodInvocation(node);
  }

  void _checkChildren(ArgumentList arguments, String prefix) {
    _rowPrefix = prefix;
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
    final prefix = _rowPrefix;
    if (prefix == null) return;
    final descended = _descendTransparent(widget, prefix);
    if (descended == null) return;
    if (_simpleNameOf(descended.target) != 'Text') return;
    if (creationPrefixOf(descended.target) != prefix) return;
    final via = descended.chain.isEmpty
        ? 'directly inside $prefix.Row() has unbounded width'
        : 'inside $prefix.Row() has unbounded width (through '
              '${descended.chain.map((name) => '$prefix.$name').join(' > ')})';
    violations.add(
      PrintingLayoutViolation(
        line: _lineInfo.getLocation(descended.target.offset).lineNumber,
        message: '$prefix.Text() $via; wrap it in $prefix.Expanded',
      ),
    );
  }
}

/// Descends [widget] transitively through same-prefix
/// transparent wrappers into `child`, recording the wrapper
/// chain — or null when the chain breaks (bare/mixed
/// wrapper, missing `child:`).
({Expression target, List<String> chain})? _descendTransparent(
  Expression widget,
  String prefix,
) {
  final chain = <String>[];
  var target = widget;
  while (true) {
    final simple = _simpleNameOf(target);
    if (simple == null || !_transparentNames.contains(simple)) {
      return (target: target, chain: chain);
    }
    if (creationPrefixOf(target) != prefix) return null;
    final child = _childArgument(target);
    if (child == null) return null;
    chain.add(simple);
    target = child;
  }
}

/// Simple widget name created by [widget] (`Text` for `pw.Text`,
/// `pw.Text.rich`, `Text`), or null for non-creations.
String? _simpleNameOf(Expression widget) => decodeCreation(widget).simple;

/// Value of the wrapper's `child:` argument, or null when absent.
/// Shared scan with FG-LAY-004 (SYS-DRY-001: no twin scans).
Expression? _childArgument(Expression widget) =>
    namedArgumentValueOf(widget, 'child');
