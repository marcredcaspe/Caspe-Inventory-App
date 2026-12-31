import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../core/clues.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../data/catalog_repo.dart';
import '../data/db.dart';
import '../data/error_log.dart';
import '../data/models.dart';
import '../state/app_state.dart';
import 'text_scale.dart';

/// Wide enough for the tablet layout, with the cart beside the products. Bigger text
/// needs a little more room, but an 8-inch tablet still fits at every size.
bool isWide(BuildContext context, double width) => width >= 600 + context.grow(240);

/// Loads data and loads it again whenever the app's data changes (after any write)
/// or when [deps] change. Keeps showing the last result while reloading.
class DataView<T> extends StatefulWidget {
  const DataView({super.key, required this.load, required this.builder, this.deps = const []});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;
  final List<Object?> deps;

  @override
  State<DataView<T>> createState() => _DataViewState<T>();
}

class _DataViewState<T> extends State<DataView<T>> {
  Future<T>? _future;
  int _version = -1;
  List<Object?> _deps = const [];
  T? _last;
  bool _hasLast = false;

  Future<T> _load() async {
    try {
      return await widget.load();
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = context.select<AppState, int>((s) => s.version);
    // A page nobody is looking at keeps its last data and catches up when it is shown.
    final shown = TickerMode.valuesOf(context).enabled;
    if (_future == null || (shown && (v != _version || !listEquals(_deps, widget.deps)))) {
      _version = v;
      _deps = List.of(widget.deps);
      _future = _load();
    }
    return FutureBuilder<T>(
      future: _future,
      builder: (ctx, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('This could not be loaded', style: TextStyle(fontWeight: FontWeight.w600, color: C.bad)),
              Text('${snap.error}', maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: C.text2)),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => setState(() => _future = _load()), child: const Text('Try again')),
            ]),
          );
        }
        if (snap.connectionState == ConnectionState.done) {
          _last = snap.data;
          _hasLast = true;
          return widget.builder(ctx, snap.data as T);
        }
        if (_hasLast) return widget.builder(ctx, _last as T);
        return const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
      },
    );
  }
}

/// A row that stays at the top while the list under it scrolls, such as column names.
class PinnedHeader extends SliverPersistentHeaderDelegate {
  PinnedHeader({required this.height, required this.child, this.color = C.canvas});

  final double height;
  final Color color;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  bool shouldRebuild(PinnedHeader oldDelegate) => true;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      SizedBox.expand(child: Material(color: color, elevation: overlapsContent ? 1 : 0, shadowColor: C.shadow, child: child));
}

/// A flat white panel with a 1 px border.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color = C.surface, this.accentTop = false});

  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final bool accentTop;

  @override
  Widget build(BuildContext context) {
    // A Material, not a coloured Container, so ListTile and InkWell rows inside
    // can paint their tap ripple on it.
    return Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: C.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(1), // room for the border
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (accentTop) Container(height: 4, color: C.wine900),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

class H1 extends StatelessWidget {
  const H1(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 26, height: 32 / 26, fontWeight: FontWeight.w600, color: C.wine900));
}

class H2 extends StatelessWidget {
  const H2(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 17, height: 24 / 17, fontWeight: FontWeight.w600, color: C.ink))),
          if (trailing != null) trailing!,
        ],
      );
}

/// The small label over a figure. Sentence case, never all capitals.
class Caps extends StatelessWidget {
  const Caps(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: labelStyle);
}

/// A big figure: label, value in mono, one line under it.
class Fig extends StatelessWidget {
  const Fig({super.key, required this.label, required this.value, this.sub, this.icon, this.highlight = false, this.valueColor, this.size = 28});

