// Shared widget-creation shapes (FG-LAY-004 + FG-LAY-035).
//
// Parse-only decoders both viewport guards build on: dotted-type
// splits, creation (prefix, simple) pairs, and named-argument
// lookup. One definition serves both rules (SYS-DRY-001: no twin
// scans, no twin switches).

import 'package:analyzer/dart/ast/ast.dart';

/// Splits a dotted type source into (prefix, simple): `pw.Row`
/// hands back both, bare `Row` hands back (null, `Row`).
(String?, String) splitPrefixedCreation(String source) {
  final base = source.split('<').first.trim();
  final dot = base.lastIndexOf('.');
  if (dot == -1) return (null, base);
  return (base.substring(0, dot), base.substring(dot + 1));
}

/// Decodes the widget [widget] creates into (prefix, simple):
/// `pw.Text(...)` hands back both, bare `Text` hands back
/// (null, `Text`), `.rich` spellings resolve to the widget
/// name, and non-creations hand back (null, null).
({String? prefix, String? simple}) decodeCreation(Expression widget) {
  if (widget is InstanceCreationExpression) {
    final split = splitPrefixedCreation(widget.constructorName.type.toSource());
    return (prefix: split.$1, simple: split.$2);
  }
  if (widget is! MethodInvocation) return (prefix: null, simple: null);
  final target = widget.target;
  final method = widget.methodName.name;
  if (target == null) return (prefix: null, simple: method);
  if (target is SimpleIdentifier) {
    if (method == 'rich') return (prefix: null, simple: target.name);
    return (prefix: target.name, simple: method);
  }
  if (target is PrefixedIdentifier) {
    if (method == 'rich') {
      return (prefix: target.prefix.name, simple: target.identifier.name);
    }
    return (prefix: null, simple: null);
  }
  return (prefix: null, simple: null);
}

/// Creation prefix of [widget] (`pw` for `pw.Text(...)`), or
/// null for bare creations and non-creations.
String? creationPrefixOf(Expression widget) => decodeCreation(widget).prefix;

/// Value of the `[name]:` argument of [widget], or null when absent.
/// First match wins (duplicate named args don't compile).
Expression? namedArgumentValueOf(Expression widget, String name) {
  final ArgumentList arguments;
  if (widget is InstanceCreationExpression) {
    arguments = widget.argumentList;
  } else if (widget is MethodInvocation) {
    arguments = widget.argumentList;
  } else {
    return null;
  }
  for (final argument in arguments.arguments) {
    if (argument is NamedArgument && argument.name.lexeme == name) {
      return argument.argumentExpression;
    }
  }
  return null;
}
