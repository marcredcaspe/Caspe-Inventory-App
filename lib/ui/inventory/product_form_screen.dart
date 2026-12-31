import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'product_screen.dart';
import 'waiting_cost_screen.dart';
import '../text_scale.dart';

/// Add or edit a product. Category is required; brand is optional.
class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({super.key, this.product, this.replacing});

  /// The product to edit, or null for a new one.
  final Product? product;

  /// A product set up wrongly. The new one takes its place and its code.
  final Product? replacing;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  late final Product? p = widget.product;
  late final Product? _from = widget.product ?? widget.replacing;
  late final _code = TextEditingController(text: _from?.code ?? '');
  late final _name = TextEditingController(text: _from?.name ?? '');
  late final _weight = TextEditingController(text: p?.sackWeightG == null ? '50' : '${p!.sackWeightG! / 1000}');
  late final _cost = TextEditingController(text: p == null || p!.noCost ? '' : money(p!.packCostC ?? p!.costC).replaceAll(',', ''));
  late final _price = TextEditingController(text: p == null ? '' : money(p!.priceC).replaceAll(',', ''));
  late final _kilo = TextEditingController(text: p?.kiloPriceC == null ? '' : money(p!.kiloPriceC!).replaceAll(',', ''));
  late final _reorder = TextEditingController(text: (p?.reorderLevel ?? 0) == 0 ? '' : _plain(p!.reorderLevel / p!.bigSize));

  // Pieces in a box and the price of one, always shown together. For ml, the box is a bottle.
  late final _perBox = TextEditingController(text: '${p?.boxSize ?? ''}');
  late final _boxPrice = TextEditingController(text: p?.boxPriceC == null ? '' : money(p!.boxPriceC!).replaceAll(',', ''));
  final _stockBoxes = TextEditingController(text: '0');

  /// The cost typed is for a whole box or bottle, not for one piece.
  late bool _costIsBox = p == null || p!.noCost || p!.packCostC != null;

  bool get _isMl => _kind == 'ml';
  String get _small => _isMl ? 'ml' : 'piece';
  String get _smalls => _isMl ? 'ml' : 'pieces';
  String get _big => _isMl ? 'bottle' : 'box';
  int? get _boxSize => _unit == 'piece' ? _count(_perBox) : null;
  bool get _hasPacks => _boxSize != null;
  int get _bigSize => _boxSize ?? 1;

  /// How many pieces the typed cost is for.
  int get _costSize => _hasPacks && _costIsBox ? _bigSize : 1;

  /// Reorder alert in stock units. With boxes it is typed in boxes, and 1.5 boxes is fine.
  int get _reorderUnits => ((double.tryParse(_reorder.text.replaceAll(',', '')) ?? 0) * _bigSize).round();

  static int? _count(TextEditingController c) {
    final n = parseInt(c.text);
    return n == null || n <= 0 ? null : n;
  }

  /// 2.0 as "2", and 0.25 as "0.25".
  static String _plain(num n) => n.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');

  final _stock = TextEditingController(text: '0');
  final _openKg = TextEditingController(text: '0');
  final _newBrand = TextEditingController();
  late String? _categoryId = _from?.categoryId;
  late String? _brandId = _from?.brandId;
  late String? _animal = _from?.animal;
  /// How it is sold: sack, piece or ml. Medicine by the ml is a piece in the database.
  late String _kind = p != null ? (p!.isSack ? 'sack' : p!.smallUnit) : (widget.replacing?.isSack == true ? 'piece' : 'sack');
  String get _unit => _kind == 'sack' ? 'sack' : 'piece';

  /// Has sales or losses, so Sack or Piece is fixed. Null while checking.
  bool? _locked;

  /// Stock is typed for a new product, and again after changing Sack or Piece.
  bool get _asksStock => p == null || _unit != p!.unit;
  late bool _byKilo = p?.soldByKilo ?? true;
  late bool _active = p?.active ?? true;
  bool _busy = false;

  /// With sales, a sack cannot become a piece or the other way. Piece and ml can swap.
  bool _canPick(String kind) => p == null || _locked == false || (kind == 'sack') == p!.isSack;

  @override
  void initState() {
    super.initState();
    if (p != null) {
      context.read<AppState>().catalog.hasRecords(p!.id).then((v) {
        if (mounted) setState(() => _locked = v);
      });
    }
    if (_from == null) {
      context.read<AppState>().catalog.nextCode().then((c) {
        if (mounted && _code.text.isEmpty) setState(() => _code.text = c);
      });
    }
  }

  /// A blank cost, or 0, means it is not known yet.
  bool get _noCost => _cost.text.trim().isEmpty || parseMoney(_cost.text) == 0;

  ProductInput? _input() {
    if (_categoryId == null) {
      showProblem(context, 'Pick a category. Every product needs one.');
      return null;
    }
    final cost = _noCost ? 0 : parseMoney(_cost.text);
    final price = parseMoney(_price.text);
    if (cost == null || price == null) {
      showProblem(context, price == null ? 'Type the price.' : 'Type the cost as a number, or leave it blank if you do not know it yet.');
      return null;
    }
    // A box needs both its size and its price. A bottle may be sold by the ml only.
    if (_unit == 'piece') {
      final size = _perBox.text.trim(), boxPrice = _boxPrice.text.trim();
      if (size.isNotEmpty && _boxSize == null) {
        showProblem(context, 'Type how many $_smalls are in a $_big as a whole number.');
        return null;
      }
      if (boxPrice.isNotEmpty && parseMoney(boxPrice) == null) {
        showProblem(context, 'Type the price per $_big as a number.');
        return null;
      }
      if (size.isEmpty && boxPrice.isNotEmpty) {
        showProblem(context, 'You added a price per $_big. Add how many $_smalls are in a $_big too.');
        return null;
      }
      if (!_isMl && size.isNotEmpty && boxPrice.isEmpty) {
        showProblem(context, 'You added how many pieces are in a box. Add the price per box too, or clear both if it is never sold by the box.');
        return null;
      }
    }
    return ProductInput(
      id: p?.id,
      code: _code.text,
      name: _name.text,
      categoryId: _categoryId!,
      brandId: _brandId,
      animal: _animal,
      unit: _unit,
      sackWeightG: _unit == 'sack' ? parseKgToGrams(_weight.text) : null,
      costC: (cost / _costSize).round(),
      noCost: _noCost,
      priceC: price,
      soldByKilo: _unit == 'sack' && _byKilo,
      kiloPriceC: _unit == 'sack' && _byKilo ? parseMoney(_kilo.text) : null,
      reorderLevel: _reorderUnits,
      active: _active,
      initialUnits: _asksStock
          ? (parseInt(_stock.text) ?? 0) + (_hasPacks ? (_count(_stockBoxes) ?? 0) * _bigSize : 0)
          : 0,
      measure: _isMl ? 'ml' : 'piece',
      boxSize: _boxSize,
      packCostC: _hasPacks && !_noCost ? cost * _bigSize ~/ _costSize : null,
      boxPriceC: _boxSize == null ? null : parseMoney(_boxPrice.text),
      initialGrams: _asksStock && _unit == 'sack' ? (parseKgToGrams(_openKg.text) ?? 0) : 0,
    );
  }

  /// The pop-up for a name that is already in the app. True means save it anyway.
  Future<bool> _sameName(Product other) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('This product already exists'),
        content: Text('${other.name}${other.brandName == null ? '' : ' (${other.brandName})'} is already in the app. '
            'Its code is ${other.code}, with ${stockText(other)} in stock.${other.active ? '' : ' It is hidden from selling.'}\n\n'
            'To add a delivery, open it and tap Restock. ${p == null ? 'Add' : 'Use the name'} again only if it is a different product, such as another sack size.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(p == null ? 'Add it anyway' : 'Save anyway')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'open'), child: const Text('Open that product')),
        ],
      ),
    );
    if (!mounted) return false;
    if (choice == 'open') Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ProductScreen(productId: other.id)));
    return choice == 'save';
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final input = _input();
    if (input == null) return;
    final problem = input.problem();
    if (problem != null) {
      showProblem(context, problem);
      return;
    }
    final code = input.code;
    final clash = await s.catalog.productByCode(code);
    if (!mounted) return;
    if (clash != null && clash.id != _from?.id) {
      showProblem(context, 'Code $code is already used by ${clash.name}.');
      return;
    }
    final from = _from;
    final otherUnit = p != null && _unit != p!.unit;
    if ((otherUnit || widget.replacing != null) && s.openSales.any((x) => x.lines.any((l) => l.product.id == from!.id))) {
      showProblem(context, 'This product is in an open sale. Finish or clear that sale first.');
      return;
    }
    if (from == null || nameKey(from.name) != nameKey(input.name)) {
      final other = await s.catalog.sameName(input.name, exceptId: from?.id);
      if (!mounted) return;
      if (other != null && !await _sameName(other)) return;
      if (!mounted) return;
    }
    if (input.noCost && p != null && !p!.noCost) {
      final yes = await confirm(context,
          title: 'Save without a cost?',
          body: 'The cost of ${input.name.trim()} was ${peso(p!.packCostC ?? p!.costC)}. Without one, new sales are recorded but not counted as profit.',
          yes: 'Save without a cost');
      if (!yes || !mounted) return;
    }
    if (_kind == 'piece' && (p == null || otherUnit || _categoryId != p!.categoryId)) {
      final feed = (await s.catalog.categories(includeHidden: true)).any((c) => c.id == _categoryId && c.soldBy == 'sack');
      if (!mounted) return;
      if (feed) {
        final yes = await confirm(context,
            title: 'Sold by the piece?', body: 'Feeds are usually sold by the sack or kilo. Is Piece right for ${input.name.trim()}?', yes: 'Yes, by the piece');
        if (!yes || !mounted) return;
      }
    }
    setState(() {
      _busy = true;
    });
    try {
      if (_newBrand.text.trim().isNotEmpty) {
        final id = await s.catalog.brandByName(_newBrand.text);
        _brandId = id;
      }
      final toSave = _input() ?? input;
      final old = widget.replacing;
      final id =
          old == null ? await s.catalog.saveProduct(toSave, userId: s.user!.id) : await s.catalog.replaceProduct(old.id, toSave, userId: s.user!.id);
      await s.changed();
      if (!mounted) return;
      if (p != null && p!.noCost && !toSave.noCost) {
        await offerPastSales(context, [p!.id]);
        if (!mounted) return;
      }
      toast(context, 'Product ${old != null ? 'replaced' : (p == null ? 'added' : 'saved')} successfully');
      final nav = Navigator.of(context);
      nav.pop();
      // Under this form is the old product's page. Show the new one there instead.
      if (old != null) nav.pushReplacement(MaterialPageRoute(builder: (_) => ProductScreen(productId: id)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, 'Could not save. ${plainError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final typedCost = parseMoney(_cost.text) ?? 0;
    final cost = (typedCost / _costSize).round();
    final boxCost = _hasPacks ? (typedCost * _bigSize / _costSize).round() : 0;
    final boxPrice = parseMoney(_boxPrice.text);
    final price = parseMoney(_price.text) ?? 0;
    final weight = parseKgToGrams(_weight.text) ?? 0;
    final costKg = weight > 0 ? (cost * 1000 / weight).round() : 0;
    final kiloPrice = parseMoney(_kilo.text) ?? 0;
    final noCost = _noCost;
    final priceLow = _price.text.isNotEmpty && price < cost;
    Widget number(TextEditingController c, String label, {String? helper, String? error, bool decimal = false}) => Expanded(
          child: TextField(
            controller: c,
            keyboardType: TextInputType.numberWithOptions(decimal: decimal),
            style: mono,
            decoration: deco(label, helper: helper, error: error),
            onChanged: (_) => setState(() {}),
          ),
        );
    final kiloLow = _unit == 'sack' && _byKilo && _kilo.text.isNotEmpty && kiloPrice < costKg;

    return Scaffold(
      appBar: AppBar(title: Text(widget.replacing != null ? 'Replace product' : (p == null ? 'Add product' : 'Edit product')), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<(List<Category>, List<Brand>)>(
          load: () async => (await s.catalog.categories(), await s.catalog.brands()),
          builder: (context, data) {
            final (cats, brands) = data;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.grow(720)),
                child: ListView(padding: const EdgeInsets.all(20), children: [
                  if (widget.replacing != null) ...[
                    Panel(
                      color: C.infoBg,
                      child: Text('This takes the place of ${widget.replacing!.name}. The old one is hidden when you save, and its past sales stay. '
                          'Type the prices and count the stock again.'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Row(children: [
                    SizedBox(width: context.grow(160), child: TextField(controller: _code, style: mono, decoration: deco('Code'))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: _name, decoration: deco('Product name'))),
                  ]),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: cats.any((c) => c.id == _categoryId) ? _categoryId : null,
                    decoration: deco('Category (required)'),
                    items: [for (final c in cats) DropdownMenuItem(value: c.id, child: Text(c.name))],
                    onChanged: (v) => setState(() {
                      _categoryId = v;
                      final cat = cats.where((c) => c.id == v).toList();
                      if (p == null && cat.isNotEmpty) {
                        if (cat.first.soldBy != 'piece') _kind = 'sack';
                        if (cat.first.soldBy == 'piece' && _kind == 'sack') _kind = 'piece';
                      }
                    }),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: DropdownButtonFormField<String?>(
                        initialValue: brands.any((b) => b.id == _brandId) ? _brandId : null,
                        decoration: deco('Brand'),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('No brand')),
                          for (final b in brands) DropdownMenuItem<String?>(value: b.id, child: Text(b.name)),
                        ],
                        onChanged: (v) => setState(() => _brandId = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: _newBrand, decoration: deco('Or a new brand', helper: 'Typed here, it is added to the brand list.'))),
                  ]),
                  const SizedBox(height: 12),
                  const Text('Animal', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    ChoiceChip(label: const Text('None'), selected: _animal == null, onSelected: (_) => setState(() => _animal = null)),
                    for (final a in animals)
                      ChoiceChip(label: Text(animalLabel(a)), selected: _animal == a, selectedColor: C.blush, onSelected: (_) => setState(() => _animal = a)),
                  ]),
                  const SizedBox(height: 16),
                  const Text('Sold as', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'sack', label: const Text('Sack'), icon: const Icon(Icons.inventory_2_outlined), enabled: _canPick('sack')),
                      ButtonSegment(value: 'piece', label: const Text('Piece'), icon: const Icon(Icons.category_outlined), enabled: _canPick('piece')),
                      ButtonSegment(value: 'ml', label: const Text('Ml'), icon: const Icon(Icons.water_drop_outlined), enabled: _canPick('ml')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (v) => setState(() => _kind = v.first),
                  ),
                  if (_locked == true) ...[
                    const SizedBox(height: 4),
                    Row(children: [
                      Expanded(
                        child: Text('It has sales or losses, so it cannot change ${_unit == 'sack' ? 'from' : 'to'} a sack here.', style: const TextStyle(fontSize: 13, color: C.text2)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ProductFormScreen(replacing: p))),
                        child: const Text('Replace this product'),
                      ),
                    ]),
                  ],
                  if (p != null && !_asksStock && p!.smallUnit != _small)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('The stock number stays ${p!.stockUnits}, now counted in $_smalls. After saving, use Correct the stock if that is not right.',
                          style: const TextStyle(fontWeight: FontWeight.w600, color: C.warn)),
                    ),
                  if (p != null && _asksStock)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Check the cost and price, and type the stock again. The old count is cleared.',
                          style: TextStyle(fontWeight: FontWeight.w600, color: C.warn)),
                    ),
                  const SizedBox(height: 12),
                  if (_unit == 'piece') ...[
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      number(_price, 'Price per $_small',
                          decimal: true, error: priceLow ? 'Below cost' : null, helper: price > cost && !noCost ? 'Profit ${peso(price - cost)}' : null),
                      const SizedBox(width: 12),
                      number(_perBox, _isMl ? 'Ml in a bottle' : 'Pieces in a box'),
                      const SizedBox(width: 12),
                      number(_boxPrice, 'Price per $_big',
                          decimal: true,
                          error: _hasPacks && !noCost && boxPrice != null && boxPrice < boxCost ? 'Below its cost (${peso(boxCost)})' : null,
                          helper: _hasPacks && !noCost && boxPrice != null ? 'Profit ${peso(boxPrice - boxCost)}' : null),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                      _isMl
                          ? 'Add the ml in a bottle so stock shows in bottles. Leave the bottle price blank if you never sell a whole bottle.'
                          : _hasPacks && boxPrice != null && price > 0
                              ? '$_bigSize pieces one by one is ${peso(price * _bigSize)}. A whole box is ${peso(boxPrice)}.'
                              : 'Leave both box fields blank if it does not come in boxes.',
                      style: const TextStyle(fontSize: 13, color: C.text2),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (_unit == 'sack') ...[
                      number(_weight, 'Sack weight (kg)', decimal: true),
                      const SizedBox(width: 12),
                    ],
                    number(_cost, _unit == 'sack' ? 'Cost per sack' : 'Cost per ${_costSize > 1 ? _big : _small}',
                        decimal: true,
                        helper: noCost
                            ? 'Leave blank if not known yet'
                            : _unit == 'sack' && costKg > 0
                                ? '${peso(costKg)} a kilo'
                                : (_hasPacks && cost > 0 ? '${peso(cost)} per $_small, ${peso(boxCost)} per $_big' : null)),
                    const SizedBox(width: 12),
                    if (_unit == 'sack')
                      number(_price, 'Sack price',
                          decimal: true, error: priceLow ? 'Below cost' : null, helper: price > cost && !noCost ? 'Profit ${peso(price - cost)}' : null)
                    else
                      Expanded(
                        child: !_hasPacks
                            ? const SizedBox.shrink()
                            : Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                const Text('This cost is for'),
                                ChoiceChip(
                                    label: Text('One $_big'), selected: _costIsBox, selectedColor: C.blush, onSelected: (_) => setState(() => _costIsBox = true)),
                                ChoiceChip(
                                    label: Text(_isMl ? 'One ml' : 'One piece'),
                                    selected: !_costIsBox,
                                    selectedColor: C.blush,
                                    onSelected: (_) => setState(() => _costIsBox = false)),
                              ]),
                      ),
                  ]),
                  if (noCost) ...[
                    const SizedBox(height: 8),
                    const Text('With no cost, its sales are recorded but not counted as profit. You can add the cost later.',
                        style: TextStyle(fontSize: 13, color: C.info)),
                  ],
                  if (_unit == 'sack') ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Also sold by the kilo'),
                      subtitle: const Text('Opened sacks are sold loose at a price per kilo.'),
                      value: _byKilo,
                      onChanged: (v) => setState(() => _byKilo = v),
                    ),
                    if (_byKilo)
                      TextField(
                        controller: _kilo,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: mono,
                        decoration: deco('Price per kilo',
                            error: kiloLow ? 'Below the cost per kilo (${peso(costKg)})' : null,
                            helper: kiloPrice > costKg && costKg > 0 ? 'Profit ${peso(kiloPrice - costKg)} a kilo' : null),
                        onChanged: (_) => setState(() {}),
                      ),
                  ],
                  const SizedBox(height: 12),
                  if (_asksStock && _hasPacks) ...[
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      number(_stockBoxes, _isMl ? 'Full bottles now' : 'Boxes in stock now'),
                      const SizedBox(width: 12),
                      number(_stock, _isMl ? 'Ml left in an opened bottle' : 'Loose pieces now'),
                    ]),
                    const SizedBox(height: 12),
                  ],
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: TextField(
                        controller: _reorder,
                        keyboardType: TextInputType.numberWithOptions(decimal: _hasPacks),
                        style: mono,
                        decoration: deco('Reorder at',
                            helper: _reorderUnits == 0
                                ? 'Blank means 2 ${_unit == 'sack' ? 'sacks' : (_hasPacks ? (_isMl ? 'bottles' : 'boxes') : _smalls)}'
                                : _unit == 'sack'
                                    ? 'Sacks left'
                                    : _hasPacks
                                        ? '${_isMl ? 'Bottles' : 'Boxes'} left (${count(_reorderUnits)} $_smalls)'
                                        : '${_isMl ? 'Ml' : 'Pieces'} left'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (_asksStock && !_hasPacks) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _stock,
                          keyboardType: TextInputType.number,
                          style: mono,
                          decoration: deco(_unit == 'sack' ? 'Sacks in stock now' : (_isMl ? 'Ml in stock now' : 'Pieces in stock now')),
                        ),
                      ),
                      if (_unit == 'sack') ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _openKg,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: mono,
                            decoration: deco('Open kilos now'),
                          ),
                        ),
                      ],
                    ],
                  ]),
                  if (p != null)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Show in Sell and Inventory'),
                      subtitle: const Text('Turn off to hide a product you no longer carry. Its history is kept.'),
                      value: _active,
                      onChanged: (v) => setState(() => _active = v),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                    child: Text(p == null ? 'Add product' : 'Save changes'),
                  ),
                  if (p != null)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('New prices apply from the next sale. Past sales keep their own price.',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: C.text2)),
                    ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }
}
