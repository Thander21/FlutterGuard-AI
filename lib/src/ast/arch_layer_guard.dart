// FG-ARCH-003: forbid persistence/network imports in widget files.
//
// A view widget must delegate data access to a repository or provider;
// importing a database or HTTP client directly couples the UI layer to
// infrastructure. Parsing only (no type resolution), so vectors need no
// dependencies. Layer detection is content-based: a file that declares a
// widget class is the UI layer (paths are ignored, so golden vectors in
// benchmark/vectors/ grade like any project file).

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../util.dart';
import 'rule_violation.dart';

/// Persistence/network packages a widget file must never touch.
///
/// Closed v0 list: the database and HTTP clients named in the rule spec.
const archLayerDenyList = <String>{
  'drift',
  'sqlite3',
  'sqflite',
  'floor',
  'supabase',
  'supabase_flutter',
  'dio',
  'http',
};

/// Framework widget superclasses that mark a file as UI layer.
///
/// Custom widget bases match by the `Widget` suffix instead (see
/// [isWidgetTypeName], shared with FG-CTX-006).
const widgetSuperclassNames = <String>{
  'StatelessWidget',
  'StatefulWidget',
  'ConsumerWidget',
  'ConsumerStatefulWidget',
  'HookWidget',
  'HookConsumerWidget',
};

/// True when [name] is a known widget type or ends in `Widget`.
bool isWidgetTypeName(String name) =>
    widgetSuperclassNames.contains(name) || name.endsWith('Widget');

/// A single FG-ARCH-003 violation.
class ArchLayerViolation implements RuleViolation {
  const ArchLayerViolation({required this.line, required this.message});

  /// 1-based line number of the offending import/export directive.
  @override
  final int line;

  @override
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-ARCH-003 violation found.
/// Files under `test/` are exempt (fixture imports).
List<ArchLayerViolation> analyzeArchFile(String path) {
  if (isTestPath(path)) return const [];
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final guard = ArchLayerGuard(result.lineInfo);
  result.unit.accept(guard);
  return guard.violations.toList()..sort((a, b) => a.line.compareTo(b.line));
}

/// Flags denylisted package imports/exports in widget files.
///
/// Scope (v0): the file is UI when any class extends a known widget
/// superclass (or any superclass ending in `Widget`); every denylisted
/// `package:` import or export in such a file is flagged, except an
/// import whose `show`-listed or prefixed names are referenced only
/// in catch `on` type positions (R3 carve-out). Relative imports are
/// never tracked, and files without a widget class are always clean.
class ArchLayerGuard extends RecursiveAstVisitor<void> {
  ArchLayerGuard(this._lineInfo);

  final LineInfo _lineInfo;
  final List<ArchLayerViolation> _pending = [];
  final List<ImportDirective> _pendingImports = [];
  var _hasWidget = false;

  /// Violations to report: pending directives plus uncarved imports,
  /// only when UI was detected.
  List<ArchLayerViolation> get violations {
    if (!_hasWidget) return const [];
    final out = _pending.toList();
    for (final node in _pendingImports) {
      final package = _packageName(node.uri.stringValue);
      if (package != null && !_carved(node)) {
        out.add(
          ArchLayerViolation(
            line: _lineInfo.getLocation(node.offset).lineNumber,
            message: _isDeadImport(node)
                ? "UI file imports '$package' without using it; "
                      'remove the unused import'
                : "UI file imports '$package'; "
                      'move data access to the data layer (repository/provider)',
          ),
        );
      }
    }
    return out;
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    if (_isWidgetSuperclass(node.extendsClause?.superclass)) {
      _hasWidget = true;
    }
    super.visitClassDeclaration(node);
  }

  @override
  void visitImportDirective(ImportDirective node) {
    final package = _packageName(node.uri.stringValue);
    if (package != null && archLayerDenyList.contains(package)) {
      _pendingImports.add(node);
    }
    super.visitImportDirective(node);
  }

  @override
  void visitExportDirective(ExportDirective node) {
    _checkDirective(node.uri.stringValue, node.offset);
    super.visitExportDirective(node);
  }

