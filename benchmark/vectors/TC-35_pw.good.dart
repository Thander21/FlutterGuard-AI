// Golden passing vector for FG-LAY-035.
// Printing-layout Text bounded or outside Row children.
// The AST gate MUST NOT flag this file.
import 'package:printing/printing.dart' as pw;

pw.Widget invoiceColumn() {
  return pw.Column(children: [pw.Text('001 Widget')]);
}

pw.Widget boundRow() {
  return pw.Row(children: [pw.Expanded(child: pw.Text('2 x 10.00 = 20.00'))]);
}

pw.Widget opaqueRow() {
  return pw.Row(children: [pw.Container(child: pw.Text('TOTAL 20.00'))]);
}
