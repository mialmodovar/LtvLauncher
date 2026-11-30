/*
 * FLauncher
 * Copyright (C) 2024 LeanBitLab
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

/// Whether the "Liquid Glass" theme is selected. False when no settings are provided.
bool isGlassTheme(BuildContext context) {
  try {
    return context.select<SettingsService, String>((s) => s.themes) == 'glass';
  } on ProviderNotFoundException {
    return false;
  }
}

/// The glass looks of the Liquid Glass theme.
enum GlassStyle {
  /// Settings panel and status pill: frosted backdrop, dark tint, top sheen, top-edge ring.
  frosted,

  /// Cards and banners: sheen, violet inner ring, white ring with a glint at the top left.
  shell,

  /// Focused card: crossing sheen, deepened lower half, accent ring and a white inner ring.
  lit,
}

/// A glass background that costs one textured draw.
///
/// Nothing is blurred while drawing: [WallpaperService.glassImage] is a small
/// frosted copy of the wallpaper made once, and each surface only paints the
/// part of it that lies behind the surface on the screen, plus a tint and
/// gradient/stroke layers. No BackdropFilter, no saveLayer.
class GlassSurface extends StatelessWidget {
  final BorderRadius borderRadius;
  final Widget? child;
  final GlassStyle style;

  /// Accent colour: faint tint on shell cards, ring of the lit style.
  final Color? accent;

  /// Focused: draws the [GlassStyle.lit] layers instead of the shell ones.
  final bool lit;

  /// Focused card only: edge-growing magnification with a red/blue split, still from the frosted image.
  final bool lens;

  /// Overrides the backdrop of [WallpaperService] (tests).
  final ui.Image? backdropImage;

  const GlassSurface({
    super.key,
    required this.borderRadius,
    this.child,
    this.style = GlassStyle.shell,
    this.accent,
    this.lit = false,
    this.lens = false,
    this.backdropImage,
  });

  @override
  Widget build(BuildContext context) {
    ui.Image? image = backdropImage;
    if (image == null) {
      try {
        image = context.select<WallpaperService, ui.Image?>((s) => s.glassImage);
      } on ProviderNotFoundException {
        image = null;
      }
    }

    final Color tint;
    if (style == GlassStyle.frosted) {
      tint = const Color.fromRGBO(18, 16, 24, 112 / 255);
    } else {
      tint = Color.fromRGBO(10, 10, 16, lens ? 40 / 255 : 90 / 255);
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: _GlassBackdrop(image: image, borderRadius: borderRadius, tint: tint, lens: lens),
        ),
        if (child != null) child!,
        Positioned.fill(
          child: IgnorePointer(
            child: GlassOverlay(
              borderRadius: borderRadius,
              style: lit ? GlassStyle.lit : style,
              accent: accent,
              tintAccent: !lit && style == GlassStyle.shell,
            ),
          ),
        ),
      ],
    );
  }
}

/// Glass layers over a rounded rect: gradient fills and strokes only, so they can
/// go on top of an opaque banner as well as on a [GlassSurface].
class GlassOverlay extends StatelessWidget {
  final BorderRadius borderRadius;
  final GlassStyle style;
  final Color? accent;

  /// Adds the faint (7%) accent tint of the shell style; off over banners.
  final bool tintAccent;

  const GlassOverlay({
    super.key,
    required this.borderRadius,
    this.style = GlassStyle.shell,
    this.accent,
    this.tintAccent = false,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _GlassOverlayPainter(borderRadius, style, accent, tintAccent),
        child: const SizedBox.expand(),
      );
}

class _GlassOverlayPainter extends CustomPainter {
  final BorderRadius borderRadius;
  final GlassStyle style;
  final Color? accent;
  final bool tintAccent;

  const _GlassOverlayPainter(this.borderRadius, this.style, this.accent, this.tintAccent);

  static Color _white(double alpha255) => Color.fromRGBO(255, 255, 255, alpha255 / 255);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);
    switch (style) {
      case GlassStyle.frosted:
        _fill(canvas, rrect, rect.topCenter, rect.bottomCenter, [_white(15), _white(0)], const [0.0, 0.35]);
        // 1.2 px ring along the top edge only.
        final inset = math.min(borderRadius.topLeft.x, size.width / 2);
        canvas.drawLine(
          Offset(inset, 0.6),
          Offset(size.width - math.min(borderRadius.topRight.x, size.width / 2), 0.6),
          Paint()
            ..strokeWidth = 1.2
            ..shader = ui.Gradient.linear(
              Offset(inset, 0),
              Offset(size.width - inset, 0),
              [_white(0), _white(38), _white(38), _white(0)],
              const [0.0, 0.12, 0.88, 1.0],
            ),
        );
        break;
      case GlassStyle.shell:
        final accent = this.accent;
        if (tintAccent && accent != null) {
          canvas.drawRRect(rrect, Paint()..color = accent.withOpacity(0.07));
        }
        _fill(canvas, rrect, rect.topCenter, rect.bottomCenter, [_white(36), _white(0)], const [0.0, 0.55]);
        // The edge bending the light violet.
        final ring = math.min(0.12 * size.height, 5.0);
        canvas.drawRRect(
          rrect.deflate(ring / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = ring
            ..shader = ui.Gradient.linear(
              rect.topCenter,
              rect.bottomCenter,
              const [Color.fromRGBO(176, 128, 255, 28 / 255), Color.fromRGBO(176, 128, 255, 16 / 255)],
            ),
        );
        // 1 px white ring, brightest along the top with a glint at the top left (light from 135 degrees).
        canvas.drawRRect(
          rrect.deflate(0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..shader = ui.Gradient.linear(
              rect.topLeft,
              rect.bottomRight,
              [_white(235), _white(110), _white(40)],
              const [0.0, 0.3, 1.0],
            ),
        );
        break;
      case GlassStyle.lit:
        // Sheen crossing from the top left.
        _fill(canvas, rrect, rect.centerLeft, rect.centerRight, [_white(40), _white(0)], const [0.0, 0.8]);
        _fill(canvas, rrect, rect.topCenter, rect.bottomCenter, [_white(34), _white(0)], const [0.0, 0.6]);
        // Lower half deepens.
        _fill(canvas, rrect, rect.topCenter, rect.bottomCenter,
            const [Color(0x00000000), Color.fromRGBO(0, 0, 0, 26 / 255)], const [0.5, 1.0]);
        final ringColor = Color.lerp(accent ?? Colors.white, Colors.white, 0.55)!.withOpacity(0.85);
        canvas.drawRRect(
          rrect.deflate(0.75),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = ringColor,
        );
        canvas.drawRRect(
          rrect.deflate(2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = _white(30),
        );
        break;
    }
  }

  void _fill(Canvas canvas, RRect rrect, Offset from, Offset to, List<Color> colors, List<double> stops) {
    canvas.drawRRect(rrect, Paint()..shader = ui.Gradient.linear(from, to, colors, stops));
  }

  @override
  bool shouldRepaint(_GlassOverlayPainter old) =>
      old.borderRadius != borderRadius || old.style != style || old.accent != accent || old.tintAccent != tintAccent;
}

class _GlassBackdrop extends StatefulWidget {
  final ui.Image? image;
  final BorderRadius borderRadius;
  final Color tint;
  final bool lens;

  const _GlassBackdrop({required this.image, required this.borderRadius, required this.tint, required this.lens});

  @override
  State<_GlassBackdrop> createState() => _GlassBackdropState();
}

class _GlassBackdropState extends State<_GlassBackdrop> {
  List<ScrollPosition> _positions = const [];
  Listenable? _repaint;

  // Cards sit inside RepaintBoundaries and scroll by layer offset, so their
  // paint would not rerun on scroll and the sampled part of the wallpaper would
  // move with the card. Repaint when any enclosing Scrollable moves.
  void _collectPositions() {
    final positions = <ScrollPosition>[];
    ScrollableState? scrollable = Scrollable.maybeOf(context);
    while (scrollable != null && positions.length < 4) {
      positions.add(scrollable.position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    if (positions.length != _positions.length || !_sameList(positions, _positions)) {
      _positions = positions;
      _repaint = positions.isEmpty ? null : Listenable.merge(positions);
    }
  }

  static bool _sameList(List<ScrollPosition> a, List<ScrollPosition> b) {
    for (int i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    _collectPositions();
    return _GlassBackdropLeaf(
      image: widget.image,
      screenSize: MediaQuery.sizeOf(context),
      borderRadius: widget.borderRadius,
      tint: widget.tint,
      lens: widget.lens,
      repaint: _repaint,
    );
  }
}

class _GlassBackdropLeaf extends LeafRenderObjectWidget {
  final ui.Image? image;
  final Size screenSize;
  final BorderRadius borderRadius;
  final Color tint;
  final bool lens;
  final Listenable? repaint;

  const _GlassBackdropLeaf({
    required this.image,
    required this.screenSize,
    required this.borderRadius,
    required this.tint,
    required this.lens,
    required this.repaint,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassBackdrop(image, screenSize, borderRadius, tint, lens, repaint);

  @override
  void updateRenderObject(BuildContext context, _RenderGlassBackdrop renderObject) {
    renderObject
      ..image = image
      ..screenSize = screenSize
      ..borderRadius = borderRadius
      ..tint = tint
      ..lens = lens
      ..repaint = repaint;
  }
}

class _RenderGlassBackdrop extends RenderBox {
  // Colour matrices on the draw (no layer): saturation, and the lens' per-channel versions.
  static final ColorFilter _saturation = ColorFilter.matrix(_saturationMatrix(1.25));
  // Lens: colours 60% more saturated, x1.08 + 0.025 lighter, one channel per draw.
  // The red/blue split comes from sampling at 1.4x / 1x / 0.6x the pull.
  static final List<ColorFilter> _channels = [for (int c = 0; c < 3; c++) _channelFilter(c)];
  static const List<double> _channelPull = [1.4, 1.0, 0.6];
  // Magnification (fraction of the source rect) at pull 1.0; grows towards the edge of the card.
  static const double _lensPull = 0.05;

  static List<double> _saturationMatrix(double s) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final i = 1 - s;
    return [
      r * i + s, g * i, b * i, 0, 0, //
      r * i, g * i + s, b * i, 0, 0,
      r * i, g * i, b * i + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  static ColorFilter _channelFilter(int channel) {
    final sat = _saturationMatrix(1.6);
    final matrix = List<double>.filled(20, 0);
    for (int k = 0; k < 3; k++) {
      matrix[channel * 5 + k] = sat[channel * 5 + k] * 1.08;
    }
    matrix[channel * 5 + 4] = 0.025 * 255;
    matrix[19] = 255; // opaque
    return ColorFilter.matrix(matrix);
  }

  _RenderGlassBackdrop(this._image, this._screenSize, this._borderRadius, this._tint, this._lens, this._repaint);

  ui.Image? _image;
  Size _screenSize;
  BorderRadius _borderRadius;
  Color _tint;
  bool _lens;
  Listenable? _repaint;

  final Paint _imagePaint = Paint()
    ..filterQuality = FilterQuality.low
    ..colorFilter = _saturation;
  final Paint _tintPaint = Paint();
  final Paint _basePaint = Paint()..color = const Color(0xFF000000);
  final List<Paint> _lensPaints = [
    for (int c = 0; c < 3; c++)
      Paint()
        ..filterQuality = FilterQuality.low
        ..blendMode = BlendMode.plus
        ..colorFilter = _channels[c],
  ];

  set image(ui.Image? value) {
    if (identical(_image, value)) return;
    _image = value;
    markNeedsPaint();
  }

  set screenSize(Size value) {
    if (_screenSize == value) return;
    _screenSize = value;
    markNeedsPaint();
  }

  set borderRadius(BorderRadius value) {
    if (_borderRadius == value) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  set tint(Color value) {
    if (_tint == value) return;
    _tint = value;
    markNeedsPaint();
  }

  set lens(bool value) {
    if (_lens == value) return;
    _lens = value;
    markNeedsPaint();
  }

  set repaint(Listenable? value) {
    if (identical(_repaint, value)) return;
    if (attached) _repaint?.removeListener(markNeedsPaint);
    _repaint = value;
    if (attached) _repaint?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _repaint?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  // Draws [full] (a rect of the image, possibly beyond its bounds) into [dst], cropping both alike.
  void _drawRegion(Canvas canvas, ui.Image image, Rect full, Rect dst, Paint paint) {
    final src = full.intersect(Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()));
    if (src.isEmpty || full.isEmpty) return;
    final part = Rect.fromLTRB(
      dst.left + (src.left - full.left) / full.width * dst.width,
      dst.top + (src.top - full.top) / full.height * dst.height,
      dst.left + (src.right - full.left) / full.width * dst.width,
      dst.top + (src.bottom - full.top) / full.height * dst.height,
    );
    canvas.drawImageRect(image, src, part, paint);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final dst = offset & size;
    canvas.save();
    canvas.clipRRect(_borderRadius.toRRect(dst));

    final image = _image;
    if (image != null && !_screenSize.isEmpty) {
      // Where this box is on the screen right now (includes scroll offsets and scales).
      final screen = MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size);
      final iw = image.width.toDouble();
      final ih = image.height.toDouble();
      // The wallpaper is BoxFit.cover, centred, over the whole screen.
      final scale = math.max(_screenSize.width / iw, _screenSize.height / ih);
      final dx = (_screenSize.width - iw * scale) / 2;
      final dy = (_screenSize.height - ih * scale) / 2;
      final full = Rect.fromLTRB(
        (screen.left - dx) / scale,
        (screen.top - dy) / scale,
        (screen.right - dx) / scale,
        (screen.bottom - dy) / scale,
      );
      if (_lens) {
        canvas.drawRect(dst, _basePaint);
        for (int c = 0; c < 3; c++) {
          final k = _lensPull * _channelPull[c];
          final region = Rect.fromCenter(center: full.center, width: full.width * (1 - k), height: full.height * (1 - k));
          _drawRegion(canvas, image, region, dst, _lensPaints[c]);
        }
      } else {
        _drawRegion(canvas, image, full, dst, _imagePaint);
      }
    }

    _tintPaint.color = _tint;
    canvas.drawRect(dst, _tintPaint);
    canvas.restore();
  }
}