  void _checkDirective(String? uri, int offset) {
    final package = _packageName(uri);
    if (package != null && archLayerDenyList.contains(package)) {
      _pending.add(
        ArchLayerViolation(
          line: _lineInfo.getLocation(offset).lineNumber,
          message:
              "UI file imports '$package'; "
              'move data access to the data layer (repository/provider)',
        ),
      );
    }
  }
}

/// Attributable names of a denylisted import directive: `show`-listed
/// minus `hide`, plus the `as` prefix.
({Set<String> shown, String? prefix}) _attribution(ImportDirective node) {
  final shown = <String>{};
  final hidden = <String>{};
  for (final combinator in node.combinators) {
    if (combinator is ShowCombinator) {
      shown.addAll(combinator.shownNames.map((n) => n.name));
    } else if (combinator is HideCombinator) {
      hidden.addAll(combinator.hiddenNames.map((n) => n.name));
    }
  }
  shown.removeAll(hidden);
  return (shown: shown, prefix: node.prefix?.name);
}

/// True when a denylisted [node] is referenced only in carved
/// positions (R3 carve-out, CAL-004 Q6): catch `on` heads (any
/// name), plus `*Exception`/`*Error` names in classification
/// positions (`is`/`as` checks, annotations — never
/// constructions).
///
/// Only attributable shapes carve: `show`-listed names (minus `hide`)
/// and `as` prefixes, each with at least one use and every use
/// carved. Bare imports stay flagged — their names are
/// unattributable parse-only (known gap: the two field FPs, plus
/// bare exception-`is` and bare unused shapes confirmed field
/// 2026-11-18). Unused names still flag (dead import, fail-closed).
/// Exports never reach here (always flagged).
bool _carved(ImportDirective node) {
  final attribution = _attribution(node);
  final shown = attribution.shown;
  final prefix = attribution.prefix;
  if (shown.isEmpty && prefix == null) return false;
  final root = node.root;
  if (root is! CompilationUnit) return false;
  final uses = _NameUseCollector();
  root.accept(uses);
  if (shown.isNotEmpty) {
    for (final name in shown) {
      final occ = uses.bare[name] ?? const <bool>[];
      if (occ.isEmpty || occ.any((carved) => !carved)) return false;
    }
  }
  if (prefix != null) {
    final occ = <bool>[
      ...uses.bare[prefix] ?? const <bool>[],
      ...uses.prefixed[prefix] ?? const <bool>[],
    ];
    if (occ.isEmpty || occ.any((carved) => !carved)) return false;
  }
  return true;
}

/// True when an attributable import is entirely unused: every
/// `show`-listed name and the prefix (when present) have zero
/// occurrences. Bare imports are never dead (unattributable).
bool _isDeadImport(ImportDirective node) {
  final attribution = _attribution(node);
  if (attribution.shown.isEmpty && attribution.prefix == null) {
    return false;
  }
  final root = node.root;
  if (root is! CompilationUnit) return false;
  final uses = _NameUseCollector();
  root.accept(uses);
  var total = 0;
  for (final name in attribution.shown) {
    total += uses.bare[name]?.length ?? 0;
  }
  final prefix = attribution.prefix;
  if (prefix != null) {
    total += uses.bare[prefix]?.length ?? 0;
    total += uses.prefixed[prefix]?.length ?? 0;
  }
  return total == 0;
}

/// Occurrence index of bare and prefixed names outside directives.
///
/// One walk per denylisted import (rare): every [SimpleIdentifier]
/// records whether it sits in a catch `on` head position, and every
/// [NamedType] records its head name the same way, plus
/// `*Exception`/`*Error` names in classification positions
/// (`is`/`as` checks, annotations — never constructions). Both are
/// needed: analyzer 14 models declaration/type names as [Token]s
/// (never visited as identifiers), so the `on` type itself only
/// surfaces through [NamedType]. Dotted types additionally record
/// their source prefix (the import-prefix reference is not visited
/// uniformly, so the prefix is read off the type source instead —
/// consistent with the identifier walk either way).
class _NameUseCollector extends RecursiveAstVisitor<void> {
  /// Bare-name occurrences: name to per-occurrence carved flags.
  final bare = <String, List<bool>>{};

  /// Dotted-type prefixes: prefix to per-occurrence carved flags.
  final prefixed = <String, List<bool>>{};

  @override
  void visitImportDirective(ImportDirective node) {
    // Combinators and prefixes declare, never use.
  }

  @override
  void visitExportDirective(ExportDirective node) {
    // Re-exports are not file-local references.
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    bare.putIfAbsent(node.name, () => []).add(_isOnHead(node));
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    final parent = node.parent;
    final onHead = parent is CatchClause && parent.exceptionType == node;
    final lexeme = node.name.lexeme;
    final dotName = lexeme.lastIndexOf('.');
    final simple = dotName >= 0 ? lexeme.substring(dotName + 1) : lexeme;
    // Carved: on-head (any name), or an *Exception/*Error name in a
    // classification position. Constructions stay uncarved even for
    // exception names (`throw const E(...)` is a value use).
    final carved =
        onHead || (parent is! ConstructorName && _isExceptionName(simple));
    bare.putIfAbsent(lexeme, () => []).add(carved);
    if (dotName >= 0) {
      // Qualified head (`p.E`): the unqualified name counts too, so
      // `show E` + `as p` carves `on p.E` either way the token reads.
      bare.putIfAbsent(simple, () => []).add(carved);
    }
    final head = node.toSource().split('<').first.trim();
    final dot = head.indexOf('.');
    if (dot > 0) {
      prefixed.putIfAbsent(head.substring(0, dot), () => []).add(carved);
    }
    super.visitNamedType(node);
  }
}

/// True for exception-shaped type names (closed set): error
/// classification, never data access.
bool _isExceptionName(String simple) =>
    simple.endsWith('Exception') || simple.endsWith('Error');

/// True when [id] is the head name of a catch `on` type.
///
/// Walks up through qualified/type wrappers only; reaching the
/// [CatchClause] through its [exceptionType] is the only TRUE.
/// Import prefixes count via [ImportPrefixReference] (present in
/// `on p.E` regardless of visitation — the walk reads parents,
/// not visits).
bool _isOnHead(SimpleIdentifier id) {
  AstNode child = id;
  AstNode? current = id.parent;
  while (current != null && _isTypeWrapper(current)) {
    child = current;
    current = current.parent;
  }
  return current is CatchClause && current.exceptionType == child;
}

/// True for the nodes that can wrap a catch `on` head name:
/// qualified names, type annotations, and import prefixes.
bool _isTypeWrapper(AstNode node) =>
    node is PrefixedIdentifier ||
    node is NamedType ||
    node is ImportPrefixReference;

/// True when [superclass] names a widget base class.
bool _isWidgetSuperclass(NamedType? superclass) {
  if (superclass == null) return false;
  // toSource-based extraction avoids version-sensitive NamedType APIs.
  final source = superclass.toSource().split('<').first.trim();
  final name = source.contains('.') ? source.split('.').last : source;
  return isWidgetTypeName(name);
}

/// Package name of a `package:` URI, or null for any other scheme.
String? _packageName(String? uri) {
  if (uri == null || !uri.startsWith('package:')) return null;
  final rest = uri.substring('package:'.length);
  final slash = rest.indexOf('/');
  if (slash <= 0) return null;
  return rest.substring(0, slash);
}
