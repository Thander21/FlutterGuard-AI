// FG-TOK-020: hardcoded design tokens.
//
// A literal Color(0x...) in a widget bypasses the theme: dark
// mode, branding, and contrast fixes all live in the color
// scheme. Unnamed Color(...) (any argument, fail-closed) and
// the channel ctors fromARGB/fromRGBO flag everywhere outside
// the theme_tokens except files (default: theme/themes dirs under
// lib/ and *_theme/*_colors/color_scheme* files, replaced by a
// configured except); projects add radius/spacing
// entries under extra_ctors. Unlike FG-BAN-018/FG-LOG-019 the
// rule defaults ON — a Color construction is never valid
// outside a theme file. Parsing only (no type resolution).
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../rule_params.dart';
import 'rule_violation.dart';

/// Default `except` globs (the project's own theme files), used
/// only when the yaml sets no `theme_tokens.except`; a configured
/// `except` (even an empty list) replaces them. Keys may be
/// config-relative or absolute, hence the leading `**`.
const _defaultThemeExcept = <String>[
  '**/lib/**/theme/**',
  '**/lib/**/themes/**',
  '**/*_theme.dart',
  '**/*_colors.dart',
  '**/color_scheme*.dart',
];

/// Channel ctors banned alongside the unnamed Color(...).
const _channelCtors = <String>{'fromARGB', 'fromRGBO'};

/// One extra_ctors entry: a whole type (`EdgeInsets`) or a single
/// named ctor (`BorderRadius.circular`).
class TokExtra {
  const TokExtra(this.type, [this.ctor]);

  /// Simple type name.
  final String type;

  /// Ctor name, or null for the whole type.
  final String? ctor;

  /// Parses `Type` or `Type.ctor` (null when malformed —
  /// wrong arity, empty segments, or a lowercase type).
  static TokExtra? parse(String entry) {
    final parts = entry.split('.');
    if (parts.length == 1 && parts[0].isNotEmpty && _isCapitalized(parts[0])) {
      return TokExtra(parts[0]);
    }
    if (parts.length == 2 &&
        parts[0].isNotEmpty &&
        parts[1].isNotEmpty &&
        _isCapitalized(parts[0])) {
      return TokExtra(parts[0], parts[1]);
    }
    return null;
  }
}

/// A single FG-TOK-020 violation.
class TokViolation implements RuleViolation {
  const TokViolation({required this.line, required this.message});

  /// 1-based line number of the hardcoded token.
  @override
  final int line;

  @override
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Analyzes [path] and returns every FG-TOK-020 violation found.
///
/// [config] injects a section (tests) and is used verbatim; without
/// it the nearest `flutterguard.yaml` is discovered and loaded, and
/// the default theme-file globs apply unless the section sets `except`.
List<TokViolation> analyzeTokFile(String path, {FlatRuleConfig? config}) {
  return runFlatRule(
    path,
    config: config ?? _loadTokConfig(path),
    section: 'theme_tokens',
    namesKey: 'extra_ctors',
    defaults: const {},
    defaultOn: true,
    scan: (names, message) => _scanTokFile(path, names, message),
  );
}

/// Self-loads the `theme_tokens` section, falling back to
/// [_defaultThemeExcept] when the section has no `except` key.
FlatRuleConfig _loadTokConfig(String path) {
  final loaded = FlatRuleConfig.load(
    path,
    'theme_tokens',
    'extra_ctors',
    defaultOn: true,
  );
  if (loaded.except.isNotEmpty) return loaded;
  final raw = RuleSection.load(path, 'theme_tokens').value;
  if (raw is Map && raw.containsKey('except')) return loaded;
  return FlatRuleConfig(
    names: loaded.names,
    except: _defaultThemeExcept,
    message: loaded.message,
    baseDir: loaded.baseDir,
  );
}

/// Parses [path] and collects hardcoded tokens (raw names become
/// [TokExtra] entries; malformed ones drop), then drops
/// constructions on waive-token lines (F-031).
List<TokViolation> _scanTokFile(
  String path,
  Set<String> names,
  String? message,
) {
  final extras = names.map(TokExtra.parse).whereType<TokExtra>().toList();
  final source = File(path).readAsStringSync();
  final result = parseString(content: source, path: path);
  final guard = ThemeTokenGuard(result.lineInfo, extras, message: message);
  result.unit.accept(guard);
  final waived = loadWaiveTokens(path);
  if (waived.isEmpty) return guard.violations;
  final lines = source.split('\n');
  return guard.violations
      .where((violation) => !_onWaivedLine(lines, violation.line, waived))
      .toList();
}

/// True when 1-based [line] or the line directly above carries
/// `// ignore:` naming a [waived] token (any-code match). The
/// own line needs a `//` marker before the directive (string
/// content never waives); the preceding line must be an
/// own-line `//` comment (non-doc, like the waiver rule).
bool _onWaivedLine(List<String> lines, int line, Set<String> waived) {
  bool blesses(String code) => waived.contains(code);
  bool scanLine(String text, {required bool ownLine}) {
    final marker = text.indexOf('//');
    if (marker < 0) return false;
    if (!ownLine) {
      final trimmed = text.trim();
      if (!trimmed.startsWith('//') || trimmed.startsWith('///')) {
        return false;
      }
    }
    final comment = text.substring(marker);
    final at = comment.indexOf('ignore:');
    if (at < 0) return false;
    final codes = comment.substring(at + 'ignore:'.length).split(',');
    return codes.map((code) => code.trim()).any(blesses);
  }

  if (line < 1 || line > lines.length) return false;
  if (scanLine(lines[line - 1], ownLine: true)) return true;
  if (line < 2) return false;
  return scanLine(lines[line - 2], ownLine: false);
}

/// Flags Color constructions and configured extra ctors.
///
/// Parse-only shapes (no resolution): bare `C(...)` and
/// `C.named(...)` arrive as `MethodInvocation`s; only
/// `const`/`new` force `InstanceCreationExpression` — and there
/// the parser folds `C.named` into the dotted type source
/// (`name` stays null), indistinguishable from a `p.C` import
/// prefix. Both overrides therefore decode (type, ctor) from
/// syntax: a capitalized first segment reads as `Class.ctor`,
/// a lowercase one as a prefix (whole-type only).
///
/// A use is a construction whose type is `Color` with an
/// unnamed/`fromARGB`/`fromRGBO` constructor, or whose
/// type/(type, ctor) matches an extra. Properties
/// (`theme.primary`, `Colors.red`) never match.
class ThemeTokenGuard extends RecursiveAstVisitor<void> {
  ThemeTokenGuard(this._lineInfo, this._extras, {this.message});

