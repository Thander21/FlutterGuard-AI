// FG-LINT-009: forbid suppressions and empty catch blocks.
//
// Suppressions silence the gate itself and an empty `catch` buries the
// failure: both trade a compile-time finding for a production incident
// (Root Cause Only). Parsing only (no type resolution), so vectors need
// no dependencies.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/line_info.dart';

import '../rule_params.dart';
import '../util.dart';
import 'rule_violation.dart';

/// A single FG-LINT-009 violation.
class LintSuppressionViolation implements RuleViolation {
  const LintSuppressionViolation({
    required this.line,
    required this.message,
    this.isCommentOnly = false,
  });

  /// 1-based line number of the suppression comment or catch clause.
  @override
  final int line;

  @override
  final String message;

  /// True for a catch holding only a comment (warns, not errors).
  final bool isCommentOnly;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-LINT-009 violation found.
List<LintSuppressionViolation> analyzeLintSuppressionFile(String path) {
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final guard = LintSuppressionGuard(
    result.lineInfo,
    source,
    waived: loadWaiveTokens(path),
  );
  result.unit.accept(guard);
  _scanComments(result.unit, guard.checkComment);
  return guard.violations..sort((a, b) => a.line.compareTo(b.line));
}

/// Walks every comment in [unit] outside the AST visitor walk.
///
/// `CommentToken` is not exported by package:analyzer, so the
/// `precedingComments` chain is walked with one contained dynamic
/// variable; only the stable `lexeme`/`offset`/`next` members are read.
void _scanComments(
  CompilationUnit unit,
  void Function(String lexeme, int offset) onComment,
) {
  Token? token = unit.beginToken;
  while (token != null && !token.isEof) {
    dynamic comment = token.precedingComments;
    while (comment != null) {
      onComment(comment.lexeme as String, comment.offset as int);
      comment = comment.next;
    }
    token = token.next;
  }
}

/// Flags suppression comments and empty catch blocks.
///
/// Scope (R2-3, tightened F-033): any `//` line comment containing
/// a bare `ignore:` or `ignore_for_file:` (case-sensitive,
/// anywhere in the file), and any catch clause whose body holds
/// no real statement. Justified suppressions (same-line
/// rationale — `//`, a spaced dash, a marker word, or a non-code
/// comma item — a preceding-line marker rationale, or full
/// waive-token cover), doc (`///`), and block (`/* */`)
/// comments are never suppressions and stay clean.
/// Comment-only catches warn; fully-empty catches error.
class LintSuppressionGuard extends RecursiveAstVisitor<void> {
  LintSuppressionGuard(this._lineInfo, this._source, {this.waived = const {}});

  final LineInfo _lineInfo;
  final String _source;

  /// Project-blessed waiver tokens (`waive_tokens:`): a
  /// suppression covered in every code stays clean.
  final Set<String> waived;
  final List<LintSuppressionViolation> violations = [];

  late final List<String> _lines = _source.split('\n');

  /// Flags [lexeme] when it is a bare `//` suppression comment.
  ///
  /// A suppression carrying same-line rationale (see
  /// [_isJustified]) is a reviewed
  /// decision and stays clean (SYS-CAL-002 P1-5), as is one with
  /// rationale on the immediately preceding own-line `//`
  /// comment (SYS-CAL-003 R2-3).
  void checkComment(String lexeme, int offset) {
    if (!_isLineComment(lexeme)) return;
    final String? directive;
    if (lexeme.contains('ignore_for_file:')) {
      directive = 'ignore_for_file:';
    } else if (lexeme.contains('ignore:')) {
      directive = 'ignore:';
    } else {
      return;
    }
    if (_isJustified(lexeme, directive)) return;
    if (_hasPrecedingRationale(offset)) return;
    if (_coveredByWaiveTokens(lexeme, directive)) return;
    violations.add(
      LintSuppressionViolation(
        line: _lineInfo.getLocation(offset).lineNumber,
        message:
            "'//$directive' suppressions are forbidden; "
            'fix the root cause instead (or justify with // rationale '
            'on the same or preceding line)',
      ),
    );
  }

