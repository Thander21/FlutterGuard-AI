// Golden failing vector for FG-LAY-035.
// Printing-layout Text sitting bare in a same-prefix Row.
// The AST gate MUST flag this file.
import 'package:printing/printing.dart' as pw;

pw.Widget invoiceRow() {
  return pw.Row(
    children: [
      pw.Expanded(child: pw.Text('001 Widget')),
      pw.Text('2 x 10.00 = 20.00'),
    ],
  );
}

pw.Widget paddedRow() {
  return pw.Row(
    children: [
      pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text('TOTAL 20.00'),
      ),
    ],
  );
}