  final LineInfo _lineInfo;
  final List<TokExtra> _extras;
  final String? message;
  final List<TokViolation> violations = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final parts = _splitCreation(node.constructorName.type.toSource());
    _check(parts.type, parts.ctor, node.offset);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if (target == null) {
      if (_isCapitalized(node.methodName.name)) {
        _check(node.methodName.name, null, node.offset);
      }
    } else if (target is SimpleIdentifier) {
      if (_isCapitalized(target.name)) {
        _check(target.name, node.methodName.name, node.offset);
      } else if (_isCapitalized(node.methodName.name)) {
        _check(node.methodName.name, null, node.offset);
      }
    }
    super.visitMethodInvocation(node);
  }

  void _check(String type, String? ctor, int offset) {
    if (!_isBanned(type, ctor)) return;
    final display = ctor == null ? '$type(...)' : '$type.$ctor(...)';
    final custom = message;
    violations.add(
      TokViolation(
        line: _lineInfo.getLocation(offset).lineNumber,
        message: custom == null || custom.isEmpty
            ? "hardcoded '$display' outside the theme; use a theme token"
            : "hardcoded '$display' outside the theme: $custom",
      ),
    );
  }

  /// True for default Color ctors and configured extras.
  bool _isBanned(String type, String? ctor) {
    if (type == 'Color' && (ctor == null || _channelCtors.contains(ctor))) {
      return true;
    }
    for (final extra in _extras) {
      if (extra.type != type) continue;
      if (extra.ctor == null || extra.ctor == ctor) return true;
    }
    return false;
  }
}

/// True when [name] starts uppercase (leading underscores ignored).
bool _isCapitalized(String name) {
  final stripped = name.replaceAll(RegExp('^_+'), '');
  if (stripped.isEmpty) return false;
  final first = stripped[0];
  return first.toUpperCase() == first;
}

/// Splits a forced-creation type source into (type, ctor):
/// `C` → whole type; `C.named` → the named ctor; `p.C` →
/// whole type (lowercase first segment reads as a prefix).
/// Longer chains take the outer ends (`p.C.named` → `C`,
/// `named`).
({String type, String? ctor}) _splitCreation(String source) {
  final parts = source.split('<').first.trim().split('.');
  if (parts.length == 1) return (type: parts[0], ctor: null);
  if (parts.length == 2) {
    if (_isCapitalized(parts[0])) {
      return (type: parts[0], ctor: parts[1]);
    }
    return (type: parts[1], ctor: null);
  }
  if (_isCapitalized(parts[0])) {
    return (type: parts[0], ctor: parts.last);
  }
  return (type: parts[1], ctor: parts.last);
}