  /// True when the line above [offset] carries marker rationale:
  /// an own-line `//` comment (non-doc, non-ignore, no blank
  /// gap) with a waiver marker word plus text. Plain prose
  /// above justifies nothing (F-033).
  bool _hasPrecedingRationale(int offset) {
    final line = _lineInfo.getLocation(offset).lineNumber;
    if (line < 2) return false;
    final previous = _lines[line - 2].trim();
    if (!_isLineComment(previous)) return false;
    if (previous.contains('ignore_for_file:') || previous.contains('ignore:')) {
      return false;
    }
    return hasWaiverMarker(previous);
  }

  /// True when every suppression code in [lexeme] is waived:
  /// codes are the comma-separated items after [directive]
  /// (rationale tail after `//` stripped); the list must be
  /// non-empty with no blanks, and each item must name a
  /// [waived] token (fail-closed).
  bool _coveredByWaiveTokens(String lexeme, String directive) {
    if (waived.isEmpty) return false;
    var rest = lexeme.substring(lexeme.indexOf(directive) + directive.length);
    final tail = rest.indexOf('//');
    if (tail != -1) rest = rest.substring(0, tail);
    final codes = rest.split(',').map((item) => item.trim()).toList();
    if (codes.isEmpty || codes.any((code) => code.isEmpty)) return false;
    return codes.every(waived.contains);
  }

  @override
  void visitCatchClause(CatchClause node) {
    if (node.body.statements.every((s) => s is EmptyStatement)) {
      final body = _source.substring(node.body.offset, node.body.end);
      final commentOnly = body.contains('//') || body.contains('/*');
      violations.add(
        LintSuppressionViolation(
          line: _lineInfo.getLocation(node.offset).lineNumber,
          message: commentOnly
              ? 'comment-only catch block swallows errors; '
                    'handle the error or rethrow'
              : 'empty catch block swallows errors; '
                    'handle the error or rethrow',
          isCommentOnly: commentOnly,
        ),
      );
    }
    super.visitCatchClause(node);
  }
}

/// True for `//` comments, excluding `///` doc comments (`////…` counts
/// as an ordinary comment, matching the analyzer).
bool _isLineComment(String lexeme) {
  if (!lexeme.startsWith('//')) return false;
  if (!lexeme.startsWith('///')) return true;
  return lexeme.length > 3 && lexeme[3] == '/';
}

/// A bare marker word with nothing after it (`justificativa:`):
/// an empty rationale, never a justification.
final _bareMarker = RegExp(
  r'^(?:justificativa|rationale|reason|motivo):$',
  caseSensitive: false,
);

/// A spaced dash separator (`-`, en dash, em dash) followed by
/// non-blank text.
final _dashPattern = RegExp(r'\s[-\u2013\u2014]\s+\S');

/// One diagnostic code in an ignore list: a lower_snake
/// identifier, optionally `key=value` (`type=lint`).
final _codePattern = RegExp(r'^[a-z_][a-z0-9_]*(?:=[a-z0-9_]+)?$');

/// True when [lexeme] carries rationale after [directive]: a `//`
/// separator, a spaced dash, or a marker word (`justificativa:`,
/// `rationale:`, `reason:`, `motivo:`) followed by non-blank text,
/// or a comma-separated item that is not a diagnostic code
/// (`// ignore: a, b` stays bare; `// ignore: a, why` does not).
bool _isJustified(String lexeme, String directive) {
  final rest = lexeme.substring(lexeme.indexOf(directive) + directive.length);
  final separator = rest.indexOf('//');
  if (separator != -1 && rest.substring(separator + 2).trim().isNotEmpty) {
    return true;
  }
  if (hasWaiverMarker(rest) || _dashPattern.hasMatch(rest)) {
    return true;
  }
  final codes = separator == -1 ? rest : rest.substring(0, separator);
  return codes
      .split(',')
      .skip(1)
      .map((item) => item.trim())
      .any(
        (item) =>
            item.isNotEmpty &&
            !_codePattern.hasMatch(item) &&
            !_bareMarker.hasMatch(item),
      );
}
