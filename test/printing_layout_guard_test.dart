import 'dart:io';

import 'package:flutterguard_ai/flutterguard_ai.dart';
import 'package:test/test.dart';

void main() {
  group('FG-LAY-035 printing layout guard', () {
    test('flags same-prefix Text in Row in the golden bad vector', () {
      final violations = analyzePrintingLayoutFile(
        'benchmark/vectors/TC-35_pw.bad.dart',
      );
      expect(violations.map((v) => v.line), [10, 20]);
      expect(violations.first.message, contains('pw.Text()'));
      expect(violations.first.message, contains('pw.Row()'));
      expect(violations.first.message, contains('pw.Expanded'));
      expect(violations.last.message, contains('through pw.Padding'));
    });

    test('spares the golden good vector (zero false positives)', () {
      final violations = analyzePrintingLayoutFile(
        'benchmark/vectors/TC-35_pw.good.dart',
      );
      expect(violations, isEmpty);
    });

    test('leaves bare and mixed-prefix pairs to FG-LAY-004', () {
      final root = Directory.systemTemp.createTempSync('pw_test.');
      try {
        final path = '${root.path}/pairs.dart';
        File(path).writeAsStringSync('''
Object build() {
  final bare = Row(children: [Text('v')]);
  final mixed = a.Row(children: [b.Text('v')]);
  return [bare, mixed];
}
''');
        expect(analyzePrintingLayoutFile(path), isEmpty);
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('flags any shared prefix and ignores arguments', () {
      final root = Directory.systemTemp.createTempSync('pw_test.');
      try {
        final path = '${root.path}/prefix.dart';
        File(path).writeAsStringSync('''
Object build() {
  final alt = pdf.Row(children: [pdf.Text('v', maxLines: 1)]);
  return alt;
}
''');
        final violations = analyzePrintingLayoutFile(path);
        expect(violations.map((v) => v.line), [2]);
        expect(violations.single.message, contains('pdf.Text()'));
      } finally {
        root.deleteSync(recursive: true);
      }
    });

    test('reports warning severity through the registry', () {
      final result = checkPath('benchmark/vectors/TC-35_pw.bad.dart');
      final hits = result.findings.where(
        (finding) => finding.ruleId == 'FG-LAY-035',
      );
      expect(hits.map((finding) => finding.line), [10, 20]);
      expect(hits.map((finding) => finding.severity), everyElement('warning'));
    });
  });
}
