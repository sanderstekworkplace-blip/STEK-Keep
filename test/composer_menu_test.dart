import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keep/composer_menu.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final width in [390.0, 1100.0]) {
    testWidgets('Composer menu and Models at width $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = TextEditingController(text: '*waves*');
      addTearDown(draft.dispose);
      var directing = false;
      var openedModel = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: StatefulBuilder(
                builder: (context, update) => ComposerMenu(
                  draft: draft,
                  directing: directing,
                  toggleMode: () => update(() => directing = !directing),
                  acceptsImages: true,
                  attachDocument: () {},
                  attachPicture: () {},
                  addAside: () {},
                  screens: {
                    'figure.actor': () async {
                      openedModel = true;
                    },
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final plus = find.byTooltip('Composer menu');
      final mode = find.text('Director mode');
      expect(mode, findsNothing);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(find.text('Attach a picture'), findsOneWidget);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      expect(directing, isTrue);
      expect(mode, findsNothing);
      expect(draft.text, '*waves*');
      await tester.tap(plus);
      await tester.pumpAndSettle();
      final models = find.text('Models');
      if (width < 600) {
        await tester.tap(models);
        await tester.pumpAndSettle();
        expect(mode, findsNothing);
        expect(find.text('Actor model'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(mode, findsOneWidget);
        await tester.tap(models);
      } else {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(models));
      }
      await tester.pumpAndSettle();
      expect(find.text('Actor model'), findsOneWidget);
      await tester.tap(find.text('Actor model'));
      await tester.pumpAndSettle();
      expect(openedModel, isTrue);
      expect(mode, findsNothing);
    });
  }
}
