import 'package:flutter/material.dart';

import '../data/models/paper_size.dart';

/// Bottom sheet to choose a paper size: common labels, rolls, A4 / A5 /
/// Letter… or a custom width × height.
Future<PaperSize?> pickPaperSize(
  BuildContext context, {
  String title = 'Add paper size',
  Iterable<PaperSize> exclude = const [],
  bool rolls = true,
  bool labels = true,
}) => showModalBottomSheet<PaperSize>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _PaperPicker(title: title, exclude: exclude.toSet(), rolls: rolls, labels: labels),
);

class _PaperPicker extends StatefulWidget {
  const _PaperPicker({required this.title, required this.exclude, required this.rolls, required this.labels});

  final String title;
  final Set<PaperSize> exclude;
  final bool rolls;
  final bool labels;

  @override
  State<_PaperPicker> createState() => _PaperPickerState();
}

class _PaperPickerState extends State<_PaperPicker> {
  final _w = TextEditingController();
  final _h = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _w.dispose();
    _h.dispose();
    super.dispose();
  }

  void _custom() {
    final w = double.tryParse(_w.text.trim().replaceAll(',', '.'));
    final hText = _h.text.trim().replaceAll(',', '.');
    final h = hText.isEmpty ? null : double.tryParse(hText);
    if (w == null || w < 10 || w > 1000) return setState(() => _error = 'Width: 10–1000 mm');
    if (hText.isNotEmpty && (h == null || h < 5 || h > 2000)) return setState(() => _error = 'Height: 5–2000 mm');
    if (h == null && !widget.rolls) return setState(() => _error = 'Enter the height');
    Navigator.pop(context, h == null ? PaperSize.roll(w) : PaperSize.label(w, h));
  }

  Widget _group(String title, IconData icon, List<PaperSize> sizes) {
    final shown = sizes.where((s) => !widget.exclude.contains(s)).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(title, style: theme.textTheme.titleSmall),
          ]),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in shown)
                ActionChip(
                  label: Text(s.preset ?? (s.isRoll ? '${s.key} mm roll' : '${s.key} mm')),
                  tooltip: s.label,
                  onPressed: () => Navigator.pop(context, s),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            _group('Documents', Icons.description_outlined, PaperSize.sheets),
            if (widget.labels) _group('Labels (width × height)', Icons.label_outline, PaperSize.labels),
            if (widget.rolls) _group('Receipt rolls', Icons.receipt_long_outlined, PaperSize.rolls),
            Text('Custom size', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _w,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Width', suffixText: 'mm', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _h,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Height',
                    suffixText: 'mm',
                    helperText: widget.rolls ? 'Empty = roll' : null,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _custom(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(onPressed: _custom, child: const Text('Add')),
            ]),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
          ],
        ),
      ),
    );
  }
}
