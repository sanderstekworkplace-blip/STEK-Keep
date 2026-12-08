import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/portrait_crop.dart';
import 'package:keep/vault.dart';

void main() {
  const wide = Size(1600, 900), upright = Size(900, 1600);
  double shown(Size source, Rect crop) =>
      source.aspectRatio * crop.width / crop.height;

  test('a shape is the largest rectangle of that shape inside the photo', () {
    for (final source in [wide, upright, const Size(1000, 1000)]) {
      for (final shape in cropShapes(source).skip(1)) {
        final crop = shapedCrop(source, fullPortrait, shape);
        expect(shown(source, crop), closeTo(shape.aspect, 1e-9));
        expect(crop.left >= 0 && crop.top >= 0, isTrue);
        expect(crop.right <= 1 && crop.bottom <= 1, isTrue);
        expect(crop.width == 1 || crop.height == 1, isTrue);
        expect(cropShape(source, crop), shape);
      }
    }
  });

  test('a wide photo takes a tall shape from its middle', () {
    final crop = shapedCrop(wide, fullPortrait, CropShape.tall);
    expect(crop.top, 0);
    expect(crop.height, 1);
    expect(crop.center.dx, closeTo(.5, 1e-9));
    expect(crop.width, closeTo(2 / 3 / (16 / 9), 1e-9));
  });

  test('a new shape stays on what the crop showed, inside the photo', () {
    const left = Rect.fromLTRB(0, .2, .3, .5);
    final crop = shapedCrop(wide, left, CropShape.square);
    expect(crop.left, 0);
    expect(crop.height, 1);
    expect(shown(wide, crop), closeTo(1, 1e-9));
    const right = Rect.fromLTRB(.8, 0, 1, 1);
    expect(shapedCrop(wide, right, CropShape.medium).right, closeTo(1, 1e-9));
  });

  test('Original is the whole photo and names every crop of its shape', () {
    expect(
      shapedCrop(wide, const Rect.fromLTRB(0, 0, .3, 1), CropShape.original),
      fullPortrait,
    );
    expect(cropShape(wide, fullPortrait), CropShape.original);
    expect(
      cropShape(wide, const Rect.fromLTRB(.1, .2, .6, .7)),
      CropShape.original,
    );
    expect(cropShape(wide, const Rect.fromLTRB(0, 0, .9, .5)), isNull);
  });

  test('a shape equal to the photo is offered once, as Original', () {
    expect(cropShapes(const Size(800, 800)), isNot(contains(CropShape.square)));
    expect(
      cropShapes(const Size(800, 1000)),
      isNot(contains(CropShape.medium)),
    );
    expect(cropShapes(wide), CropShape.values);
  });
}
