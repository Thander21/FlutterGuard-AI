// Schema-v2 config loader (SYS-CLI-001a §2): walk-up discovery of
// `flutterguard.yaml` plus per-rule toggles. Shared by `check` and
// the lite loop; `grade` always runs the full registry (it validates
// the rules themselves). Discovery itself lives in `../util.dart`
// (shared with self-loading rules); this file owns the `rules` map.
import 'dart:io';

import 'package:yaml/yaml.dart';

import '../rule_params.dart';
import '../util.dart';
import 'rules.dart';

/// [analyzers] minus the rules disabled for [target] by the nearest
/// config. No config, unparseable YAML, non-map `rules`,
/// non-boolean values, and unknown ids all default to enabled: the
/// gate never silently shrinks (typos surface as unexpected
/// findings). The `all` key resets the default (`all: false` +
/// explicit `true`s allow-lists).
List<RuleAnalyzer> enabledAnalyzers(
  String target,
  List<RuleAnalyzer> analyzers,
) {
  final config = _loadRules(target);
  if (config == null) return analyzers;
  return analyzers.where((rule) {
    return config.explicit[rule.id] ?? config.defaultEnabled;
  }).toList();
}

/// Parsed `rules` map: the default plus explicit per-rule values.
class _RulesConfig {
  const _RulesConfig({required this.defaultEnabled, required this.explicit});

  final bool defaultEnabled;
  final Map<String, bool> explicit;
}

/// Top-level `exclude:` globs plus the config dir they relativize
/// against (extends the built-in machine-output defaults, never
/// replaces them).
class ExcludeConfig {
  const ExcludeConfig({required this.patterns, required this.baseDir});

  final Set<String> patterns;

  /// Forward-slash config directory anchoring the globs.
  final String baseDir;
}

/// Loads the top-level `exclude:` list of the nearest config.
/// Missing/broken configs and non-list values yield no patterns;
/// non-string entries are skipped. Never throws. Delegates to the
/// shared section loader (the twin it replaced rated TP under
/// SYS-DRY-001).
ExcludeConfig loadExcludes(String target) {
  final section = RuleSection.load(target, 'exclude');
  final raw = section.value;
  if (raw is! List) {
    return const ExcludeConfig(patterns: {}, baseDir: '');
  }
  return ExcludeConfig(
    patterns: {
      for (final entry in raw)
        if (entry is String) entry,
    },
    baseDir: section.baseDir,
  );
}

/// Reads the `rules` map of the nearest config, or null when no
/// config applies. Never throws on config problems.
_RulesConfig? _loadRules(String target) {
  final config = findConfig(target);
  if (config == null) return null;
  dynamic doc;
  try {
    doc = loadYaml(File(config).readAsStringSync());
  } catch (_) {
    return null;
  }
  if (doc is! Map) return null;
  final rules = doc['rules'];
  if (rules is! Map) return null;
  var defaultEnabled = true;
  final all = rules['all'];
  if (all is bool) defaultEnabled = all;
  final explicit = <String, bool>{};
  rules.forEach((key, value) {
    if (key == 'all' || key is! String || value is! bool) return;
    explicit[key] = value;
  });
  return _RulesConfig(defaultEnabled: defaultEnabled, explicit: explicit);
}