  final String label;
  final String value;
  final String? sub;
  final IconData? icon;
  final bool highlight;
  final Color? valueColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      color: highlight ? C.blush : Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (icon != null) ...[Icon(icon, size: 18, color: C.wine900), const SizedBox(width: 6)],
            Flexible(child: Caps(label)),
          ]),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: monoStyle(size: size, weight: FontWeight.w600, color: valueColor ?? C.wine900)),
          ),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub!, style: TextStyle(fontSize: 13, height: 18 / 13, color: highlight ? C.ink : C.text2)),
          ],
        ],
      ),
    );
  }
}

enum ChipKind { ok, warn, bad, info, quiet, accent }

/// Status is always an icon plus words, never colour alone.
class StatusChip extends StatelessWidget {
  const StatusChip(this.text, {super.key, this.kind = ChipKind.quiet, this.icon, this.lines = 1});

  final String text;
  final ChipKind kind;
  final IconData? icon;
  final int lines;

  @override
  Widget build(BuildContext context) {
    late Color bg, fg;
    late IconData ic;
    switch (kind) {
      case ChipKind.ok:
        bg = C.okBg;
        fg = C.ok;
        ic = Icons.check;
        break;
      case ChipKind.warn:
        bg = C.warnBg;
        fg = C.warn;
        ic = Icons.warning_amber_rounded;
        break;
      case ChipKind.bad:
        bg = C.badBg;
        fg = C.bad;
        ic = Icons.error_outline;
        break;
      case ChipKind.info:
        bg = C.infoBg;
        fg = C.info;
        ic = Icons.info_outline;
        break;
      case ChipKind.accent:
        bg = C.blush;
        fg = C.wine900;
        ic = Icons.bolt;
        break;
      case ChipKind.quiet:
        bg = C.canvas;
        fg = C.text2;
        ic = Icons.circle_outlined;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon ?? ic, size: 14, color: fg),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg), maxLines: lines, overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

/// Marks a product or sale whose cost is not recorded. Staff pages only: the Sell page
/// and receipts are seen by customers.
const noCostChip = StatusChip('No cost', kind: ChipKind.warn, icon: Icons.hourglass_empty);

/// Stock as plain words: "5 sacks + 10 kg", "2 boxes + 3 pieces" or "nothing".
String stockText(Product p) {
  if (p.stockUnits == 0 && p.stockGrams == 0) return 'nothing';
  if (p.stockUnits < 0) return '${p.isSack ? packCount('sack', -p.stockUnits) : p.packWords(-p.stockUnits)} reserved';
  if (!p.isSack) return p.packWords(p.stockUnits);
  return [if (p.stockUnits != 0) packCount('sack', p.stockUnits), if (p.stockGrams != 0) kg(p.stockGrams)].join(' + ');
}

/// Stock in words, such as "18 sacks + 22.5 kg open" or "Only 3 sacks left".
/// [compact] is the one-line version for the small cards in Sell: "3 sacks + 7 kg".
Widget stockStatus(Product p, {bool compact = false}) {
  String units(int n) => p.isSack ? packCount('sack', n) : p.packWords(n, short: compact && p.hasPacks);
  final open = p.isSack && p.stockGrams > 0 ? ' + ${kg(p.stockGrams)}${compact ? '' : ' open'}' : '';
  // Sold before it arrived, so it is owed to a customer.
  if (p.stockUnits < 0) return StatusChip('Reserved: ${units(-p.stockUnits)}$open', kind: ChipKind.warn);
  if (p.stockUnits == 0 && p.stockGrams <= 0) return const StatusChip('Out of stock', kind: ChipKind.bad);
  if (p.stockUnits <= 0) {
    return StatusChip('No sacks left$open', kind: ChipKind.bad);
  }
  if (p.isLow) {
    return StatusChip('${compact ? '' : 'Low: '}${units(p.stockUnits)}$open', kind: ChipKind.warn, lines: compact ? 1 : 2);
  }
  return Text('${units(p.stockUnits)}$open',
      maxLines: compact ? 1 : null, overflow: compact ? TextOverflow.ellipsis : null, style: const TextStyle(fontSize: 14, color: C.text2));
}

/// The one sticker: a pig, drawn in the palette with a white sticker edge.
class PigSticker extends StatelessWidget {
  const PigSticker({super.key, this.size = 64});
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(size: Size.square(size), painter: _PigPainter()));
}

