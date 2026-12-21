// FG-ENV-029: .env keys must match .env.example.
//
// A `.env` that drifts from its `.env.example` boots the next
// clone with a hole (or ships a key nobody documented). Every
// `.env*` file must set exactly the keys its sibling example
// documents, after removing `retired:` keys from both sides;
// and every string-literal key read via `dotenv.env['K']` /
// `dotenv.get('K')` in Dart code must be documented in the
// nearest upward `.env.example`. Keys only: the text after
// the first `=` is never read and findings name keys, never
// values. A missing or unreadable example fails open (parity
// is unjudgeable); the example oracle itself is never judged.
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../rule_params.dart';
import 'rule_violation.dart';

/// A single FG-ENV-029 violation.
class EnvViolation implements RuleViolation {
  const EnvViolation({required this.line, required this.message});

  /// 1-based line number of the extra key, 1 for a missing key
  /// (file-level — the key has no line to land on), or of the
  /// code-read site.
  @override
  final int line;

  @override
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-ENV-029 violation found.
///
/// `.env*` files get file parity against the sibling example;
/// `.dart` files get code-read parity against the nearest upward
/// example (read-extraction only).
List<EnvViolation> analyzeEnvFile(String path) {
  if (path.endsWith('.dart')) return analyzeEnvCodeFile(path);
  final normalized = path.replaceAll(r'\', '/');
  final base = normalized.split('/').last;
  if (base == '.env.example') return const [];
  final dir = normalized.contains('/')
      ? normalized.substring(0, normalized.lastIndexOf('/'))
      : '.';
  final example = File('$dir/.env.example');
  if (!example.existsSync()) return const [];
  final String exampleSource;
  try {
    exampleSource = example.readAsStringSync();
  } catch (_) {
    return const [];
  }
  final retired = _loadRetired(path);
  final exampleKeys = _keySet(exampleSource)..removeAll(retired);
  final envKeys = _keyLines(File(path).readAsStringSync())
    ..removeWhere((key, _) => retired.contains(key));
  final violations = <EnvViolation>[];
  for (final entry in envKeys.entries) {
    if (!exampleKeys.contains(entry.key)) {
      violations.add(
        EnvViolation(
          line: entry.value,
          message:
              "'$base' sets '${entry.key}' missing from '.env.example'; "
              'document it or drop it',
        ),
      );
    }
  }
  for (final key in exampleKeys) {
    if (!envKeys.containsKey(key)) {
      violations.add(
        EnvViolation(
          line: 1,
          message: "'$base' lacks '$key' from '.env.example'; add it",
        ),
      );
    }
  }
  return violations..sort((a, b) => a.line.compareTo(b.line));
}

/// Keys bound in [source] (set semantics; first spelling wins).
Set<String> _keySet(String source) => _keyLines(source).keys.toSet();

/// Key bound per line in [source] (first spelling wins), tolerant
/// of CRLF and a leading BOM.
Map<String, int> _keyLines(String source) {
  final keys = <String, int>{};
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    if (i == 0 && line.startsWith('\uFEFF')) line = line.substring(1);
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    final key = _bindingKey(line);
    if (key != null) keys.putIfAbsent(key, () => i + 1);
  }
  return keys;
}

/// Key bound by [line], or null for comments, blanks, and
/// non-bindings. Only the text before the first `=` is ever read
/// (values stay unread); one optional `export` prefix strips.
String? _bindingKey(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty || trimmed.startsWith('#')) return null;
  var rest = trimmed;
  if (rest.startsWith('export ') || rest.startsWith('export\t')) {
    rest = rest.substring('export'.length).trim();
  }
  final equals = rest.indexOf('=');
  if (equals < 0) return null;
  final key = rest.substring(0, equals).trim();
  if (key.isEmpty) return null;
  if (key.contains(' ') || key.contains('\t')) return null;
  return key;
}

