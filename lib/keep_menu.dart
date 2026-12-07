import 'package:material_ui/material_ui.dart';
import 'appearance.dart';

sealed class KeepMenuEntry {
  const KeepMenuEntry(this.label, this.icon);
  final String label;
  final IconData icon;
}

class KeepMenuAction extends KeepMenuEntry {
  const KeepMenuAction(
    super.label,
    super.icon,
    this.run, {
    this.id,
    this.shortcut,
    this.toggled,
  });
  final VoidCallback? run;
  final String? id, shortcut;
  final bool? toggled;
}

class KeepSubmenu extends KeepMenuEntry {
  const KeepSubmenu(super.label, super.icon, this.actions);
  final List<KeepMenuAction> actions;
}

/// Each section is a group of adjacent rows. Submenus fly out when space
/// permits and use the same panel with a Back row on compact screens.
class KeepMenu extends StatefulWidget {
  const KeepMenu({
    required this.tooltip,
    required this.icon,
    required this.sections,
    this.id,
    this.enabled = true,
    super.key,
  });
  final String tooltip;
  final Widget icon;
  final List<List<KeepMenuEntry>> sections;
  final String? id;
  final bool enabled;

  @override
  State<KeepMenu> createState() => _KeepMenuState();
}

class _KeepMenuState extends State<KeepMenu> {
  final menu = MenuController();
  final anchorFocus = FocusNode();
  String? submenu;
  bool open = false;

  void back() {
    if (submenu == null) {
      menu.close();
    } else {
      setState(() => submenu = null);
    }
  }

  @override
  void dispose() {
    anchorFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact =
        MediaQuery.sizeOf(context).width < 600 ||
        MediaQuery.textScalerOf(context).scale(16) > 22;
    final panel = MenuStyle(
      backgroundColor: const WidgetStatePropertyAll(Color(0xff262526)),
      shadowColor: const WidgetStatePropertyAll(Color(0x66000000)),
      elevation: const WidgetStatePropertyAll(7),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(7)),
      minimumSize: const WidgetStatePropertyAll(Size(242, 0)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(19),
          side: const BorderSide(color: Color(0x14ffffff)),
        ),
      ),
    );
    final row = ButtonStyle(
      visualDensity: VisualDensity.standard,
      minimumSize: WidgetStatePropertyAll(Size(0, compact ? 48 : 40)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12),
      ),
    );
    final separator = Divider(
      height: 13,
      indent: 12,
      endIndent: 12,
      thickness: 1 / MediaQuery.devicePixelRatioOf(context),
      color: const Color(0x17ffffff),
    );
    Widget action(KeepMenuAction item) {
      final button = MenuItemButton(
        style: row,
        leadingIcon: item.toggled == true
            ? const Icon(
                Icons.check_rounded,
                size: 19,
                color: Color(0xffd7bd68),
              )
            : Icon(item.icon, size: 19),
        trailingIcon: compact || item.shortcut == null
            ? null
            : Padding(
                padding: const EdgeInsetsDirectional.only(start: 18),
                child: Text(
                  item.shortcut!,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
        onPressed: item.run,
        child: Text(item.label),
      );
      return identifiedControl(
        item.id,
        item.toggled == null
            ? button
            : Semantics(toggled: item.toggled, child: button),
      );
    }

    Widget branch(KeepSubmenu group) {
      final icon = Icon(group.icon, size: 19);
      return compact
          ? MenuItemButton(
              style: row,
              leadingIcon: icon,
              trailingIcon: const Icon(Icons.chevron_right),
              closeOnActivate: false,
              onPressed: () => setState(() => submenu = group.label),
              child: Text(group.label),
            )
          : SubmenuButton(
              style: row,
              menuStyle: panel,
              alignmentOffset: const Offset(13, 0),
              clipBehavior: Clip.antiAlias,
              submenuIcon: const WidgetStatePropertyAll(
                Icon(Icons.chevron_right_rounded, size: 18),
              ),
              leadingIcon: icon,
              menuChildren: group.actions.map(action).toList(),
              child: Text(group.label),
            );
    }

    final sections = widget.sections.where((entries) => entries.isNotEmpty);
    final current = compact && submenu != null
        ? sections
              .expand((entries) => entries)
              .whereType<KeepSubmenu>()
              .where((entry) => entry.label == submenu)
              .firstOrNull
        : null;
    return PopScope(
      canPop: !open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && open) back();
      },
      child: MenuAnchor(
        controller: menu,
        childFocusNode: anchorFocus,
        alignmentOffset: const Offset(0, 7),
        style: panel,
        clipBehavior: Clip.antiAlias,
        consumeOutsideTap: true,
        onOpen: () => setState(() => open = true),
        onClose: () => setState(() {
          open = false;
          submenu = null;
        }),
        menuChildren: [
          if (current != null) ...[
            MenuItemButton(
              style: row,
              leadingIcon: const Icon(Icons.arrow_back, size: 19),
              semanticsLabel: 'Back to ${widget.tooltip.toLowerCase()}',
              closeOnActivate: false,
              onPressed: back,
              child: Text(current.label),
            ),
            separator,
            ...current.actions.map(action),
          ] else
            for (final (i, entries) in sections.indexed) ...[
              if (i != 0) separator,
              for (final entry in entries)
                switch (entry) {
                  KeepMenuAction() => action(entry),
                  KeepSubmenu() => branch(entry),
                },
            ],
        ],
        builder: (context, controller, _) => identifiedControl(
          widget.id,
          IconButton(
            focusNode: anchorFocus,
            tooltip: widget.tooltip,
            icon: widget.icon,
            onPressed: !widget.enabled
                ? null
                : controller.isOpen
                ? controller.close
                : controller.open,
          ),
        ),
      ),
    );
  }
}