class _PigPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    final center = Offset(50 * s, 54 * s);
    final shadow = Paint()
      ..color = C.shadow
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawCircle(center.translate(0, 3 * s), 40 * s, shadow);
    final white = Paint()..color = Colors.white;
    final face = Paint()..color = C.blush;
    final pink = Paint()..color = C.rose400;
    final dark = Paint()..color = C.wine900;
    // Ears with white edge
    final leftEar = Path()
      ..moveTo(18 * s, 34 * s)
      ..lineTo(24 * s, 8 * s)
      ..lineTo(42 * s, 22 * s)
      ..close();
    final rightEar = Path()
      ..moveTo(82 * s, 34 * s)
      ..lineTo(76 * s, 8 * s)
      ..lineTo(58 * s, 22 * s)
      ..close();
    final edge = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7 * s
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(leftEar, edge);
    canvas.drawPath(rightEar, edge);
    canvas.drawCircle(center, 38 * s, white);
    canvas.drawPath(leftEar, pink);
    canvas.drawPath(rightEar, pink);
    canvas.drawCircle(center, 34 * s, face);
    // Eyes
    canvas.drawCircle(Offset(37 * s, 46 * s), 4 * s, dark);
    canvas.drawCircle(Offset(63 * s, 46 * s), 4 * s, dark);
    // Snout
    final snout = Rect.fromCenter(center: Offset(50 * s, 64 * s), width: 30 * s, height: 20 * s);
    canvas.drawOval(snout, pink);
    canvas.drawOval(Rect.fromCenter(center: Offset(44 * s, 64 * s), width: 5 * s, height: 8 * s), dark);
    canvas.drawOval(Rect.fromCenter(center: Offset(56 * s, 64 * s), width: 5 * s, height: 8 * s), dark);
    // Cheeks
    final cheek = Paint()..color = const Color(0x59E07A94);
    canvas.drawCircle(Offset(28 * s, 60 * s), 5 * s, cheek);
    canvas.drawCircle(Offset(72 * s, 60 * s), 5 * s, cheek);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A short note at the top that goes away by itself: 2 seconds, or 5 when it has
/// an Undo button. With [error] it is a pop-up that stays until it is closed.
void toast(BuildContext context, String message, {bool error = false, VoidCallback? undo}) {
  if (error) {
    showProblem(context, message);
    return;
  }
  _closeBanner();
  final entry = OverlayEntry(
    builder: (ctx) => Positioned(
      top: MediaQuery.paddingOf(ctx).top + 12,
      left: 16,
      right: 16,
      child: Align(alignment: Alignment.topCenter, child: _Banner(message: message, undo: undo)),
    ),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
  _banner = entry;
  _bannerTimer = Timer(Duration(seconds: undo == null ? 2 : 5), _closeBanner);
}

OverlayEntry? _banner;
Timer? _bannerTimer;

void _closeBanner() {
  _bannerTimer?.cancel();
  _bannerTimer = null;
  _banner?.remove();
  _banner?.dispose();
  _banner = null;
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message, this.undo});
  final String message;
  final VoidCallback? undo;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Material(
          color: C.okBg,
          elevation: 6,
          shadowColor: C.shadow,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: C.ok)),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(560)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.check_circle, color: C.ok),
                const SizedBox(width: 12),
                Flexible(child: Text(message, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink))),
                if (undo != null) ...[
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: () {
                      _closeBanner();
                      undo!();
                    },
                    child: const Text('Undo'),
                  ),
                ],
              ]),
            ),
          ),
        ),
      );
}

