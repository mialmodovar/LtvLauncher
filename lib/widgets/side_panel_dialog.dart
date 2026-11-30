import 'package:flauncher/actions.dart';
import 'package:flauncher/widgets/glass_surface.dart';
import 'package:flutter/material.dart';

class SidePanelDialog extends StatelessWidget {
  final Widget child;
  final double width;
  final bool isRightSide;

  const SidePanelDialog({
    required this.child,
    this.width = 250,
    this.isRightSide = false,
  });

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.horizontal(
      right: isRightSide ? Radius.zero : const Radius.circular(24),
      left: isRightSide ? const Radius.circular(24) : Radius.zero,
    );

    if (isGlassTheme(context)) {
      // Frosted wallpaper with a dark tint so the menus stay readable; no shadow to render.
      return Align(
        alignment: isRightSide ? Alignment.centerRight : Alignment.centerLeft,
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(
            width: width,
            child: GlassSurface(
              borderRadius: borderRadius,
              style: GlassStyle.frosted,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Actions(
                  actions: { BackIntent: BackAction(context) },
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: isRightSide ? Alignment.centerRight : Alignment.centerLeft,
      child: Material(
        color: const Color(0xFF0F0F0F),
        elevation: 24,
        shadowColor: Colors.black,
        borderRadius: borderRadius,
        child: Container(
          width: width,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: Colors.white.withOpacity(0.08),
              width: 1,
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Actions(
            actions: { BackIntent: BackAction(context) },
            child: child,
          ),
        ),
      ),
    );
  }
}
