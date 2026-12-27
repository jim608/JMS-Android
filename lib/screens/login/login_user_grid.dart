import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/screens/shared/user_icon.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';

class LoginUserGrid extends StatelessWidget {
  final List<AccountModel> users;
  final bool editMode;
  final ValueChanged<AccountModel>? onPressed;
  final ValueChanged<AccountModel>? onLongPress;

  // Only saved accounts have an order. Public users supplied by a server
  // must never offer drag or accessibility actions on the saved list.
  final ReorderCallback? onReorder;

  const LoginUserGrid({
    this.users = const [],
    this.onPressed,
    this.editMode = false,
    this.onLongPress,
    this.onReorder,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (users.isEmpty) return const SizedBox.shrink();
    final device = AdaptiveLayout.inputDeviceOf(context);
    final lastUsed = device == InputDevice.dPad ? users.reduce((a, b) => a.lastUsed.isAfter(b.lastUsed) ? a : b) : null;
    final style = DefaultTextStyle.of(context).style;
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) * (style.height ?? 1.5);
    // Two lines each for name and server, plus avatar, spacing and padding.
    final extent = math.max(175.0, 88 + 4 * lineHeight.ceilToDouble());
    const gap = 24.0;
    Widget itemBuilder(BuildContext context, int index) {
      final user = users[index];
      final server = user.credentials.serverName;
      return MergeSemantics(
        key: UserIcon.keyFor(user),
        child: Semantics(
          button: true,
          label: [user.name, if (server.isNotEmpty) server].join('\n'),
          hint: editMode ? context.localized.editUser : null,
          child: FocusButton(
            autoFocus: identical(user, lastUsed),
            onTap: () => editMode ? onLongPress?.call(user) : onPressed?.call(user),
            onLongPress: device == InputDevice.touch || onLongPress == null ? null : () => onLongPress!(user),
            darkOverlay: false,
            child: ExcludeSemantics(
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      spacing: 4,
                      children: [
                        Flexible(
                          child: UserIcon(user: user, labelStyle: Theme.of(context).textTheme.headlineMedium),
                        ),
                        _label(user.authMethod.icon, 18, user.name),
                        if (server.isNotEmpty)
                          Opacity(opacity: .75, child: _label(IconsaxPlusBold.driver_2, 14, server)),
                      ],
                    ),
                  ),
                  if (editMode)
                    PositionedDirectional(
                      end: 8,
                      top: 8,
                      child: Card(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: const Padding(padding: EdgeInsets.all(8), child: Icon(IconsaxPlusBold.edit_2, size: 14)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxColumns = math.min(users.length, 3);
        final columns = ((constraints.maxWidth + gap) / (extent + gap)).clamp(1, maxColumns).floor();
        final delegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          mainAxisExtent: extent,
        );
        const physics = NeverScrollableScrollPhysics();
        return Center(
          child: SizedBox(
            width: columns * extent + (columns - 1) * gap,
            child: onReorder == null
                ? GridView.builder(
                    primary: false,
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: physics,
                    gridDelegate: delegate,
                    itemCount: users.length,
                    itemBuilder: itemBuilder,
                  )
                : ReorderableGridView.builder(
                    primary: false,
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: physics,
                    autoScroll: true,
                    onReorder: onReorder!,
                    gridDelegate: delegate,
                    itemCount: users.length,
                    itemBuilder: itemBuilder,
                  ),
          ),
        );
      },
    );
  }

  static Widget _label(IconData icon, double size, String text) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 4,
    children: [
      Icon(icon, size: size),
      Flexible(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis)),
    ],
  );
}
