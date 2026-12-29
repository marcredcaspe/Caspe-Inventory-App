import 'dart:math';

/// Weekly losses of one product, newest week first.
class WeeklyLoss {
  WeeklyLoss({required this.label, required this.valueC, required this.grams});

  final String label;
  final List<int> valueC;
  final List<int> grams;
}

class ProductForecast {
  ProductForecast({required this.label, required this.valueC, required this.grams});

  final String label;
  final int valueC;
  final int grams;
}

/// What the store will likely lose over the next [days], if nothing changes.
class LossForecast {
  LossForecast({required this.days, required this.expectedC, required this.lowC, required this.highC, required this.weeks, required this.trend, required this.products});

  final int days;
  final int expectedC;
  final int lowC;
  final int highC;
  final int weeks; // full weeks of records behind it
  final double? trend; // last 4 weeks against the 4 before: 0.2 means 20% more
  final List<ProductForecast> products;

  static const minWeeks = 3;
}

/// Each older week counts 15% less than the one after it.
double _weightedMean(List<int> weekly) {
  var sum = 0.0, weights = 0.0;
  for (var i = 0; i < weekly.length; i++) {
    final w = pow(0.85, i).toDouble();
    sum += w * weekly[i];
    weights += w;
  }
  return weights == 0 ? 0 : sum / weights;
}

/// Forecasts losses from full past weeks, newest first. Returns null with fewer
/// than [LossForecast.minWeeks] weeks, because a guess from less would mislead.
LossForecast? forecastLosses(List<int> weekly, List<WeeklyLoss> products, {int days = 30, int top = 5}) {
  if (weekly.length < LossForecast.minWeeks) return null;
  final scale = days / 7;
  final mean = _weightedMean(weekly);
  var spread = 0.0, weights = 0.0, squares = 0.0;
  for (var i = 0; i < weekly.length; i++) {
    final w = pow(0.85, i).toDouble();
    spread += w * pow(weekly[i] - mean, 2);
    weights += w;
    squares += w * w;
  }
  // The swing covers both week-to-week ups and downs and how few weeks there are to
  // learn from. In a simulated store, about 8 months in 10 ended inside the range.
  final counted = weights * weights / squares;
  final variance = spread / weights * counted / (counted - 1);
  final swing = 1.28 * sqrt(variance * (scale + scale * scale / counted));
  final expected = max(0, (mean * scale).round());

  double? trend;
  if (weekly.length >= 8) {
    final recent = weekly.take(4).fold<int>(0, (a, b) => a + b);
    final before = weekly.skip(4).take(4).fold<int>(0, (a, b) => a + b);
    if (before > 0) trend = (recent - before) / before;
  }

  final list = [
    for (final p in products)
      ProductForecast(
        label: p.label,
        valueC: (_weightedMean(p.valueC) * scale).round(),
        grams: (_weightedMean(p.grams) * scale).round(),
      )
  ].where((p) => p.valueC > 0).toList()
    ..sort((a, b) => b.valueC.compareTo(a.valueC));

  return LossForecast(
    days: days,
    expectedC: expected,
    lowC: max(0, (mean * scale - swing).round()),
    highC: max(0, (mean * scale + swing).round()),
    weeks: weekly.length,
    trend: trend,
    products: list.take(top).toList(),
  );
}
