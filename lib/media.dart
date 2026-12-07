import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'portrait_crop.dart';
import 'vault.dart';

Future<FigurePhoto?> pickFigurePhoto() async {
  final image = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(
        label: 'Photos',
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
        mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
      ),
    ],
  );
  if (image == null) return null;
  // The album keeps the original for export and zoom. Bound it so every
  // Figure stays exportable as an editable card and syncable as one object.
  if (await image.length() > 32 * 1024 * 1024) {
    throw const FormatException(
      'Choose a photo under 32 MB. Larger images cannot travel with a Figure.',
    );
  }
  final bytes = await image.readAsBytes();
  if (bytes.length > 32 * 1024 * 1024) {
    throw const FormatException('The photo grew past 32 MB.');
  }
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: 128,
    targetHeight: 128,
    allowUpscaling: false,
  );
  try {
    (await codec.getNextFrame()).image.dispose();
  } finally {
    codec.dispose();
  }
  return (name: image.name, bytes: bytes);
}

class AlbumPage extends StatefulWidget {
  final Vault vault;
  final Figure figure;
  const AlbumPage(this.vault, this.figure, {super.key});
  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> with PageOperation<AlbumPage> {
  late final photos = widget.vault.db.watch(
    'SELECT a.id,a.name,a.id=f.portrait AS selected FROM assets a JOIN figures f ON f.id=a.figure WHERE a.figure=? AND a.kind=? ORDER BY a.rowid',
    parameters: [widget.figure.id, 'photo'],
  );
  Future<void> add() => run('Adding photo', () async {
    final photo = await pickFigurePhoto();
    if (photo != null && mounted) {
      await widget.vault.db.writeTransaction(
        (tx) => Vault.insertPhoto(tx, widget.figure.id, photo),
      );
    }
  });

  Future<void> delete(String id) => run('Deleting photo', () async {
    if (!await confirm(context, 'Delete this photo?')) return;
    await widget.vault.db.writeTransaction((tx) async {
      // Pick a replacement only when deleting the current portrait. Doing this
      // before the delete preserves the album order and avoids clearing a
      // portrait the owner has already switched to.
      await tx.execute(
        "UPDATE figures SET portrait=(SELECT id FROM assets WHERE figure=?1 AND kind='photo' AND id<>?2 ORDER BY rowid LIMIT 1) WHERE id=?1 AND portrait=?2",
        [widget.figure.id, id],
      );
      await tx.execute('DELETE FROM assets WHERE figure=? AND id=?', [
        widget.figure.id,
        id,
      ]);
    });
  });

  Widget photo(Map row) {
    final String id = row['id'], name = row['name'];
    return portraitCard(
      context,
      widget.vault,
      id,
      name,
      onTap: () => widget.vault.db.execute(
        'UPDATE figures SET portrait=? WHERE id=?',
        [id, widget.figure.id],
      ),
      onHold: () => viewPhoto(context, widget.vault, id, name),
      selected: row['selected'] == 1,
      action: actionIcon(
        'Delete photo',
        Icons.delete_outline,
        () => delete(id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(
      title: Text('${widget.figure.name} · Album'),
      actions: [actionIcon('Add photo', Icons.add_photo_alternate, add)],
    ),
    body: Column(
      children: [
        if (problem != null) Text(problem!),
        Expanded(
          child: watchData(
            photos,
            (rows) => rows.isEmpty
                ? const Center(child: Text('No photos yet.'))
                : portraitGrid(rows, photo),
          ),
        ),
      ],
    ),
  );
}

class FigureGallery extends StatelessWidget {
  final Vault vault;
  final List<Figure> figures;
  final ValueChanged<Figure> onOpen, onEdit;

  const FigureGallery({
    super.key,
    required this.vault,
    required this.figures,
    required this.onOpen,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      Widget edit(Figure f) =>
          actionIcon('Edit ${f.label}', Icons.edit_outlined, () => onEdit(f));
      final phone =
          Platform.isAndroid && MediaQuery.sizeOf(context).shortestSide < 600;
      if (phone || box.maxWidth < 720) {
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: figures.length,
          itemBuilder: (_, index) {
            final f = figures[index];
            return Card(
              child: ListTile(
                leading: SizedBox.square(
                  dimension: 44,
                  child: _thumbnail(context, vault, f.portrait, f.label, 44),
                ),
                title: Text(f.label),
                onTap: () => onOpen(f),
                trailing: edit(f),
              ),
            );
          },
        );
      }
      return portraitGrid(
        figures,
        (f) => portraitCard(
          context,
          vault,
          f.portrait,
          f.label,
          onTap: () => onOpen(f),
          action: edit(f),
          cornerAction: true,
        ),
        grid: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: 280,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
        ),
      );
    },
  );
}

Widget portraitGrid<T>(
  List<T> items,
  Widget Function(T) tile, {
  SliverGridDelegate grid = const SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 240,
    mainAxisExtent: 228,
    mainAxisSpacing: 8,
    crossAxisSpacing: 8,
  ),
}) => GridView.builder(
  padding: const EdgeInsets.all(12),
  gridDelegate: grid,
  itemCount: items.length,
  itemBuilder: (_, index) => tile(items[index]),
);

Widget _thumbnail(
  BuildContext context,
  Vault vault,
  String? id,
  String name,
  double width,
) => id == null
    ? Center(
        child: ExcludeSemantics(
          child: Text(
            name.characters.firstOrNull ?? '·',
            style: heading.copyWith(
              fontSize: width < 48 ? 24 : 48,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      )
    : AssetImageView(vault, id, width: width, fit: BoxFit.cover);

Widget portraitCard(
  BuildContext context,
  Vault vault,
  String? id,
  String name, {
  required VoidCallback onTap,
  VoidCallback? onHold,
  required Widget action,
  bool selected = false,
  bool cornerAction = false,
}) => Card(
  clipBehavior: Clip.antiAlias,
  child: InkWell(
    onTap: onTap,
    onLongPress: onHold,
    child: formSection([
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _thumbnail(context, vault, id, name, 240),
            if (cornerAction)
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: Material(
                  shape: const CircleBorder(),
                  color: Theme.of(context).colorScheme.surface,
                  child: action,
                ),
              ),
          ],
        ),
      ),
      ListTile(
        title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: selected ? const Text('Portrait') : null,
        selected: selected,
        trailing: cornerAction ? null : action,
      ),
    ], align: CrossAxisAlignment.stretch),
  ),
);

