import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../theme/stock_theme.dart';
import 'stock_widgets.dart';

class StockAppBar extends StatelessWidget implements PreferredSizeWidget {
  const StockAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;
  @override
  Size get preferredSize => const Size.fromHeight(72);
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? const Color(0xff173e38) : StockColors.emerald;
    const foreground = Colors.white;
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 72,
      leadingWidth: 60,
      titleSpacing: 0,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: background,
      foregroundColor: foreground,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
      ),
      leading: Center(
        child: onBack != null
            ? IconButton(
                tooltip: 'رجوع',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded),
                style: IconButton.styleFrom(
                  foregroundColor: foreground,
                  backgroundColor: foreground.withValues(alpha: .1),
                ),
              )
            : const BrandMark(size: 34, light: true),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: foreground,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  color: foreground.withValues(alpha: .78),
                ),
              ),
            ),
        ],
      ),
      actionsIconTheme: const IconThemeData(color: foreground, size: 22),
      actions: [
        for (final action in actions)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: action,
          ),
        const SizedBox(width: 8),
      ],
    );
  }
}
