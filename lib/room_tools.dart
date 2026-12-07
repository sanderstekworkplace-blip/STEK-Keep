import 'dart:async' show FutureOr;
import 'dart:io' show Platform;
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';

typedef RoomAction = ({
  String? controlId,
  String label,
  String detail,
  FutureOr<void> Function() run,
});

class ToolGroup {
  final String id, name;
  final IconData? icon;
  final List<RoomAction> actions;
  final VoidCallback? open;
  const ToolGroup(this.id, this.name, this.icon, this.actions, {this.open});
}

// Return the selected action to the room. Closing this menu first keeps a
// dialog or bottom sheet from dismissing the editor that the action opens. Both
// layouts share this routing contract.
Future<VoidCallback?> showRoomTools(
  BuildContext context,
  List<ToolGroup> groups, {
  String? section,
  bool focusSearch = false,
}) {
  final compact = MediaQuery.sizeOf(context).width < 760;
  final menu = Builder(
    builder: (c) => ToolIndex(
      groups,
      initialSection: section,
      help: false,
      focusSearch: focusSearch,
      choose: (action) => Navigator.pop(c, action),
    ),
  );
  return compact
      ? showModalBottomSheet<VoidCallback>(
          context: context,
          routeSettings: const RouteSettings(name: 'tools'),
          useSafeArea: true,
          isScrollControlled: true,
          builder: (c) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: SafeArea(top: false, child: menu),
          ),
        )
      : dialog<VoidCallback>(
          context,
          (c) => Dialog(
            alignment: Alignment.topCenter,
            insetPadding: EdgeInsets.fromLTRB(
              24,
              MediaQuery.sizeOf(c).height * .18,
              24,
              16,
            ),
            child: SizedBox(width: 500, child: menu),
          ),
          name: 'tools',
        );
}

/// Help articles and room tools share category filtering, keyboard search
/// and selection. A tool returns to its caller before opening another route.
class ToolIndex extends StatefulWidget {
  final List<ToolGroup> groups;
  final String? initialSection;
  final bool help;
  final bool focusSearch;
  final ValueChanged<VoidCallback> choose;
  const ToolIndex(
    this.groups, {
    this.initialSection,
    this.help = true,
    this.focusSearch = false,
    required this.choose,
    super.key,
  });
  @override
  State<ToolIndex> createState() => _ToolIndexState();
}

class _ToolIndexState extends State<ToolIndex> {
  late String? section = widget.initialSection;
  final search = TextEditingController();
  bool get help => widget.help;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void select(String? name) => setState(() {
    section = name;
    if (!help) search.clear();
  });

  @override
  Widget build(BuildContext context) {
    final words = search.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final labels = {for (final g in widget.groups) g.id: g.name};
    final groups = {
      for (final g in widget.groups)
        if (section == null || section == g.id)
          g: [
            for (final a in g.actions)
              if (words.every(
                '${g.name} ${a.label} ${a.detail}'.toLowerCase().contains,
              ))
                a,
          ],
    }..removeWhere((_, matches) => matches.isEmpty);
    final browsing = !help && section == null && words.first.isEmpty;
    final field = identifiedControl(
      help ? 'keep.help.search' : 'keep.tools.search',
      TextField(
        controller: search,
        autofocus: widget.focusSearch || (!help && Platform.isWindows),
        textInputAction: TextInputAction.search,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          final matches = groups.values.expand((items) => items);
          if (!browsing && matches.length == 1) {
            // Enter is a shortcut only for an unambiguous search. The browse
            // view or a list of several matches still needs the owner's
            // selection before running a command.
            widget.choose(matches.single.run);
          }
        },
        decoration: InputDecoration(
          hintText: help
              ? 'Search help articles'
              : section == null
              ? 'Find a tool or Figure'
              : 'Search ${labels[section]!.toLowerCase()}',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: search.text.isEmpty
              ? null
              : actionIcon(
                  'Clear search',
                  Icons.close,
                  () => setState(search.clear),
                ),
        ),
      ),
    );
    Widget tile(RoomAction a, ToolGroup g) {
      final detail = !help && section == null
          ? [g.name, if (a.detail.isNotEmpty) a.detail].join(' · ')
          : a.detail;
      return identifiedControl(
        a.controlId,
        ListTile(
          title: Text(a.label),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail,
                  maxLines: help ? 2 : null,
                  overflow: help ? TextOverflow.ellipsis : null,
                ),
          leading: !help && section == null ? Icon(g.icon) : null,
          trailing: help ? const Icon(Icons.chevron_right) : null,
          onTap: () => widget.choose(a.run),
        ),
      );
    }

    final entries = <Widget>[
      if (browsing)
        for (final g in widget.groups)
          actionRow(
            g.name,
            () => g.open == null ? select(g.id) : widget.choose(g.open!),
            icon: g.icon,
            trailing: const Icon(Icons.chevron_right),
          ),
      if (!browsing && groups.isEmpty)
        Text(help ? 'No matching articles.' : 'No matches'),
      if (!browsing)
        for (final MapEntry(key: group, value: items) in groups.entries)
          if (help) ...[
            Semantics(header: true, child: Text(group.name, style: technical)),
            LayoutBuilder(
              builder: (_, box) => Wrap(
                children: [
                  for (final a in items)
                    SizedBox(
                      width: box.maxWidth >= 600
                          ? box.maxWidth / 2
                          : box.maxWidth,
                      child: tile(a, group),
                    ),
                ],
              ),
            ),
          ] else
            for (final a in items) tile(a, group),
    ];
    if (help) {
      return CustomScrollView(
        slivers: [
          // Search stays addressable while article rows are recycled.
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Keep field guide',
                      style: heading.copyWith(fontSize: 30),
                    ),
                  ),
                  field,
                  choiceBand<String?>(
                    [null, ...labels.keys],
                    section,
                    (id) => labels[id] ?? 'All',
                    select,
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            sliver: SliverList.list(children: entries),
          ),
        ],
      );
    }
    return PopScope<VoidCallback>(
      canPop: section == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) select(null);
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Row(
                children: [
                  if (section != null)
                    const MouseBackButton(tooltip: 'All tools'),
                  Expanded(
                    child: Text(
                      labels[section] ?? 'Room tools',
                      style: heading.copyWith(fontSize: 20),
                    ),
                  ),
                  if (Platform.isWindows && section == null)
                    Text('Ctrl K', style: technical),
                  actionIcon(
                    'Close tools',
                    Icons.close,
                    () => Navigator.pop(context),
                  ),
                ],
              ),
              field,
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: entries,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
