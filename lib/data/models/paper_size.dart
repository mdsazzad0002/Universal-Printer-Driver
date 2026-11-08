/// A paper size a printer can print on: a label (width × height), a
/// receipt roll (width only) or a standard sheet (A4, Letter…).
class PaperSize {
  const PaperSize._(this.widthMm, this.heightMm, {this.preset, this.ippPreset, this.windowsForm});

  /// Label or sheet of [widthMm] × [heightMm].
  const PaperSize.label(double widthMm, double heightMm) : this._(widthMm, heightMm);

  /// Continuous roll of [widthMm].
  const PaperSize.roll(double widthMm) : this._(widthMm, null);

  final double widthMm;

  /// Null: continuous roll.
  final double? heightMm;

  /// Standard sheet name ("A4"); null for custom sizes.
  final String? preset;

  /// PWG media name of a standard sheet.
  final String? ippPreset;

  /// Form built into Windows with this size ("A4", "Letter").
  final String? windowsForm;

  bool get isRoll => heightMm == null;

  /// Standard office sheet: printed shrunk onto a smaller roll / label.
  bool get isSheet => preset != null;

  static const sheets = [
    PaperSize._(297, 420, preset: 'A3', ippPreset: 'iso_a3_297x420mm', windowsForm: 'A3'),
    PaperSize._(210, 297, preset: 'A4', ippPreset: 'iso_a4_210x297mm', windowsForm: 'A4'),
    PaperSize._(148, 210, preset: 'A5', ippPreset: 'iso_a5_148x210mm', windowsForm: 'A5'),
    PaperSize._(105, 148, preset: 'A6', ippPreset: 'iso_a6_105x148mm', windowsForm: 'A6'),
    PaperSize._(215.9, 279.4, preset: 'Letter', ippPreset: 'na_letter_8.5x11in', windowsForm: 'Letter'),
    PaperSize._(215.9, 355.6, preset: 'Legal', ippPreset: 'na_legal_8.5x14in', windowsForm: 'Legal'),
    PaperSize._(101.6, 152.4, preset: '4×6 in', ippPreset: 'na_index-4x6_4x6in'),
  ];

  static const rolls = [PaperSize.roll(58), PaperSize.roll(80)];

  static const labels = [
    PaperSize.label(30, 20),
    PaperSize.label(40, 30),
    PaperSize.label(50, 25),
    PaperSize.label(50, 30),
    PaperSize.label(60, 40),
    PaperSize.label(70, 50),
    PaperSize.label(100, 50),
    PaperSize.label(100, 100),
    PaperSize.label(100, 150),
  ];

  static String _n(double v) => v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

  /// Stored form: "A4", "50x30", "80" (roll).
  String get key => preset ?? (isRoll ? _n(widthMm) : '${_n(widthMm)}x${_n(heightMm!)}');

  static PaperSize? parse(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    for (final s in sheets) {
      if (s.preset!.toLowerCase() == t.toLowerCase()) return s;
    }
    final m = RegExp(r'^(\d+(?:\.\d+)?)(?:\s*[x×]\s*(\d+(?:\.\d+)?))?$').firstMatch(t);
    if (m == null) return null;
    final w = double.parse(m.group(1)!);
    final h = m.group(2) == null ? null : double.parse(m.group(2)!);
    if (w < 10 || w > 1000 || (h != null && (h < 5 || h > 2000))) return null;
    return h == null ? PaperSize.roll(w) : PaperSize.label(w, h);
  }

  static List<PaperSize> parseList(String? text) => [
    for (final part in (text ?? '').split(','))
      ?PaperSize.parse(part),
  ];

  static String encodeList(List<PaperSize> list) => list.map((p) => p.key).join(',');

  /// "A4 (210 × 297 mm)", "50 × 30 mm label", "80 mm roll".
  String get label {
    final size = isRoll ? '${_n(widthMm)} mm roll' : '${_n(widthMm)} × ${_n(heightMm!)} mm';
    if (preset != null) return '$preset ($size)';
    return isRoll ? size : '$size label';
  }

  /// IPP media keyword (PWG 5101.1).
  String get ippName {
    if (ippPreset != null) return ippPreset!;
    final w = _n(widthMm);
    if (isRoll) return 'om_${w}mm-roll_${w}x297mm';
    final h = _n(heightMm!);
    return 'om_${w}x$h-label_${w}x${h}mm';
  }

  /// IPP x / y dimension in hundredths of a millimetre (rolls: 297 mm).
  int get ippX => (widthMm * 100).round();
  int get ippY => ((heightMm ?? 297) * 100).round();

  /// Windows form name: the built-in one, or "UP 50x30mm" (added by the
  /// app; form names are at most 31 characters).
  String get formName => windowsForm ?? 'UP ${_n(widthMm)}x${_n(heightMm ?? 297)}mm';

  /// Windows forms have a fixed length: a roll becomes width × 297 mm.
  int get formWidthUm => (widthMm * 1000).round();
  int get formHeightUm => ((heightMm ?? 297) * 1000).round();

  /// Same size, within half a millimetre.
  bool sameSize(PaperSize o) =>
      (widthMm - o.widthMm).abs() < 0.6 && ((heightMm ?? 297) - (o.heightMm ?? 297)).abs() < 0.6;

  @override
  bool operator ==(Object other) => other is PaperSize && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}
