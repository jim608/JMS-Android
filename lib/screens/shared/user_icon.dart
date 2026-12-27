import 'package:material_ui/material_ui.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/util/custom_cache_manager.dart';
import 'package:jms/util/string_extensions.dart';

class UserIcon extends ConsumerWidget {
  final AccountModel? user;
  final Size size;
  final TextStyle? labelStyle;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double cornerRadius;
  const UserIcon({
    this.size = const Size(50, 50),
    this.labelStyle,
    this.cornerRadius = 16,
    this.onTap,
    this.onLongPress,
    required this.user,
    super.key,
  });

  static Key keyFor(AccountModel user) => ValueKey((user.credentials.serverId, user.id));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final avatar = user?.avatar.trim() ?? '';
    Widget placeHolder() {
      return Container(
        color: Theme.of(context).colorScheme.primaryContainer,
        padding: const EdgeInsets.all(3),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            user?.name.getInitials() ?? "",
            style: (labelStyle ?? Theme.of(context).textTheme.titleMedium)?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.onPrimaryContainer,
            ),
          ),
        ),
      );
    }

    return Hero(
      tag: user == null ? const Key("empty-user-avatar") : keyFor(user!),
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(cornerRadius),
          ),
          clipBehavior: Clip.hardEdge,
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                if (avatar.isEmpty)
                  placeHolder()
                else
                  CachedNetworkImage(
                    imageUrl: avatar,
                    cacheManager: CustomCacheManager.instance,
                    progressIndicatorBuilder: (context, url, progress) => placeHolder(),
                    errorWidget: (context, url, error) => placeHolder(),
                    memCacheHeight: 128,
                    fit: BoxFit.cover,
                  ),
                FlatButton(
                  onTap: onTap,
                  onLongPress: onLongPress,
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}
