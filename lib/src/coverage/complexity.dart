// SYS-COV-001: McCabe cyclomatic complexity per declaration.
//
// Pure, synchronous, AST-sited. Only named declarations WITH bodies
// are scored (functions, methods, constructors); non-test closures
// and local functions fold their branches into the enclosing
// entry, and bodiless declarations (abstract/external) are
// skipped. Test-API closures (`test`/`group`/`setUp`/`setUpAll`/
// `tearDown`/`tearDownAll` in a test-importing file) score as
// independent entries (F-032).
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

/// Cyclomatic complexity of one scored declaration.
class MethodComplexity {
  const MethodComplexity({
    required this.name,
    required this.line,
    required this.endLine,
    required this.complexity,
  });

  /// `Class.method` or a bare function name.
  final String name;

  /// 1-based first line.
  final int line;

  /// 1-based last line (inclusive).
  final int endLine;

  final int complexity;

  @override
  String toString() => '$name (lines $line-$endLine): CC $complexity';
}

/// Scores every named declaration with a body in [source], in source
/// order (SYS-COV-001 §2 counting table).
List<MethodComplexity> analyzeComplexity(String source, {String? path}) {
  final result = parseString(
    content: source,
    path: path ?? 'complexity.dart',
    throwIfDiagnostics: false,
  );
  final collector = _ComplexityCollector(result.lineInfo);
  result.unit.accept(collector);
  return collector.methods..sort((a, b) => a.line.compareTo(b.line));
}

/// Test-API invocation names whose closure arguments score as
/// independent entries (F-032, TS-25).
const testApiNames = <String>{
  'test',
  'group',
  'setUp',
  'setUpAll',
  'tearDown',
  'tearDownAll',
};

class _ComplexityCollector extends RecursiveAstVisitor<void> {
  _ComplexityCollector(this._lineInfo);

  final LineInfo _lineInfo;
  final List<MethodComplexity> methods = [];
  final List<String?> _classStack = [];
  final List<int> _branchStack = [];
  final List<String> _nameStack = [];
  var _hasTestImport = false;

  String? get _className =>
      _classStack.reversed.firstWhere((n) => n != null, orElse: () => null);

  void _count() {
    if (_branchStack.isNotEmpty) {
      _branchStack[_branchStack.length - 1]++;
    }
  }

  void _pushClass(String? name, AstNode node, void Function() visit) {
    _classStack.add(name);
    visit();
    _classStack.removeLast();
  }

  /// Opens a scored entry for [node] when it has a Dart body and no
  /// entry is already open (nested declarations fold into the outer).
  void _entry(String name, AstNode node, FunctionBody body) {
    if (body is EmptyFunctionBody || body is NativeFunctionBody) {
      superVisit(node);
      return;
    }
    if (_branchStack.isNotEmpty) {
      superVisit(node);
      return;
    }
    _branchStack.add(0);
    _nameStack.add(name);
    superVisit(node);
    final branches = _branchStack.removeLast();
    _nameStack.removeLast();
    methods.add(
      MethodComplexity(
        name: name,
        line: _lineInfo.getLocation(node.offset).lineNumber,
        endLine: _lineInfo.getLocation(node.end).lineNumber,
        complexity: 1 + branches,
      ),
    );
  }

  /// Opens an independent entry for a test-API closure: its
  /// branches count toward itself only, never the enclosing
  /// entry (stack discipline pauses the outer counter).
  void _closureEntry(String name, FunctionExpression node) {
    _branchStack.add(0);
    _nameStack.add(name);
    super.visitFunctionExpression(node);
    final branches = _branchStack.removeLast();
    _nameStack.removeLast();
    methods.add(
      MethodComplexity(
        name: name,
        line: _lineInfo.getLocation(node.offset).lineNumber,
        endLine: _lineInfo.getLocation(node.end).lineNumber,
        complexity: 1 + branches,
      ),
    );
  }

