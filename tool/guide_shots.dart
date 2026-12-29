// Takes the screenshots for the cashier guide. Run guide_shots.cmd: it opens the real
// app with made-up products in a temporary folder, walks through it, saves each screen
// in guide_screens, and closes. The app's own data is never opened.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/main.dart' show CaspeApp;
import 'package:caspe_inventory/state/app_state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _outPath = String.fromEnvironment('OUT', defaultValue: 'guide_screens');
final _boundary = GlobalKey();
final _out = Directory(_outPath);
var _pointer = 900;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _out.createSync(recursive: true);
  final notes = File('${_out.path}/result.txt');
  try {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final work = Directory.systemTemp.createTempSync('caspe_guide');
    final s = AppState(await AppDb.openFile('${work.path}/guide.db'));
    await s.load();
    await _fill(s, work);
    runApp(RepaintBoundary(key: _boundary, child: ChangeNotifierProvider<AppState>.value(value: s, child: const CaspeApp())));
    await _wait(2500);
    await _walk(s);
    notes.writeAsStringSync('ok');
    exit(0);
  } catch (e, stack) {
    try {
      await _shot('problem_here');
    } catch (_) {}
    notes.writeAsStringSync('$e\n$stack');
    exit(1);
  }
}

Future<void> _fill(AppState s, Directory work) async {
  await s.settingsRepo.firstSetup(storeName: 'Caspe Feeds', deviceCode: 'T1');
  final qr = File('${work.path}/qr.png')..writeAsBytesSync(await _sampleQr());
  await s.settingsRepo.setMany({K.gcashQrPath: qr.path, K.gcashName: 'CASPE FEEDS'});
  await s.changed();
  final cats = await s.catalog.categories();
  final feeds = cats.firstWhere((c) => c.soldBy == 'sack').id, pieces = cats.firstWhere((c) => c.soldBy == 'piece').id;
  Future<void> sack(String code, String name, int cost, int price, int kilo, int sacks, int grams) => s.catalog.saveProduct(
      ProductInput(
          code: code, name: name, categoryId: feeds, unit: 'sack', sackWeightG: 50000, costC: cost, priceC: price,
          soldByKilo: true, kiloPriceC: kilo, reorderLevel: 2, initialUnits: sacks, initialGrams: grams),
      userId: s.user!.id);
  await sack('F1', 'Broiler Starter', 168000, 182000, 4200, 8, 0);
  await sack('F2', 'Hog Grower', 160000, 175000, 4000, 5, 10000);
  await sack('F3', 'Hog Starter', 172000, 188000, 4300, 7, 0);
  await sack('F4', 'Layer Mash', 155000, 169000, 3900, 6, 22000);
  await s.catalog.saveProduct(
      ProductInput(
          code: 'M1', name: 'Vitamins', categoryId: pieces, unit: 'piece', costC: 500, priceC: 700, soldByKilo: false, reorderLevel: 0,
          initialUnits: 243, stripSize: 10, boxSize: 100, packCostC: 50000, stripPriceC: 6500, boxPriceC: 60000),
      userId: s.user!.id);
  await s.changed();
}