Future<void> viewPhoto(
  BuildContext context,
  Vault vault,
  String id,
  String title,
) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (c) => Scaffold(
      appBar: PageBar(
        title: Text(title),
        actions: [
          actionIcon('Crop portrait', Icons.crop, () => _crop(c, vault, id)),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (_, box) => InteractiveViewer(
            child: SizedBox.expand(
              child: AssetImageView(vault, id, width: box.maxWidth, full: true),
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _crop(BuildContext c, Vault vault, String id) async {
  try {
    final row = await vault.db.getOptional(
      "SELECT body FROM assets WHERE id=? AND kind='photo'",
      [id],
    );
    final crops = await vault.portraitCrops(id);
    if (!c.mounted || row == null) return;
    final edited = await editPortraitCrop(c, row['body'], crops);
    if (edited != null) await vault.savePortraitCrops(id, edited);
  } catch (e) {
    if (c.mounted) notify(c, e);
  }
}

// Preserve the original photo independently of presentation. Crop variants
// select different normalized rectangles of those same bytes; neither layout
// changes nor a crop edit should replace the original asset. The persisted
// rectangles can travel to the other platform; the locally chosen placement
// and divider size belong to the current device's UI.
class AssetImageView extends StatefulWidget {
  final Vault vault;
  final String id;
  final double width;
  final BoxFit fit;
  final Widget Function(double aspect, Widget image)? frame;
  final bool full;
  final PortraitVariant? variant;
  const AssetImageView(
    this.vault,
    this.id, {
    super.key,
    required this.width,
    this.fit = BoxFit.contain,
    this.full = false,
    this.variant,
    this.frame,
  });
  @override
  State<AssetImageView> createState() => _AssetImageViewState();
}

const _unavailable = Icon(
  Icons.broken_image_outlined,
  semanticLabel: 'Image unavailable',
);

class _AssetImageViewState extends State<AssetImageView> {
  late var load = read();
  late var cropStream = widget.vault.watchPortraitCrops(widget.id);
  Future<({Uint8List bytes, Size size})?> read() async {
    final row = await widget.vault.db.getOptional(
      'SELECT body FROM assets WHERE id=?',
      [widget.id],
    );
    if (row == null) return null;
    final bytes = row['body'] as Uint8List;
    // The vault keeps the original for export and zoom. Read the encoded
    // dimensions to choose a display-sized decode for each surface. A thumbnail
    // grid otherwise retains full-resolution images for every visible cell.
    return (bytes: bytes, size: await photoSize(bytes));
  }

  @override
  void didUpdateWidget(AssetImageView old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.vault != widget.vault) {
      load = read();
      cropStream = widget.vault.watchPortraitCrops(widget.id);
    }
  }

  @override
  Widget build(BuildContext context) => widget.variant == null
      ? imageView(null)
      : StreamBuilder(
          key: ValueKey((widget.vault, widget.id)),
          stream: cropStream,
          builder: (_, state) {
            final crop = state.data?[widget.variant];
            return imageView(crop == fullPortrait ? null : crop);
          },
        );

  Widget imageView(Rect? crop) => FutureBuilder(
    key: ValueKey((widget.vault, widget.id)),
    future: load,
    builder: (_, s) {
      final image = s.data;
      final source = image?.size ?? Size.zero;
      final c = crop ?? fullPortrait;
      final region = Size(source.width * c.width, source.height * c.height);
      final picture = s.hasError
          ? _unavailable
          : image == null
          ? SizedBox(width: widget.width)
          : LayoutBuilder(
              builder: (context, box) =>
                  fitted(context, box, image.bytes, source, region, crop),
            );
      final aspect = image == null
          ? (s.hasError ? 1.0 : 0.0)
          : region.aspectRatio;
      return widget.frame?.call(aspect, picture) ?? picture;
    },
  );

  Widget fitted(
    BuildContext context,
    BoxConstraints box,
    Uint8List bytes,
    Size source,
    Size region,
    Rect? crop,
  ) {
    final target = Size(
      box.constrainWidth(widget.width),
      box.hasBoundedHeight ? box.maxHeight : source.height,
    );
    final fitted = applyBoxFit(
      crop == null ? widget.fit : BoxFit.contain,
      region,
      target,
    );
    final scale = widget.full
        ? 1.0
        : fitted.destination.width /
              math.max(1.0, fitted.source.width) *
              MediaQuery.devicePixelRatioOf(context);
    final longest = source.longestSide.toInt();
    final pixels = math.min(
      longest,
      ((longest * scale / 128).ceil().clamp(1, 32)) * 128,
    );
    final picture = Image.memory(
      bytes,
      fit: crop == null ? widget.fit : BoxFit.fill,
      alignment: portraitAlignment,
      cacheWidth: source.aspectRatio >= 1 ? pixels : null,
      cacheHeight: source.aspectRatio < 1 ? pixels : null,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => _unavailable,
    );
    // Round the actual image rectangle, including when it fits inside a
    // wider tile or a cropped view has side gutters.
    return Align(
      alignment: crop == null ? portraitAlignment : Alignment.center,
      child: SizedBox.fromSize(
        size: fitted.destination,
        child: ClipRRect(
          borderRadius: portraitCorners,
          child: crop == null
              ? picture
              : positionPortrait(picture, fitted.destination, crop),
        ),
      ),
    );
  }
}

class RoomPortrait extends StatelessWidget {
  final Vault vault;
  final Figure figure;
  final ValueNotifier<double> share;
  final VoidCallback chooseSize, saveSize;
  final String placement;
  final bool fitEntire;
  final Widget conversation;
  final Widget? thought, phoneBar;
  const RoomPortrait(
    this.vault,
    this.figure,
    this.share,
    this.chooseSize,
    this.saveSize,
    this.conversation, {
    this.thought,
    this.phoneBar,
    required this.placement,
    required this.fitEntire,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final id = figure.portrait;
    Widget frame(double aspect, Widget picture) => LayoutBuilder(
      builder: (_, box) => ValueListenableBuilder<double>(
        valueListenable: share,
        child: conversation,
        builder: (context, fraction, room) =>
            layout(context, box, fraction, aspect, picture, room!),
      ),
    );
    return id == null
        ? frame(0, const SizedBox.shrink())
        : AssetImageView(
            vault,
            id,
            width: double.infinity,
            fit: fitEntire ? BoxFit.contain : BoxFit.cover,
            variant: portraitVariant(context),
            frame: frame,
          );
  }

  Widget layout(
    BuildContext context,
    BoxConstraints box,
    double fraction,
    double aspect,
    Widget picture,
    Widget room,
  ) {
    final phone = phoneBar != null;
    final width = box.maxWidth, height = box.maxHeight;
    final shortLandscape =
        Platform.isAndroid && width >= 500 && height < 420 && width > height;
    // Standard widescreen artwork fits a banner. Narrower crops leave the
    // full height to the conversation.
    final beside =
        !phone &&
        (placement == 'Side' ||
            (placement == 'Auto' && (aspect < 16 / 9 || shortLandscape)));
    final imageWidth = math.max(0.0, width - 8);
    // Frame faces nearly square and give wide artwork its natural width.
    final axis = phone
        ? imageWidth / math.max(portraitPhoneAspect, aspect) / balancedPortrait
        : beside
        ? width
        : height;
    // Aspect 0 means no portrait, or one still loading. The keyboard releases
    // the portrait's space to the conversation while the owner writes.
    final shown =
        aspect > 0 &&
        fraction > 0 &&
        (beside ? width >= 200 && height >= 96 : height >= 210) &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    // Reserve reading room and the drag handle before fitting the source.
    final maxSide = width - math.min(400.0, width * .7) - 14;
    final banner = phone ? axis * fraction : height * fraction - 2;
    final maxBanner = phone ? height * .46 : height - 152;
    final slot = beside
        ? Size(
            math.max(0, math.min(width * fraction, maxSide) - 8),
            math.max(0, height - 2),
          )
        : Size(imageWidth, math.max(0, math.min(banner, maxBanner)));
    final photo = beside || fitEntire
        ? applyBoxFit(BoxFit.contain, Size(aspect, 1), slot).destination
        : phone
        ? slot
        : Size(slot.width, math.min(slot.height, slot.width / aspect));
    void drag(double delta) =>
        share.value = (share.value + delta / axis).clamp(.2, .55);
    return Flex(
      direction: beside ? Axis.horizontal : Axis.vertical,
      crossAxisAlignment: beside
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      children: [
        if (shown)
          Container(
            margin: const EdgeInsets.fromLTRB(4, 2, 4, 0),
            alignment: beside ? Alignment.topLeft : Alignment.topCenter,
            width: beside ? photo.width : null,
            height: photo.height,
            child: SizedBox.fromSize(
              size: photo,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Semantics(
                    button: true,
                    label: 'View ${figure.name}’s portrait',
                    child: GestureDetector(
                      onTap: () => viewPhoto(
                        context,
                        vault,
                        figure.portrait!,
                        figure.name,
                      ),
                      behavior: HitTestBehavior.opaque,
                      child: RepaintBoundary(child: picture),
                    ),
                  ),
                  if (thought != null)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: thought,
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (phone)
          SafeArea(
            top: !shown,
            bottom: false,
            child: GestureDetector(
              excludeFromSemantics: true,
              onVerticalDragUpdate: shown ? (d) => drag(d.delta.dy) : null,
              onVerticalDragEnd: shown ? (_) => saveSize() : null,
              child: phoneBar,
            ),
          )
        else if (shown)
          MouseRegion(
            cursor: beside
                ? SystemMouseCursors.resizeColumn
                : SystemMouseCursors.resizeRow,
            child: Semantics(
              button: true,
              label: 'Portrait size',
              value: '${(fraction * 100).round()} percent',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: chooseSize,
                onPanUpdate: (d) => drag(beside ? d.delta.dx : d.delta.dy),
                onPanEnd: (_) => saveSize(),
                child: Container(
                  width: beside ? 14 : null,
                  height: beside ? photo.height + 2 : 16,
                  alignment: Alignment.center,
                  child: Container(
                    width: beside ? 3 : 44,
                    height: beside ? 44 : 3,
                    decoration: const BoxDecoration(
                      color: muted,
                      borderRadius: curve,
                    ),
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          // When the Galaxy keyboard displaced the portrait, recreating this
          // subtree dropped composer focus mid-word. Keep its element as
          // the surrounding portrait and controls enter or leave the Flex.
          key: const ValueKey('writing'),
          child: Column(
            children: [
              if (!shown && thought != null) thought!,
              Expanded(child: room),
            ],
          ),
        ),
      ],
    );
  }
}
