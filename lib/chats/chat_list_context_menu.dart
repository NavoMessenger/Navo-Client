//
//  chat_list_context_menu.dart
//
//  Official-style chat list context menu (right-click / long-press): icons,
//  section dividers, and nested mute / folder submenus.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../theme/app_theme.dart';

class ChatContextMenuEntry {
  const ChatContextMenuEntry.action({
    required this.title,
    required this.icon,
    this.onTap,
    this.id,
    this.destructive = false,
    this.selected = false,
    this.hasSubmenu = false,
  }) : isDivider = false;

  const ChatContextMenuEntry.divider()
    : title = '',
      icon = null,
      onTap = null,
      id = null,
      destructive = false,
      selected = false,
      hasSubmenu = false,
      isDivider = true;

  final String title;
  final AppIconData? icon;
  final VoidCallback? onTap;
  final String? id;
  final bool destructive;
  final bool selected;
  final bool hasSubmenu;
  final bool isDivider;
}

class ChatListContextMenuOverlay extends StatefulWidget {
  const ChatListContextMenuOverlay({
    super.key,
    required this.position,
    required this.entries,
    required this.onDismiss,
    this.submenuBuilder,
  });

  final Offset position;
  final List<ChatContextMenuEntry> entries;
  final VoidCallback onDismiss;

  /// When an entry with [ChatContextMenuEntry.hasSubmenu] is tapped, builds
  /// the nested entries (e.g. mute durations / folders).
  final List<ChatContextMenuEntry> Function(ChatContextMenuEntry entry)?
  submenuBuilder;

  @override
  State<ChatListContextMenuOverlay> createState() =>
      _ChatListContextMenuOverlayState();
}