/// Something went wrong. Shows the whole message and stays until X is tapped.
Future<void> showProblem(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        scrollable: true,
        titlePadding: const EdgeInsets.fromLTRB(24, 16, 12, 0),
        title: Row(children: [
          const Icon(Icons.error_outline, color: C.bad),
          const SizedBox(width: 12),
          const Expanded(child: Text('Please check this', style: TextStyle(color: C.bad, fontWeight: FontWeight.w600))),
          IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close), tooltip: 'Close'),
        ]),
        content: Text(message, style: const TextStyle(fontSize: 16, height: 1.4)),
      ),
    ),
  );
}

Future<bool> confirm(BuildContext context, {required String title, required String body, String yes = 'Yes', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: C.bad) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(yes),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// The id saved with every sale and stock change. The app has no sign-in, so
/// this is the store's one built-in user, created at setup.
String? storeUserId(BuildContext context) => context.read<AppState>().user?.id;

/// Saves bytes to a file the user picks (Downloads, Drive, and so on).
/// Returns true when the file was saved.
Future<bool> saveFile(BuildContext context, Uint8List bytes, String fileName) async {
  try {
    final path = await FilePicker.platform.saveFile(dialogTitle: 'Save $fileName', fileName: fileName, bytes: bytes);
    // On Windows the picker only returns where to save; write the file ourselves.
    if (path != null && !Platform.isAndroid && !Platform.isIOS) {
      await File(path).writeAsBytes(bytes, flush: true);
    }
    if (!context.mounted) return path != null;
    if (path != null) toast(context, '$fileName saved successfully');
    return path != null;
  } catch (e) {
    if (context.mounted) toast(context, 'Could not save the file: $e', error: true);
    return false;
  }
}

const _files = MethodChannel('caspe/files');

/// Saves the whole database to a place the user picks. The file is copied a piece
/// at a time, so it works however big the data gets. Returns true when saved.
Future<bool> saveBackup(BuildContext context, AppDb db, String fileName) async {
  final temp = File(path.join((await getTemporaryDirectory()).path, fileName));
  try {
    bool saved;
    if (Platform.isAndroid) {
      await db.copyTo(temp.path);
      saved = await _files.invokeMethod<bool>('save', {'path': temp.path, 'name': fileName}) ?? false;
    } else {
      final to = await FilePicker.platform.saveFile(dialogTitle: 'Save $fileName', fileName: fileName);
      saved = to != null;
      if (to != null) await db.copyTo(to);
    }
    if (saved && context.mounted) toast(context, '$fileName saved successfully');
    return saved;
  } catch (e, stack) {
    ErrorLog.add(e, stack);
    if (context.mounted) toast(context, 'The backup was not saved: $e', error: true);
    return false;
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}

/// How full an open sack should look, as a bar and in words.
class SackLevel extends StatelessWidget {
  const SackLevel({super.key, required this.product, this.width = 120});
  final Product product;
  final double width;

  @override
  Widget build(BuildContext context) {
    final sack = product.sackWeightG ?? 0;
    final f = sack <= 0 ? 0.0 : (product.stockGrams / sack).clamp(0.0, 1.0);
    final below = product.stockGrams < 0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      ExcludeSemantics(
        child: Container(
          width: width,
          height: 12,
          decoration: BoxDecoration(color: below ? C.badBg : C.borderSubtle, borderRadius: BorderRadius.circular(3)),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(widthFactor: f, heightFactor: 1, child: Container(color: C.rose500)),
        ),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text('${kg(product.stockGrams)}, ${levelWords(product.stockGrams, sack)}',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: below ? C.bad : C.ink)),
      ),
    ]);
  }
}

/// Search plus category, animal and brand filters. All filters combine.
class FilterBar extends StatefulWidget {
  const FilterBar({super.key, required this.filter, required this.onChanged, required this.categories, required this.brands, required this.noBrandCount, this.noCostCount = 0, this.lowCount, this.outCount, this.compact = false});

