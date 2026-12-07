import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'vault.dart';

PortraitVariant portraitVariant(BuildContext context) {
  if (!Platform.isAndroid) return PortraitVariant.desktop;
  return MediaQuery.orientationOf(context) == Orientation.portrait
      ? PortraitVariant.mobilePortrait
      : PortraitVariant.mobileLandscape;
}

Future<Size> photoSize(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final header = await ui.ImageDescriptor.encoded(buffer);
    final size = Size(header.width.toDouble(), header.height.toDouble());
    header.dispose();
    return size;
  } finally {
    buffer.dispose();
  }
}

Widget positionPortrait(Widget photo, Size viewport, Rect crop) {
  final width = viewport.width / crop.width;
  final height = viewport.height / crop.height;
  return Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: -crop.left * width,
        top: -crop.top * height,
        width: width,
        height: height,
        child: photo,
      ),
    ],
  );
}

Future<Map<PortraitVariant, Rect>?> editPortraitCrop(
  BuildContext context,
  Uint8List bytes,
  Map<PortraitVariant, Rect> original,
) async {
  final source = await photoSize(bytes);
  if (!context.mounted) return null;
  return openPage(context, _CropPage(bytes, source, original));
}

// Crop origin and extent are relative to the original image. Editing desktop,
// upright phone and landscape crops independently prevents one display's aspect
// ratio from rewriting another. Reset means the full-image rectangle, not
// deletion of a crop row (a synced deletion would have terminal semantics).
class _CropPage extends StatefulWidget {
  final Uint8List bytes;
  final Size source;
  final Map<PortraitVariant, Rect> original;
  const _CropPage(this.bytes, this.source, this.original);

  @override
  State<_CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<_CropPage> {
  // First read during build, when the route's orientation is known.
  late var variant = portraitVariant(context);
  final changes = <PortraitVariant, Rect>{};
  ({Offset focal, double scale, int pointers})? gesture;
  late final preview = Image.memory(
    widget.bytes,
    cacheWidth: widget.source.width >= widget.source.height ? 1024 : null,
    cacheHeight: widget.source.height > widget.source.width ? 1024 : null,
    fit: BoxFit.fill,
  );
  Rect get saved => widget.original[variant] ?? fullPortrait;
  Rect get crop => changes[variant] ?? saved;
  Rect get visible {
    // Keep an existing crop's shape. A new mobile portrait starts in the
    // same near-square framing used by the upright conversation.
    if (crop != fullPortrait || variant != PortraitVariant.mobilePortrait) {
      return crop;
    }
    return portraitAlignment.inscribe(
      Size(1, math.min(1, widget.source.aspectRatio / portraitPhoneAspect)),
      fullPortrait,
    );
  }

  void change(Rect next) => setState(() {
    if (sameCrop(next, saved)) {
      changes.remove(variant);
    } else {
      changes[variant] = next;
    }
  });

  // Floating-point residue at the zoom limit is not a crop edit.
  bool sameCrop(Rect a, Rect b) =>
      (a.topLeft - b.topLeft).distanceSquared <= 1e-18 &&
      (a.bottomRight - b.bottomRight).distanceSquared <= 1e-18;

  void move(Size frame, Offset from, Offset to, double ratio) {
    // Zoom around the cursor or pinch midpoint. The largest rectangle of
    // this shape fits wholly inside the source, so panning cannot expose gaps.
    final region = visible;
    final largest = math.min(1 / region.width, 1 / region.height);
    final smallest = math.min(largest, .05 / region.shortestSide);
    final scale = ratio.clamp(smallest, largest);
    final w = math.min(1.0, region.width * scale);
    final h = math.min(1.0, region.height * scale);
    final x = (region.left + (from.dx * region.width - to.dx * w) / frame.width)
        .clamp(0.0, 1 - w);
    final y =
        (region.top + (from.dy * region.height - to.dy * h) / frame.height)
            .clamp(0.0, 1 - h);
    final next = Rect.fromLTRB(
      x,
      y,
      math.min(1.0, x + w),
      math.min(1.0, y + h),
    );
    if (!sameCrop(next, region)) change(next);
  }

  Widget viewport(Size available) {
    final region = visible;
    final frame = applyBoxFit(
      BoxFit.contain,
      Size(
        widget.source.width * region.width,
        widget.source.height * region.height,
      ),
      available,
    ).destination;
    if (frame.isEmpty) return const SizedBox.shrink();
    return Center(
      child: SizedBox.fromSize(
        size: frame,
        child: Semantics(
          label: 'Portrait crop',
          hint: Platform.isAndroid
              ? 'Drag to position. Pinch to zoom.'
              : 'Drag to position. Scroll to zoom.',
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
                  move(
                    frame,
                    event.localPosition,
                    event.localPosition,
                    // Windows scales wheel deltas by its scroll-line setting.
                    // Cap a single event so a fast wheel still allows precise
                    // framing, while preserving small trackpad deltas.
                    math.exp(event.scrollDelta.dy.clamp(-120.0, 120.0) / 3300),
                  );
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (event) => gesture = (
                  focal: event.localFocalPoint,
                  scale: 1,
                  pointers: event.pointerCount,
                ),
                onScaleUpdate: (event) {
                  final previous = gesture;
                  if (event.scale <= 0) return;
                  gesture = (
                    focal: event.localFocalPoint,
                    scale: event.scale,
                    pointers: event.pointerCount,
                  );
                  if (previous != null &&
                      previous.pointers == event.pointerCount) {
                    move(
                      frame,
                      previous.focal,
                      event.localFocalPoint,
                      previous.scale / event.scale,
                    );
                  }
                },
                child: ClipRRect(
                  borderRadius: portraitCorners,
                  child: positionPortrait(preview, frame, region),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final landscapePhone =
        portraitVariant(context) == PortraitVariant.mobileLandscape;
    final variants = choiceBand(
      PortraitVariant.values,
      variant,
      (v) => v.label,
      (v) => setState(() => variant = v),
      alignment: landscapePhone ? WrapAlignment.start : WrapAlignment.center,
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      children: [
        actionButton(
          'Reset',
          crop == fullPortrait ? null : () => change(fullPortrait),
        ),
        dialogButton(context, 'Cancel'),
        actionButton(
          'Save',
          changes.isEmpty ? null : () => Navigator.pop(context, changes),
          button: FilledButton.icon,
        ),
      ],
    );
    final canvas = Expanded(
      child: Padding(
        padding: landscapePhone
            ? const EdgeInsets.symmetric(horizontal: 8)
            : const EdgeInsets.all(22),
        child: LayoutBuilder(builder: (_, box) => viewport(box.biggest)),
      ),
    );
    return Scaffold(
      appBar: landscapePhone
          ? null
          : PageBar(title: const Text('Crop portrait')),
      body: SafeArea(
        child: landscapePhone
            ? Row(
                children: [
                  canvas,
                  SizedBox(
                    width: math.min(
                      240,
                      MediaQuery.sizeOf(context).width * .38,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
                      children: [
                        Row(
                          children: [
                            const BackButton(),
                            Expanded(
                              child: Text(
                                'Crop portrait',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                          ],
                        ),
                        variants,
                        const SizedBox(height: controlGap),
                        actions,
                      ],
                    ),
                  ),
                ],
              )
            : Column(
                spacing: controlGap,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: variants,
                  ),
                  canvas,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: SizedBox(width: double.infinity, child: actions),
                  ),
                ],
              ),
      ),
    );
  }
}