class _ChatListContextMenuOverlayState
    extends State<ChatListContextMenuOverlay> {
  static const double _menuWidth = 260;
  static const double _rowH = 44;
  static const double _dividerH = 9;

  List<ChatContextMenuEntry>? _submenu;
  Offset? _submenuAnchor;
  final _menuFocus = FocusScopeNode(debugLabel: 'Chat actions');
  late final FocusNode? _previousFocus = FocusManager.instance.primaryFocus;

  @override
  void initState() {
    super.initState();
    final previous = _previousFocus;
    if (isDesktopPlatform && previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _menuFocus.nextFocus();
      });
    }
  }

  @override
  void dispose() {
    final previous = _previousFocus;
    if (_menuFocus.hasFocus && previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (previous.context?.mounted ?? false) previous.requestFocus();
      });
    }
    _menuFocus.dispose();
    super.dispose();
  }

  void _back() {
    if (_submenu == null) {
      widget.onDismiss();
      return;
    }
    setState(() {
      _submenu = null;
      _submenuAnchor = null;
    });
  }

  double _menuHeight(List<ChatContextMenuEntry> entries) {
    var h = 8.0;
    for (final e in entries) {
      h += e.isDivider ? _dividerH : _rowH;
    }
    return h;
  }

  @override
  Widget build(BuildContext context) {
    return EscDismissible(
      onEscape: _back,
      child: FocusScope(
        node: _menuFocus,
        autofocus: isDesktopPlatform,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowDown) {
            FocusManager.instance.primaryFocus?.nextFocus();
          } else if (key == LogicalKeyboardKey.arrowUp) {
            FocusManager.instance.primaryFocus?.previousFocus();
          } else if (key == LogicalKeyboardKey.arrowLeft && _submenu != null) {
            _back();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = _menuHeight(widget.entries);
            // 底部安全区 + tab 栏占位：外壳已注入到 MediaQuery.padding.bottom
            // （桌面端为 0）。菜单夹取必须避开它，否则会被底部 tab 菜单遮住。
            final bottomInset = MediaQuery.paddingOf(context).bottom;
            final availableHeight = math.max(
              0.0,
              constraints.maxHeight - bottomInset - 16,
            );
            final visibleHeight = math.min(height, availableHeight);
            final width = math.min(
              _menuWidth,
              math.max(0.0, constraints.maxWidth - 16),
            );
            final maxLeft = math.max(8.0, constraints.maxWidth - width - 8);
            final maxTop = math.max(
              8.0,
              constraints.maxHeight - visibleHeight - 8 - bottomInset,
            );
            final left = widget.position.dx.clamp(8.0, maxLeft);
            final top = widget.position.dy.clamp(8.0, maxTop);

            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    onSecondaryTap: widget.onDismiss,
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ),
                Positioned(
                  left: left,
                  top: top,
                  width: width,
                  height: visibleHeight,
                  child: _menuPanel(widget.entries, onEntryTap: _onRootTap),
                ),
                if (_submenu != null && _submenuAnchor != null)
                  Positioned(
                    left: () {
                      final subW = math.min(
                        _menuWidth,
                        math.max(0.0, constraints.maxWidth - 16),
                      );
                      final preferRight = _submenuAnchor!.dx + subW + 8;
                      final x = preferRight <= constraints.maxWidth
                          ? _submenuAnchor!.dx
                          : math.max(8.0, left - subW - 4);
                      return x
                          .clamp(
                            8.0,
                            math.max(8.0, constraints.maxWidth - subW - 8),
                          )
                          .toDouble();
                    }(),
                    top: () {
                      final subH = _menuHeight(_submenu!);
                      final visibleSubH = math.min(subH, availableHeight);
                      return _submenuAnchor!.dy
                          .clamp(
                            8.0,
                            math.max(
                              8.0,
                              constraints.maxHeight -
                                  visibleSubH -
                                  8 -
                                  bottomInset,
                            ),
                          )
                          .toDouble();
                    }(),
                    width: math.min(
                      _menuWidth,
                      math.max(0.0, constraints.maxWidth - 16),
                    ),
                    height: math.min(_menuHeight(_submenu!), availableHeight),
                    child: _menuPanel(
                      _submenu!,
                      enableBlur: false,
                      onEntryTap: (entry) {
                        widget.onDismiss();
                        entry.onTap?.call();
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _onRootTap(ChatContextMenuEntry entry) {
    if (entry.hasSubmenu) {
      final builder = widget.submenuBuilder;
      if (builder == null) return;
      final items = builder(entry);
      if (items.isEmpty) return;
      setState(() {
        _submenu = items;
        // Anchor nested menu to the right of the root panel near the row.
        _submenuAnchor = Offset(
          widget.position.dx + _menuWidth - 8,
          widget.position.dy + 40,
        );
      });
      return;
    }
    widget.onDismiss();
    entry.onTap?.call();
  }

  Widget _menuPanel(
    List<ChatContextMenuEntry> entries, {
    required void Function(ChatContextMenuEntry entry) onEntryTap,
    bool enableBlur = true,
  }) {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.overlay,
      blur: GlassBlur.regular,
      enableBlur: enableBlur,
      showShadow: true,
      borderRadius: BorderRadius.circular(AppRadius.card),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SingleChildScrollView(
        primary: false,
        physics: const ClampingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in entries)
              if (entry.isDivider)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Divider(
                    height: 1,
                    thickness: AppMetric.divider,
                    color: surfaceBorder(context).withValues(alpha: 0.55),
                  ),
                )
              else
                DesktopClickable(
                  onTap: () => onEntryTap(entry),
                  borderRadius: BorderRadius.circular(AppRadius.small),
                  hoverColor: c.hover.withValues(alpha: 0.35),
                  child: SizedBox(
                    height: _rowH,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          if (entry.icon != null)
                            AppIcon(
                              entry.icon!,
                              size: 18,
                              color: entry.destructive
                                  ? context.colors.danger
                                  : c.textSecondary,
                            ),
                          if (entry.icon != null) const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              entry.title.l10n(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.body(
                                entry.destructive
                                    ? context.colors.danger
                                    : c.textPrimary,
                              ),
                            ),
                          ),
                          if (entry.selected)
                            AppIcon(
                              HeroAppIcons.check,
                              size: 16,
                              color: context.colors.action,
                            ),
                          if (entry.hasSubmenu)
                            AppIcon(
                              HeroAppIcons.next(context),
                              size: 16,
                              color: c.textTertiary,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
