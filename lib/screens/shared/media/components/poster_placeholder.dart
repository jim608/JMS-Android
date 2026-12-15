import 'package:material_ui/material_ui.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/util/localization_helper.dart';

class PosterPlaceholder extends StatelessWidget {
  final ItemBaseModel item;
  const PosterPlaceholder({required this.item, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface;
    final title = item.title;
    final label = item.label(context.localized)?.trim();
    final hasLabel = label != null && label.isNotEmpty && label != title.trim();
    const lineHeight = 1.25;
    const iconSize = 24.0;
    const iconInset = 12.0;
    final scaler = MediaQuery.textScalerOf(context);
    final titleHeight = (scaler.scale(18) * lineHeight).ceil();
    final labelHeight = (scaler.scale(14) * lineHeight).ceil();

    return Semantics(
      label: hasLabel ? '$title\n$label' : title,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inset = (constraints.biggest.shortestSide * .075).clamp(4.0, 24.0);
          final height = constraints.maxHeight - 2 * inset;
          // Keep the user's text scale and reserve room for the title before secondary metadata.
          final titleLines = height >= titleHeight * 2 ? 2 : 1;
          final remaining = height - titleLines * titleHeight;
          final labelLines = hasLabel ? (remaining / labelHeight).clamp(0, 2).floor() : 0;
          final textHeight = titleLines * titleHeight + labelLines * labelHeight;

          return Stack(
            alignment: Alignment.center,
            children: [
              if ((constraints.maxHeight - textHeight) / 2 >= iconSize + iconInset)
                Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Padding(
                    padding: const EdgeInsets.all(iconInset),
                    child: Icon(item.type.icon, size: iconSize, color: color.withValues(alpha: 0.5)),
                  ),
                ),
              Padding(
                padding: EdgeInsets.all(inset),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: titleLines,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontSize: 18, height: lineHeight),
                      ),
                    ),
                    if (labelLines > 0)
                      Text(
                        label!,
                        maxLines: labelLines,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 14,
                          height: lineHeight,
                          color: color.withValues(alpha: 0.75),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