  final ProductFilter filter;
  final ValueChanged<ProductFilter> onChanged;
  final List<Category> categories;
  final List<Brand> brands;
  final int noBrandCount;

  /// Shows a "No cost yet" filter when above zero.
  final int noCostCount;

  /// Show the "Low stock" and "No stock" filters when given.
  final int? lowCount;
  final int? outCount;

  /// Only the search box, with the other filters behind a button. For small screens.
  final bool compact;

  @override
  State<FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends State<FilterBar> {
  late final TextEditingController _search = TextEditingController(text: widget.filter.search);
  Timer? _typing;

  /// Waits for a short pause in typing, so each letter does not run its own search.
  void _onSearch(String t) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 220), () {
      if (mounted) widget.onChanged(widget.filter.copyWith(search: t));
    });
  }

  @override
  void didUpdateWidget(FilterBar old) {
    super.didUpdateWidget(old);
    // Cleared from outside, such as "Clear" on the pinned row.
    if (widget.filter.search.isEmpty && old.filter.search.isNotEmpty && _search.text.isNotEmpty) {
      _typing?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.filter.search.isEmpty) _search.clear();
      });
    }
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Widget _drop({required String label, required String? value, required List<DropdownMenuItem<String?>> items, required ValueChanged<String?> onSelect}) {
    // A value that is no longer in the list (a hidden brand) falls back to "All".
    final known = items.any((i) => i.value == value);
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: 150, maxWidth: context.grow(240)),
      child: DropdownButtonFormField<String?>(
        key: ValueKey('$label-$value'),
        initialValue: known ? value : null,
        isExpanded: true,
        decoration: deco(label),
        items: items,
        onChanged: onSelect,
      ),
    );
  }

  Widget _searchBox() => TextField(
        controller: _search,
        decoration: deco('Search name, code or brand', prefix: const Icon(Icons.search)),
        textInputAction: TextInputAction.search,
        onChanged: _onSearch,
      );

  void _clear() {
    _typing?.cancel();
    _search.clear();
    widget.onChanged(ProductFilter(includeHidden: widget.filter.includeHidden));
  }

  /// The filters on their own sheet, for small screens. They work at once.
  Future<void> _openFilters() => showFormSheet<void>(
        context,
        StatefulBuilder(
          builder: (ctx, setLocal) {
            void pick(ProductFilter f) {
              widget.onChanged(f);
              setLocal(() {});
              // The bar gets the new filter on the next frame; draw the sheet again after it.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted) setLocal(() {});
              });
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const Expanded(child: H2('Show only')),
                  if (!widget.filter.isEmpty)
                    TextButton(
                        onPressed: () {
                          _clear();
                          Navigator.pop(ctx);
                        },
                        child: const Text('Clear')),
                  FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
                ]),
                const SizedBox(height: 16),
                for (final w in _filters(pick)) Padding(padding: const EdgeInsets.only(bottom: 12), child: w),
              ]),
            );
          },
        ),
      );

  List<Widget> _filters(ValueChanged<ProductFilter> pick) {
    final f = widget.filter;
    return [
      _drop(
        label: 'Category',
        value: f.categoryId,
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('All categories')),
          for (final c in widget.categories) DropdownMenuItem<String?>(value: c.id, child: Text('${c.name} (${c.productCount})', overflow: TextOverflow.ellipsis)),
        ],
        onSelect: (v) => pick(v == null ? widget.filter.copyWith(clearCategory: true) : widget.filter.copyWith(categoryId: v)),
      ),
      _drop(
        label: 'Animal',
        value: f.animal,
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('All animals')),
          for (final a in animals) DropdownMenuItem<String?>(value: a, child: Text(animalLabel(a))),
        ],
        onSelect: (v) => pick(v == null ? widget.filter.copyWith(clearAnimal: true) : widget.filter.copyWith(animal: v)),
      ),
      _drop(
        label: 'Brand',
        value: f.brandId,
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('All brands')),
          for (final b in widget.brands) DropdownMenuItem<String?>(value: b.id, child: Text('${b.name} (${b.productCount})', overflow: TextOverflow.ellipsis)),
          DropdownMenuItem<String?>(value: noBrand, child: Text('No brand (${widget.noBrandCount})')),
        ],
        onSelect: (v) => pick(v == null ? widget.filter.copyWith(clearBrand: true) : widget.filter.copyWith(brandId: v)),
      ),
    ];
  }

  List<Widget> _chips() {
    final f = widget.filter;
    return [
      if (widget.lowCount != null)
        FilterChip(
          label: Text('Low stock (${widget.lowCount})'),
          selected: f.low,
          selectedColor: C.blush,
          onSelected: (v) => widget.onChanged(widget.filter.copyWith(low: v)),
        ),
      if (widget.outCount != null)
        FilterChip(
          label: Text('No stock (${widget.outCount})'),
          selected: f.out,
          selectedColor: C.blush,
          onSelected: (v) => widget.onChanged(widget.filter.copyWith(out: v)),
        ),
      if (widget.noCostCount > 0 || f.noCost)
        FilterChip(
          label: Text('No cost yet (${widget.noCostCount})'),
          selected: f.noCost,
          selectedColor: C.blush,
          onSelected: (v) => widget.onChanged(widget.filter.copyWith(noCost: v)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    if (widget.compact) {
      final on = f.categoryId != null || f.brandId != null || f.animal != null;
      final chips = _chips();
      final bar = Row(children: [
        Expanded(child: _searchBox()),
        const SizedBox(width: 8),
        if (on)
          FilledButton.icon(onPressed: _openFilters, icon: const Icon(Icons.filter_alt), label: const Text('Filters on'))
        else
          OutlinedButton.icon(onPressed: _openFilters, icon: const Icon(Icons.filter_alt_outlined), label: const Text('Filter')),
      ]);
      if (chips.isEmpty) return bar;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bar, const SizedBox(height: 8), Wrap(spacing: 8, runSpacing: 8, children: chips)]);
    }
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(constraints: BoxConstraints(minWidth: 220, maxWidth: context.grow(320)), child: _searchBox()),
        ..._filters(widget.onChanged),
        ..._chips(),
        if (!f.isEmpty) ...[
          const StatusChip('Filters on', kind: ChipKind.accent, icon: Icons.filter_alt),
          TextButton.icon(onPressed: _clear, icon: const Icon(Icons.close), label: const Text('Clear')),
        ],
      ],
    );
  }
}

/// Loads categories, brands and the no-brand count for a [FilterBar].
class FilterData {
  FilterData(this.categories, this.brands, this.noBrandCount, this.noCostCount, this.low, this.out);
  final List<Category> categories;
  final List<Brand> brands;
  final int noBrandCount;
  final int noCostCount;
  final int low;
  final int out;

  static Future<FilterData> load(AppState s) async {
    final (low, out) = await s.catalog.countLowOut();
    return FilterData(await s.catalog.categories(), await s.catalog.brands(), await s.catalog.countNoBrand(), await s.catalog.countNoCost(), low, out);
  }
}

/// Says what is missing, and offers the way to fix it when there is one.
Widget emptyState(String text, {IconData icon = Icons.inbox_outlined, String? action, VoidCallback? onAction}) => Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 40, color: C.text3),
        const SizedBox(height: 8),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(color: C.text2, fontSize: 15)),
        if (action != null) ...[
          const SizedBox(height: 16),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ]),
    );

/// A bottom sheet that stays above the keyboard, so its button is always in reach.
Future<R?> showFormSheet<R>(BuildContext context, Widget child) => showModalBottomSheet<R>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(maxWidth: context.grow(640)),
      builder: (ctx) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom), child: child),
    );
