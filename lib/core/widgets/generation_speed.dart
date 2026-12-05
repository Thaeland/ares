import 'package:flutter/material.dart';
import '../composer/generation_speed.dart';

class GenerationSpeedScope extends InheritedWidget {
  const GenerationSpeedScope({super.key, this.speed, required super.child});
  final GenerationSpeed? speed;
  static GenerationSpeed? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GenerationSpeedScope>()?.speed;
  @override
  bool updateShouldNotify(GenerationSpeedScope oldWidget) =>
      !identical(speed, oldWidget.speed);
}

class GenerationSpeedLabel extends StatelessWidget {
  const GenerationSpeedLabel({super.key, this.speed});
  final GenerationSpeed? speed;
  @override
  Widget build(BuildContext context) {
    final current = speed?.live?.sample;
    final active = speed?.live != null && !speed!.live!.closed;
    final rate = active ? current?.rate : speed?.latest?.rate;
    final band = speedBand(rate);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = rate == null
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : rate < 5
        ? (dark ? Colors.red.shade200 : Colors.red.shade800)
        : rate < 15
        ? (dark ? Colors.orange.shade200 : Colors.orange.shade900)
        : rate < 40
        ? (dark ? Colors.green.shade200 : Colors.green.shade800)
        : (dark ? Colors.blue.shade200 : Colors.blue.shade800);
    final label = rate == null
        ? generationRateLabel(null)
        : '${current != null ? 'Current' : 'Last'} ${generationRateLabel(rate)}';
    final description =
        '$label · $band. ${rate == null
            ? 'Provider has not reported measured speed.'
            : current != null
            ? 'Actual cumulative native output tokens / local server generation elapsed time, including prompt processing. Not a hardware decode benchmark.'
            : 'Last completed API response, not live inference speed. Includes prompt processing and network time.'}';
    return Tooltip(
      message: description,
      child: Semantics(
        label: description,
        child: ExcludeSemantics(
          child: Text(
            label,
            key: const ValueKey('composer-generation-speed'),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: TextStyle(color: color, fontSize: 12),
          ),
        ),
      ),
    );
  }
}

class GenerationSpeedBreakdown extends StatelessWidget {
  const GenerationSpeedBreakdown({super.key, this.speed});
  final GenerationSpeed? speed;
  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('composer-generation-breakdown'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(height: 8),
      Text('Session avg · ${generationRateLabel(speed?.average)}'),
      for (final row in speed?.models ?? const <GenerationSample>[])
        Text(
          '${row.provider} / ${row.model} · ${generationRateLabel(row.rate)}',
          softWrap: true,
        ),
      Text(
        speed == null
            ? 'Measured speed not reported by this server.'
            : '${speed!.calls} measured calls · ${speed!.outputTokens} output tokens · ${speed!.duration.toStringAsFixed(1)}s API time. Earlier or unsupported calls may not be covered.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (speed != null)
        Text(
          speed?.live?.sample == null
              ? 'Last completed response; not live. API time includes prompt processing and network, excludes time between calls.'
              : 'Current: actual native counters / local server elapsed time including prompt processing. Averages use completed API responses including network, not progress. Other providers may not supply live counters.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ],
  );
}
