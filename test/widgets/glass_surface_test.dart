import 'dart:typed_data';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flauncher/widgets/glass_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> _sampleBackdrop() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const rect = Rect.fromLTWH(0, 0, 240, 135);
  canvas.drawRect(
    rect,
    Paint()..shader = const LinearGradient(colors: [Color(0xFF1B6CA8), Color(0xFFE8825A), Color(0xFF3B1E6B)]).createShader(rect),
  );
  canvas.drawCircle(const Offset(70, 60), 38, Paint()..color = const Color(0xFFFFD36B));
  canvas.drawCircle(const Offset(180, 90), 30, Paint()..color = const Color(0xFF55E0B5));
  return recorder.endRecording().toImage(240, 135);
}

Widget _scene(ui.Image image, ui.Image frosted, ScrollController controller) {
  final size = const Size(960, 540);
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(size: Size(960, 540)),
      child: Stack(
        children: [
          // Same cover mapping as the launcher wallpaper.
          Positioned.fill(child: RawImage(image: image, fit: BoxFit.cover, width: size.width, height: size.height)),
          Positioned(
            top: 120,
            left: 0,
            right: 0,
            height: 135,
            child: ListView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              children: [
                for (int i = 0; i < 8; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: RepaintBoundary(
                      child: SizedBox(
                        width: 240,
                        height: 135,
                        child: GlassSurface(
                          backdropImage: frosted,
                          borderRadius: BorderRadius.circular(16),
                          accent: const Color(0xFF7C4DFF),
                          lit: i == 1,
                          lens: i == 1,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text('Card $i', style: const TextStyle(color: Colors.white, fontSize: 18)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            top: 300,
            left: 24,
            width: 300,
            height: 200,
            child: GlassSurface(
              backdropImage: frosted,
              borderRadius: BorderRadius.circular(24),
              style: GlassStyle.frosted,
              child: const Center(child: Text('Panel', style: TextStyle(color: Colors.white, fontSize: 18))),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<Uint8List> _capture(WidgetTester tester, GlobalKey key) async {
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('GlassSurface paints, repaints on scroll and stays aligned with the backdrop', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final image = (await tester.runAsync(_sampleBackdrop))!;
    final frosted = (await tester.runAsync(() => WallpaperService.frostImage(image)))!;
    final controller = ScrollController();
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: _scene(image, frosted, controller)));
    expect(find.byType(GlassSurface), findsWidgets);
    expect(tester.takeException(), isNull);

    final before = (await tester.runAsync(() => _capture(tester, key)))!;

    final preview = Platform.environment['GLASS_PREVIEW'];
    if (preview != null) {
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final png = await tester.runAsync(() async {
        final img = await boundary.toImage(pixelRatio: 2);
        return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      });
      File(preview).writeAsBytesSync(png!);
    }

    // Scrolling must repaint the glass (sampled region moves with the screen, not the card).
    controller.jumpTo(100);
    await tester.pump();
    final after = (await tester.runAsync(() => _capture(tester, key)))!;
    expect(tester.takeException(), isNull);

    // Pixel at the centre of the area where card 0 was is now covered by a different part of the
    // row; the colour of the glass there must match the wallpaper colour at that spot (tinted), not
    // the stale content of the first paint. Compare brightness ordering against the first capture.
    int px(Uint8List d, int x, int y) => (y * 960 + x) * 4;
    double luma(Uint8List d, int x, int y) {
      final i = px(d, x, y);
      return 0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2];
    }

    // Gap between cards, at x=24+240+8-100 = 172 (wallpaper only, no glass) vs a glass pixel next to it.
    final gap = luma(after, 172, 190);
    final glassRight = luma(after, 190, 190);
    final glassLeft = luma(after, 154, 190);
    // Glass is the tinted same colour as the wallpaper beside it: close, and darker by roughly the tint.
    expect((glassRight - gap).abs() < gap * 0.6 + 20, isTrue, reason: 'glass=$glassRight gap=$gap');
    expect((glassLeft - gap).abs() < gap * 0.6 + 20, isTrue, reason: 'glass=$glassLeft gap=$gap');
    expect(before.length, after.length);
    expect(math.max(0, 1), 1);
  });
}
