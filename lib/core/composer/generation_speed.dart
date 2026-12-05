/// Provider-reported output tokens divided by monotonic completed API time.
/// This is not a hardware inference benchmark or the rolling `avg_tps` field.
class GenerationSample {
  const GenerationSample({
    required this.provider,
    required this.model,
    required this.outputTokens,
    required this.duration,
    required this.calls,
  });
  final String provider;
  final String model;
  final int outputTokens;
  final double duration;
  final int calls;
  double get rate => outputTokens / duration;

  static GenerationSample? parse(Object? value) {
    if (value is! Map) return null;
    final p = value['provider'], m = value['model'];
    final t = value['output_tokens'],
        d = value['duration_s'],
        c = value['calls'];
    if (p is! String ||
        p.isEmpty ||
        m is! String ||
        m.isEmpty ||
        t is! int ||
        t < 0 ||
        d is! num ||
        !d.isFinite ||
        d <= 0 ||
        c is! int ||
        c <= 0) {
      return null;
    }
    final sample = GenerationSample(
      provider: p,
      model: m,
      outputTokens: t,
      duration: d.toDouble(),
      calls: c,
    );
    return sample.rate.isFinite ? sample : null;
  }
}

class GenerationSpeed {
  const GenerationSpeed({
    required this.revision,
    required this.models,
    this.latest,
  });
  final int revision;
  final List<GenerationSample> models;
  final GenerationSample? latest;
  int get calls => models.fold(0, (n, m) => n + m.calls);
  double get duration => models.fold(0.0, (n, m) => n + m.duration);
  int get outputTokens => models.fold(0, (n, m) => n + m.outputTokens);
  double? get average => duration > 0 ? outputTokens / duration : null;

  static GenerationSpeed? fromJson(Object? value) {
    if (value is! Map ||
        value['version'] != 1 ||
        value['measurement'] != 'completed_api_response' ||
        value['coverage'] != 'measured_calls_only') {
      return null;
    }
    final revision = value['revision'], raw = value['models'];
    if (revision is! int || revision < 0 || raw is! List || raw.length > 256) {
      return null;
    }
    final rows = <GenerationSample>[];
    final routes = <(String, String)>{};
    for (final row in raw) {
      final sample = GenerationSample.parse(row);
      if (sample == null || !routes.add((sample.provider, sample.model))) {
        return null;
      }
      rows.add(sample);
    }
    final latest = GenerationSample.parse(value['latest']);
    if (value['latest'] != null && latest == null) return null;
    if (latest != null && !routes.contains((latest.provider, latest.model))) {
      return null;
    }
    return GenerationSpeed(
      revision: revision,
      models: List.unmodifiable(rows),
      latest: latest,
    );
  }
}

String speedBand(double? rate) => rate == null
    ? 'Not reported'
    : rate < 5
    ? 'Very slow'
    : rate < 15
    ? 'Slow'
    : rate < 40
    ? 'Fast'
    : 'Very fast';

String generationRateLabel(double? rate) => rate == null
    ? '— tok/s'
    : '${rate >= 10000 ? rate.toStringAsExponential(1) : rate.toStringAsFixed(1)} tok/s';
