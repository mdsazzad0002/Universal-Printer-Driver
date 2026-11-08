import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_print/core/connection/windows_printing.dart';
import 'package:universal_print/core/ipp/ipp_message.dart';
import 'package:universal_print/core/raster/page_raster.dart';
import 'package:universal_print/data/models/paper_size.dart';
import 'package:universal_print/data/models/printer.dart';
import 'package:universal_print/services/os_printer_config.dart';
import 'package:universal_print/services/os_printer_setup.dart';
import 'package:universal_print/services/os_printer_sync.dart';
import 'package:universal_print/services/system_printer.dart';

Printer label({List<PaperSize> papers = const [], int width = 50, int? height = 30}) => Printer(
  id: 'L',
  name: 'Label',
  connectionType: ConnectionType.usb,
  address: 'LABEL-9X00',
  protocol: PrinterProtocol.tspl,
  paperWidth: width,
  labelHeight: height,
  papers: papers,
  createdAt: DateTime(2026),
);

IppMessage jobRequest(List<IppAttribute> job) => IppMessage(
  code: IppOp.printJob,
  requestId: 1,
  groups: [IppGroup(IppTag.operationGroup), IppGroup(IppTag.jobGroup, job)],
);

void main() {
  group('PaperSize', () {
    test('parses and encodes presets, labels and rolls', () {
      final list = PaperSize.parseList('A4, 50x30,80,101.6x152.4,letter,nonsense,5x1');
      expect(list.map((p) => p.key), ['A4', '50x30', '80', '101.6x152.4', 'Letter']);
      expect(PaperSize.encodeList(list), 'A4,50x30,80,101.6x152.4,Letter');
      expect(list[0].isSheet, isTrue);
      expect(list[2].isRoll, isTrue);
    });

    test('names for IPP and Windows', () {
      expect(PaperSize.parse('A5')!.ippName, 'iso_a5_148x210mm');
      expect(PaperSize.parse('A5')!.formName, 'A5');
      expect(const PaperSize.label(50, 30).ippName, 'om_50x30-label_50x30mm');
      expect(const PaperSize.label(50, 30).formName, 'UP 50x30mm');
      expect(const PaperSize.roll(80).ippName, 'om_80mm-roll_80x297mm');
      expect(const PaperSize.roll(80).formHeightUm, 297000);
      expect(PaperSize.parse('4×6 in')!.formName, 'UP 101.6x152.4mm');
    });
  });

  group('Printer papers', () {
    test('main paper first, duplicates dropped, stored in the row', () {
      final p = label(papers: [const PaperSize.label(50, 30), const PaperSize.label(40, 30), PaperSize.parse('A4')!]);
      expect(p.allPapers.map((s) => s.key), ['50x30', '40x30', 'A4']);
      final back = Printer.fromRow(p.toRow());
      expect(back.papers.map((s) => s.key), ['50x30', '40x30', 'A4']);
      expect(p.toApiJson()['paper_sizes'], ['50x30', '40x30', 'A4']);
    });

    test('widest label sets the width limit; sheets do not', () {
      final p = label(papers: [const PaperSize.label(100, 150), PaperSize.parse('A4')!]);
      expect(p.maxPaperWidth, 100);
      expect(p.printsNatively(PaperSize.parse('A6')!), isFalse); // 105 mm
      expect(p.printsNatively(const PaperSize.label(100, 50)), isTrue);
    });
  });

  group('IPP media', () {
    test('every paper is offered, plus A4 and Letter', () {
      final p = label(papers: [const PaperSize.label(40, 30), PaperSize.parse('A5')!]);
      expect(SystemPrinter.mediaOf(p).map((m) => m.ippName), [
        'om_50x30-label_50x30mm',
        'om_40x30-label_40x30mm',
        'iso_a5_148x210mm',
        'iso_a4_210x297mm',
        'na_letter_8.5x11in',
      ]);
    });

    test('the job prints on the paper picked in the dialog', () {
      final p = label(papers: [const PaperSize.label(40, 30)]);
      final byName = SystemPrinter.requestedMedia(
        jobRequest([IppAttribute.keyword('media', ['om_40x30-label_40x30mm'])]),
        p,
      );
      expect(byName, const PaperSize.label(40, 30));
      final bySize = SystemPrinter.requestedMedia(
        jobRequest([
          IppAttribute.collection('media-col', [
            IppCollection([
              IppAttribute.collection('media-size', [
                IppCollection([IppAttribute.integer('x-dimension', [4000]), IppAttribute.integer('y-dimension', [3000])]),
              ]),
            ]),
          ]),
        ]),
        p,
      );
      expect(bySize, const PaperSize.label(40, 30));
      expect(SystemPrinter.targetPaper(p, byName), (const PaperSize.label(40, 30), false));
    });

    test('a sheet wider than the printer is shrunk onto the main label', () {
      final p = label();
      expect(SystemPrinter.targetPaper(p, PaperSize.parse('A4')), (const PaperSize.label(50, 30), true));
      expect(SystemPrinter.targetPaper(p, null), (const PaperSize.label(50, 30), false));
    });

    test('crops a page to what is printed', () {
      final px = Uint8List(100 * 80)..fillRange(0, 100 * 80, 255);
      for (var y = 20; y < 30; y++) {
        px.fillRange(y * 100 + 40, y * 100 + 70, 0);
      }
      final c = GrayPage(100, 80, px).croppedToContent(margin: 2);
      expect((c.width, c.height), (34, 14));
      final blank = GrayPage(10, 10, Uint8List(100)..fillRange(0, 100, 255));
      expect(identical(blank.croppedToContent(), blank), isTrue);
    });

    test('reads the page size of a PWG raster', () {
      final h = ByteData(4 + 1796);
      h.setUint8(0, 0x52);
      h.setUint8(1, 0x61);
      h.setUint8(2, 0x53);
      h.setUint8(3, 0x32);
      h.setUint32(4 + 276, 300);
      h.setUint32(4 + 280, 300);
      h.setUint32(4 + 372, 744);
      h.setUint32(4 + 376, 460);
      final data = h.buffer.asUint8List();
      final (w, ht) = RasterDecoder.pageSizeMm(data)!;
      expect(w, closeTo(63, 0.1));
      expect(ht, closeTo(39, 0.1));
      expect(RasterDecoder.firstPageWidth(data), 744);
    });

    test('a shrunk page fits the label height', () {
      // A4-shaped page onto a 400 × 240 dot label: height limits the width.
      final page = GrayPage(210, 297, Uint8List(210 * 297));
      final png = SystemPrinter.renderPages([page], dots: 400, trim: false, maxHeight: 240).single;
      final bmp = decodeMonoPngForTest(png);
      expect(bmp.$1, lessThanOrEqualTo(400));
      expect(bmp.$2, lessThanOrEqualTo(241));
    });
  });

  group('OS printers', () {
    test('OS printers are never doubled by a Universal Print printer', () {
      final p = label();
      final generic = [const InstalledPrinter(name: 'LABEL-9X00', driver: OsPrinterSetup.genericDriver)];
      final vendor = [const InstalledPrinter(name: 'LABEL-9X00', driver: 'TSC TE200')];
      expect(OsPrinterSync.toAdd([p], generic).length, OsPrinterSync.isOsPrinter(p) ? 0 : 1);
      expect(OsPrinterSync.toAdd([p], vendor).length, OsPrinterSync.isOsPrinter(p) ? 0 : 1);
    });

    test('a printer on a USB port prints into the app, not through a Universal Print printer', () {
      final p = label().copyWith(address: 'USB001');
expect(SystemPrinter.routedUsbPort(p), Platform.isWindows ? 'USB001' : null);      expect(OsPrinterSync.isRouted(p), Platform.isWindows);      if (Platform.isWindows) expect(OsPrinterSync.toAdd([p], const []), isEmpty);      expect(WindowsPrinting.routePortName('usb001'), 'UP_USB001');      expect(WindowsPrinting.routeTcpPort('USB001'), 19101);      expect(WindowsPrinting.routeTcpPort('USB012'), 19112);      expect(WindowsPrinting.directUsbPort('USB003'), 'USB003');
    });

    test('parses Windows forms', () {
      final forms = OsPrinterConfig.parseForms('1|A4|210000|297000\n0|UP 50x30mm|50000|30000\n2|Driver|1|1\nbad\n');
      expect(forms.map((f) => f.name), ['A4', 'UP 50x30mm', 'Driver']);
      expect(forms[1].canDelete && forms[1].isOurs, isTrue);
      expect(forms[0].canDelete, isFalse);
      expect(forms[1].size, '50 × 30 mm');
    });
  });
}

/// Width and height of a 1-bit PNG (from its IHDR chunk).
(int, int) decodeMonoPngForTest(Uint8List png) {
  final d = ByteData.sublistView(png);
  return (d.getUint32(16), d.getUint32(20));
}

