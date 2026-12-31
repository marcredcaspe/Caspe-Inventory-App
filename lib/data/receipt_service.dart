import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/format.dart';
import 'models.dart';
import 'printer.dart';
import 'settings_repo.dart';

enum RAlign { left, center, right }

/// One printed line of a receipt.
class RLine {
  RLine(this.text, {this.align = RAlign.left, this.bold = false, this.big = false});
  final String text;
  final RAlign align;
  final bool bold;
  final bool big;
}

String _qtyText(SaleItem i) {
  if (i.pack != null) return packCount(i.pack!, i.soldQty);
  switch (i.unit) {
    case 'kilo':
      return kg(i.qty);
    case 'sack':
      return i.qty == 1 ? '1 sack' : '${i.qty} sacks';
    default:
      return 'x${i.qty}';
  }
}

String _unitPrice(SaleItem i) {
  if (i.pack != null) return '@${money(i.unitPriceC)}/${i.pack}';
  switch (i.unit) {
    case 'kilo':
      return '@${money(i.unitPriceC)}/kg';
    case 'sack':
      return '@${money(i.unitPriceC)}/sack';
    default:
      return '@${money(i.unitPriceC)}';
  }
}

/// Builds and prints receipts. The same lines feed the thermal printer and the PDF.
class ReceiptService {
  /// Left text and right text on one line of [width] characters.
  static String pair(String left, String right, int width) {
    final space = width - right.length;
    if (space <= 1) return '$left\n${right.padLeft(width)}';
    final l = left.length > space - 1 ? left.substring(0, space - 1) : left;
    return l.padRight(space) + right;
  }

  static List<RLine> build({required Sale sale, required List<SaleItem> items, required Map<String, String> settings, int width = 32, bool reprint = false}) {
    final out = <RLine>[];
    final rule = '-' * width;
    final store = settings[K.storeName] ?? '';
    out.add(RLine(store.isEmpty ? 'Store' : store, align: RAlign.center, bold: true, big: true));
    final address = settings[K.storeAddress] ?? '';
    if (address.isNotEmpty) out.add(RLine(address, align: RAlign.center));
    final phone = settings[K.storePhone] ?? '';
    if (phone.isNotEmpty) out.add(RLine(phone, align: RAlign.center));
    out.add(RLine('ACKNOWLEDGMENT RECEIPT', align: RAlign.center, bold: true));
    out.add(RLine(rule));
    out.add(RLine(pair('No. ${sale.receiptNo}', timeLabel(sale.createdAt), width)));
    out.add(RLine(sale.dayNo == null ? dateLabel(sale.createdAt) : pair(dateLabel(sale.createdAt), '#${sale.dayNo}', width)));
    if ((sale.customer ?? '').isNotEmpty) out.add(RLine('For ${sale.customer}'));
    if (reprint) out.add(RLine('REPRINT', align: RAlign.center, bold: true));
    if (sale.isVoided) out.add(RLine('*** VOIDED: ${sale.voidReason ?? ''} ***', align: RAlign.center, bold: true));
    if (sale.edited) out.add(RLine('(Corrected)', align: RAlign.center));
    out.add(RLine(rule));
    for (final i in items) {
      out.add(RLine(i.productName, bold: true));
      out.add(RLine(pair('  ${_qtyText(i)} ${_unitPrice(i)}', money(i.totalC), width)));
      if (i.discountC > 0) {
        out.add(RLine('  Was ${money(i.listPriceC ?? 0)}, saved ${money(i.discountC)}'));
      }
    }
    out.add(RLine(rule));
    out.add(RLine(pair('TOTAL', 'P${money(sale.totalC)}', width), bold: true, big: false));
    if (sale.discountC > 0) out.add(RLine(pair('You saved', money(sale.discountC), width)));
    out.add(RLine(pair('Paid by', paymentLabel(sale.paymentMethod), width)));
    if (sale.paymentMethod == 'cash' && sale.tenderedC != null) {
      out.add(RLine(pair('Cash', money(sale.tenderedC!), width)));
      out.add(RLine(pair('Change', money(sale.changeC ?? 0), width)));
    }
    if ((sale.paymentRef ?? '').isNotEmpty) out.add(RLine(pair('Ref', sale.paymentRef!, width)));
    out.add(RLine(rule));
    final footer = settings[K.receiptFooter] ?? '';
    if (footer.isNotEmpty) out.add(RLine(footer, align: RAlign.center));
    out.add(RLine('This is not an official receipt.', align: RAlign.center));
    return out;
  }

  // ---------------- ESC/POS ----------------

  /// Raw ESC/POS bytes. Characters outside plain ASCII are replaced, since most
  /// thermal printers cannot print them (the peso sign is printed as P).
  static List<int> escpos(List<RLine> lines) {
    final b = <int>[];
    b.addAll([0x1B, 0x40]); // initialise
    for (final l in lines) {
      b.addAll([0x1B, 0x61, l.align == RAlign.center ? 1 : (l.align == RAlign.right ? 2 : 0)]);
      b.addAll([0x1B, 0x45, l.bold ? 1 : 0]);
      b.addAll([0x1D, 0x21, l.big ? 0x11 : 0x00]);
      final text = l.text.replaceAll('₱', 'P').replaceAll('→', '->').replaceAll('−', '-');
      for (final unit in text.codeUnits) {
        if (unit == 10) {
          b.add(0x0A);
        } else {
          b.add(unit >= 32 && unit < 127 ? unit : 0x3F);
        }
      }
      b.add(0x0A);
    }
    b.addAll([0x1D, 0x21, 0x00, 0x1B, 0x45, 0x00, 0x1B, 0x61, 0x00]);
    b.addAll([0x1B, 0x64, 4]); // feed 4 lines
    b.addAll([0x1D, 0x56, 0x42, 0x00]); // cut (ignored by printers without a cutter)
    return b;
  }

  // ---------------- PDF ----------------

  static Future<Uint8List> pdf(List<RLine> lines, {String title = 'Receipt'}) async {
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexMono-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexMono-SemiBold.ttf'));
    final doc = pw.Document(title: title);
    const mm = PdfPageFormat.mm;
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80.applyMargin(left: 4 * mm, top: 6 * mm, right: 4 * mm, bottom: 6 * mm),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          for (final l in lines)
            pw.Text(
              l.text,
              textAlign: l.align == RAlign.center ? pw.TextAlign.center : (l.align == RAlign.right ? pw.TextAlign.right : pw.TextAlign.left),
              style: pw.TextStyle(font: l.bold ? bold : regular, fontSize: l.big ? 12 : 8.5),
            ),
        ],
      ),
    ));
    return doc.save();
  }

  // ---------------- Printing ----------------

  /// Sends bytes to the saved printer (Bluetooth or Wi-Fi). Returns a problem in plain words, or null.
  static Future<String?> printBytes(List<int> bytes, Map<String, String> settings) => Printer.send(bytes, settings);

  static int widthFor(Map<String, String> settings) => (settings[K.paperMm] ?? '58') == '80' ? 48 : 32;

  static List<int> testPage(Map<String, String> settings) {
    final w = widthFor(settings);
    return escpos([
      RLine(settings[K.storeName] ?? 'Caspe Inventory', align: RAlign.center, bold: true, big: true),
      RLine('Printer test', align: RAlign.center),
      RLine('-' * w),
      RLine(pair('Width', '$w characters', w)),
      RLine(pair('Price check', 'P1,234.50', w)),
      RLine(ascii.decode(List<int>.generate(w, (i) => 48 + (i % 10)))),
    ]);
  }
}