/// Retired keys from the `env_keys:` section's `retired:` list
/// (nearest config wins; anything malformed degrades to none —
/// never verdicts).
Set<String> _loadRetired(String path) {
  final raw = RuleSection.load(path, 'env_keys').value;
  if (raw is! Map) return const {};
  final list = raw['retired'];
  if (list is! List) return const {};
  final retired = <String>{};
  for (final item in list) {
    if (item is String && item.isNotEmpty) retired.add(item);
  }
  return retired;
}

/// Code-read parity for a Dart file: every string-literal key
/// read via `dotenv.env['K']` / `dotenv.get('K')` must be
/// documented in the nearest upward `.env.example`. Missing or
/// unreadable examples fail open; retired keys never flag.
List<EnvViolation> analyzeEnvCodeFile(String path) {
  final example = _nearestExample(path);
  if (example == null) return const [];
  final String exampleSource;
  try {
    exampleSource = example.readAsStringSync();
  } catch (_) {
    return const [];
  }
  final documented = _keySet(exampleSource)..removeAll(_loadRetired(path));
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final reads = _EnvReadCollector(result.lineInfo);
  result.unit.accept(reads);
  final violations = <EnvViolation>[];
  for (final read in reads.keys) {
    if (!documented.contains(read.key)) {
      violations.add(
        EnvViolation(
          line: read.line,
          message:
              "'${read.key}' is read in code but missing from "
              "'.env.example'; document it",
        ),
      );
    }
  }
  return violations..sort((a, b) => a.line.compareTo(b.line));
}

/// Nearest `.env.example` walking up from [path]'s directory,
/// or null when none exists up to the filesystem root.
File? _nearestExample(String path) {
  var dir = File(path).absolute.parent.path.replaceAll(r'\', '/');
  while (true) {
    final candidate = File('$dir/.env.example');
    if (candidate.existsSync()) return candidate;
    if (dir == '/' || RegExp(r'^[A-Za-z]:/?$').hasMatch(dir)) return null;
    final idx = dir.lastIndexOf('/');
    if (idx < 0) return null;
    dir = idx == 0 ? '/' : dir.substring(0, idx);
  }
}

/// One literal env-key read: the key plus its 1-based line.
class _EnvRead {
  const _EnvRead(this.key, this.line);

  final String key;
  final int line;
}

/// Collects string-literal `dotenv.env['K']` / `dotenv.get('K')`
/// reads (parse-only: unqualified `dotenv` receiver, literal
/// key — anything else is untracked).
class _EnvReadCollector extends RecursiveAstVisitor<void> {
  _EnvReadCollector(this._lineInfo);

  final LineInfo _lineInfo;
  final List<_EnvRead> keys = [];

  void _add(Expression key, AstNode site) {
    if (key is SimpleStringLiteral) {
      keys.add(
        _EnvRead(key.value, _lineInfo.getLocation(site.offset).lineNumber),
      );
    }
  }

  /// Unwraps a call argument to its value expression (named
  /// arguments cannot be keys — `get(key: 'K')` is untracked).
  Expression? _valueOf(Argument argument) =>
      argument is Expression ? argument : null;

  @override
  void visitIndexExpression(IndexExpression node) {
    if (_isDotenvEnv(node.realTarget)) _add(node.index, node);
    super.visitIndexExpression(node);
  }

  /// True for the `dotenv.env` map access, in both AST shapes
  /// (simple `a.b` parses as [PrefixedIdentifier], complex
  /// receivers as [PropertyAccess]).
  bool _isDotenvEnv(Expression target) {
    if (target is PrefixedIdentifier) {
      return target.prefix.name == 'dotenv' && target.identifier.name == 'env';
    }
    return target is PropertyAccess &&
        target.propertyName.name == 'env' &&
        target.realTarget is SimpleIdentifier &&
        (target.realTarget as SimpleIdentifier).name == 'dotenv';
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target is SimpleIdentifier &&
        (node.target as SimpleIdentifier).name == 'dotenv' &&
        node.methodName.name == 'get' &&
        node.argumentList.arguments.isNotEmpty) {
      final key = _valueOf(node.argumentList.arguments.first);
      if (key != null) _add(key, node);
    }
    super.visitMethodInvocation(node);
  }
}