  /// The test-API invocation [node] is a direct argument of, or
  /// null when the closure folds into the enclosing entry.
  MethodInvocation? _testApiCall(FunctionExpression node) {
    if (!_hasTestImport || _branchStack.isEmpty) return null;
    final args = node.parent;
    if (args is! ArgumentList) return null;
    final call = args.parent;
    if (call is! MethodInvocation || call.target != null) return null;
    if (!testApiNames.contains(call.methodName.name)) return null;
    return call;
  }

  /// Recurses without re-entering the entry logic. Each override calls
  /// the matching `super.visitX`, so this dispatches on node type.
  void superVisit(AstNode node) {
    if (node is FunctionDeclaration) {
      super.visitFunctionDeclaration(node);
    } else if (node is MethodDeclaration) {
      super.visitMethodDeclaration(node);
    } else if (node is ConstructorDeclaration) {
      super.visitConstructorDeclaration(node);
    } else {
      node.visitChildren(this);
    }
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) => _pushClass(
    node.namePart.typeName.lexeme,
    node,
    () => super.visitClassDeclaration(node),
  );

  @override
  void visitMixinDeclaration(MixinDeclaration node) => _pushClass(
    node.name.lexeme,
    node,
    () => super.visitMixinDeclaration(node),
  );

  @override
  void visitEnumDeclaration(EnumDeclaration node) => _pushClass(
    node.namePart.typeName.lexeme,
    node,
    () => super.visitEnumDeclaration(node),
  );

  // No extension-type override: the AST node is experimental in the
  // pinned analyzer, and suppression comments violate FG-LINT-009.
  // Methods inside extension types are scored with bare names.
  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) => _pushClass(
    node.name?.lexeme,
    node,
    () => super.visitExtensionDeclaration(node),
  );

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _entry(node.name.lexeme, node, node.functionExpression.body);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final name = node.name.lexeme;
    final cls = _className;
    _entry(cls == null ? name : '$cls.$name', node, node.body);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final cls = _className ?? '';
    final name = node.name?.lexeme;
    _entry(name == null ? cls : '$cls.$name', node, node.body);
  }

  @override
  void visitImportDirective(ImportDirective node) {
    final uri = node.uri.stringValue ?? '';
    if (uri.startsWith('package:test/') ||
        uri.startsWith('package:flutter_test/')) {
      _hasTestImport = true;
    }
    super.visitImportDirective(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final call = _testApiCall(node);
    if (call == null) {
      super.visitFunctionExpression(node);
      return;
    }
    final enclosing = _nameStack.isEmpty ? '<file>' : _nameStack.last;
    final api = call.methodName.name;
    final args = call.argumentList.arguments;
    final first = args.isEmpty ? null : args.first;
    final label = first is SimpleStringLiteral
        ? "'${first.value}'"
        : '@${_lineInfo.getLocation(node.offset).lineNumber}';
    _closureEntry('closure in $enclosing ($api $label)', node);
  }

  @override
  void visitIfStatement(IfStatement node) {
    _count();
    super.visitIfStatement(node);
  }

  @override
  void visitIfElement(IfElement node) {
    _count();
    super.visitIfElement(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    _count();
    super.visitForStatement(node);
  }

  @override
  void visitForElement(ForElement node) {
    _count();
    super.visitForElement(node);
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    _count();
    super.visitWhileStatement(node);
  }

  @override
  void visitDoStatement(DoStatement node) {
    _count();
    super.visitDoStatement(node);
  }

  @override
  void visitSwitchCase(SwitchCase node) {
    _count();
    super.visitSwitchCase(node);
  }

  @override
  void visitSwitchPatternCase(SwitchPatternCase node) {
    _count();
    super.visitSwitchPatternCase(node);
  }

  @override
  void visitCatchClause(CatchClause node) {
    _count();
    super.visitCatchClause(node);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    _count();
    super.visitConditionalExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    switch (node.operator.type) {
      case TokenType.AMPERSAND_AMPERSAND:
      case TokenType.BAR_BAR:
      case TokenType.QUESTION_QUESTION:
        _count();
      default:
        break;
    }
    super.visitBinaryExpression(node);
  }
}
