import 'dart:io';

import 'package:flutterguard_ai/flutterguard_ai.dart';
import 'package:test/test.dart';

void main() {
  group('FG-ENV-029 env guard', () {
    test('flags key gaps in the golden bad vector', () {
      final violations = analyzeEnvFile('benchmark/vectors/tc29/bad/.env');
      expect(violations.map((v) => v.line), [1, 2]);
      expect(violations[0].message, contains("'API_KEY'"));
      expect(violations[0].message, contains('lacks'));
      expect(violations[1].message, contains("'EXTRA_KEY'"));
      for (final violation in violations) {
        expect(violation.message, isNot(contains('oops')));
        expect(violation.message, isNot(contains('staging')));
      }
    });

    test('spares the golden good vector (zero false positives)', () {
      final violations = analyzeEnvFile('benchmark/vectors/tc29/good/.env');
      expect(violations, isEmpty);
    });

    test('skips bare keys and colon lines', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/.env.example').writeAsStringSync('A=\n');
        File('${root.path}/.env').writeAsStringSync('A=1\nBARE\nWEIRD: x\n');
        expect(analyzeEnvFile('${root.path}/.env'), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('stays silent without a sibling example', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/.env').writeAsStringSync('A=1\n');
        expect(analyzeEnvFile('${root.path}/.env'), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('never judges the example oracle itself', () {
      expect(
        analyzeEnvFile('benchmark/vectors/tc29/bad/.env.example'),
        isEmpty,
      );
    });

    test('tolerates CRLF and strips the BOM', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/.env.example').writeAsStringSync('A=\r\nB=\r\n');
        File('${root.path}/.env').writeAsStringSync('\uFEFFA=1\r\nB=2\r\n');
        expect(analyzeEnvFile('${root.path}/.env'), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('retired keys skip both directions (F-029)', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/flutterguard.yaml').writeAsStringSync('''
env_keys:
  retired: [OLD_KEY]
''');
        File('${root.path}/.env.example').writeAsStringSync('A=\n');
        File('${root.path}/.env').writeAsStringSync('A=1\nOLD_KEY=x\n');
        expect(analyzeEnvFile('${root.path}/.env'), isEmpty);
        File('${root.path}/.env.example').writeAsStringSync('A=\nOLD_KEY=\n');
        File('${root.path}/.env').writeAsStringSync('A=1\n');
        expect(analyzeEnvFile('${root.path}/.env'), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('malformed retired lists degrade to no retirements (F-029)', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/flutterguard.yaml')
            .writeAsStringSync('env_keys: [oops]\n');
        File('${root.path}/.env.example').writeAsStringSync('A=\n');
        File('${root.path}/.env').writeAsStringSync('A=1\nOLD_KEY=x\n');
        final violations = analyzeEnvFile('${root.path}/.env');
        expect(violations.map((v) => v.line), [2]);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('flags code-read keys missing from the example (F-029)', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/.env.example').writeAsStringSync('A=\n');
        final dart = '${root.path}/lib/main.dart';
        File(dart).parent.createSync(recursive: true);
        File(dart).writeAsStringSync('''
import 'package:flutter_dotenv/flutter_dotenv.dart';
void f() {
  final a = dotenv.env['A'];
  final b = dotenv.env['MISSING'];
  final c = dotenv.get('ALSO_MISSING');
  final d = dotenv.env[name];
}
''');
        final violations = analyzeEnvFile(dart);
        expect(violations.map((v) => v.line), [4, 5]);
        expect(violations[0].message, contains("'MISSING'"));
        expect(violations[0].message, contains('.env.example'));
        for (final violation in violations) {
          expect(violation.message, isNot(contains('dotenv')));
        }
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('code reads stay silent without an upward example (F-029)', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        final dart = '${root.path}/lib/main.dart';
        File(dart).parent.createSync(recursive: true);
        File(dart).writeAsStringSync('''
void f() {
  final b = dotenv.env['MISSING'];
}
''');
        expect(analyzeEnvFile(dart), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('flags code reads through check (F-029)', () {
      final root = Directory.systemTemp.createTempSync('env_test.');
      try {
        File('${root.path}/.env.example').writeAsStringSync('A=\n');
        final dart = '${root.path}/lib/main.dart';
        File(dart).parent.createSync(recursive: true);
        File(dart).writeAsStringSync('''
void f() {
  final b = dotenv.env['MISSING'];
}
''');
        final result = checkPath(dart);
        final hits = result.findings.where(
          (finding) => finding.ruleId == 'FG-ENV-029',
        );
        expect(hits.map((finding) => finding.line), [2]);
      } finally {
        root.deleteSync(recursive: true);
      }
    });
  });
}