Future<void> _walk(AppState s) async {
  await _shot('01_home');
  await _tap('Sell');
  await _shot('02_sell');
  await _tap('Hog Grower');
  await _shot('03_whole_sack');
  await _tap('By the kilo');
  await _type('Kilos', '2.5');
  await _shot('04_by_the_kilo');
  await _tap('Add ₱100.00 to the cart');
  await _shot('05_cart');
  await _tap('Charge ₱100.00');
  await _type('Cash received', '500');
  await _shot('06_cash');
  await _tap('GCash');
  await _type('GCash reference number', '1234567890123');
  await _shot('07_gcash');
  await _tap('Cash');
  await _tap('Complete sale of ₱100.00', wait: 900);
  await _shot('08_sale_complete');
  await _wait(2500);
  await _tap('New sale');

  // More kilos than are open: the app asks for a new sack, then finishes the sale line.
  await _tap('Layer Mash');
  await _tap('By the kilo');
  await _type('Kilos', '30');
  await _tap('Add ₱1,170.00 to the cart');
  await _shot('16_open_a_sack_first');
  await _tap('Open a new sack');
  await _tap('Open the sack');
  final layer = s.cart.single;
  if (layer.qty != 30000 || layer.product.stockGrams != 72000) throw StateError('The new sack did not reach the sale.');
  await _shot('17_after_the_new_sack');
  s.clearCart();
  await _wait(500);

  s.goTab('inventory');
  await _wait(900);
  await _tap('Hog Grower');
  await _shot('09_product');
  await _tap('Open a new sack');
  await _shot('10_open_a_sack');
  await _home();

  s.goTab('sales');
  await _wait(900);
  await _shot('11_sales');
  await _tap('T1-000001');
  await _shot('12_receipt');
  await _tap('Fix this sale');
  await _shot('13_fix');
  await _home();

  s.goTab('sell');
  await _wait(900);
  await _tap('Vitamins');
  await _shot('14_box_strip_piece');
  await _tap('Add ₱7.00 to the cart');
  await _tap('Charge ₱7.00');
  await _type('Cash received', '5');
  await _tap('Complete sale of ₱7.00');
  await _shot('15_red_message');
}

// ---------------- Finding, tapping and typing ----------------

/// The last match is the one on top.
Element? _find(bool Function(Widget w) test, [Element? from]) {
  Element? hit;
  void visit(Element e) {
    if (test(e.widget)) hit = e;
    e.debugVisitOnstageChildren(visit);
  }

  visit(from ?? WidgetsBinding.instance.rootElement!);
  return hit;
}

Rect _rect(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _tap(String label, {int wait = 900}) async {
  final e = _find((w) => w is Text && w.data == label);
  if (e == null) throw StateError('Could not find "$label" on the screen.');
  final at = _rect(e).center;
  final id = _pointer++;
  GestureBinding.instance.handlePointerEvent(PointerDownEvent(pointer: id, position: at));
  await _wait(60);
  GestureBinding.instance.handlePointerEvent(PointerUpEvent(pointer: id, position: at));
  await _wait(wait);
}

Future<void> _type(String label, String text) async {
  final field = _find((w) => w is TextField && w.decoration?.labelText == label);
  if (field == null) throw StateError('Could not find the box "$label" on the screen.');
  final edit = _find((w) => w is EditableText, field)! as StatefulElement;
  (edit.state as EditableTextState).userUpdateTextEditingValue(
      TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)), SelectionChangedCause.keyboard);
  await _wait(500);
}

Future<void> _home() async {
  final nav = _find((w) => w is Navigator)! as StatefulElement;
  (nav.state as NavigatorState).popUntil((r) => r.isFirst);
  await _wait(700);
}

// ---------------- Saving ----------------

/// Saves the screen as a picture, and where every word and box is, for the red circles.
Future<void> _shot(String name) async {
  await _wait(250);
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 2);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File('${_out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  final places = <Map<String, Object>>[];
  void visit(Element e) {
    final w = e.widget;
    final words = w is Text ? w.data : (w is TextField ? 'box: ${w.decoration?.labelText}' : null);
    if (words != null && e.renderObject is RenderBox) {
      final r = _rect(e);
      places.add({'words': words, 'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height});
    }
    e.debugVisitOnstageChildren(visit);
  }

  visit(WidgetsBinding.instance.rootElement!);
  File('${_out.path}/$name.json').writeAsStringSync(jsonEncode(places));
}

/// A picture that looks like a QR code and leads nowhere.
Future<List<int>> _sampleQr() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
  final black = Paint()..color = Colors.black;
  for (var y = 0; y < 21; y++) {
    for (var x = 0; x < 21; x++) {
      if ((x * 7 + y * 13 + x * y) % 5 < 2) canvas.drawRect(Rect.fromLTWH(20 + x * 12, 20 + y * 12, 12, 12), black);
    }
  }
  final image = await recorder.endRecording().toImage(292, 292);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}
