import 'package:material_ui/material_ui.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/util/jms_image.dart';

class ItemLogo extends StatelessWidget {
  final ItemBaseModel item;
  final Alignment imageAlignment;
  final TextStyle? textStyle;
  const ItemLogo({required this.item, this.imageAlignment = Alignment.bottomCenter, this.textStyle, super.key});

  @override
  Widget build(BuildContext context) {
    final logo = item.getPosters?.logo;
    final size = MediaQuery.sizeOf(context);
    final maxHeight = size.height * 0.25;
    final name = item.parentBaseModel.name;
    final style = textStyle ?? Theme.of(context).textTheme.headlineLarge?.copyWith(fontSize: 55);
    final title = LayoutBuilder(
      builder: (context, bounds) {
        final lineHeight = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 32) * (style?.height ?? 1.25);
        // The playback overlay cannot grow like the scrollable details page.
        // Keep the whole line visible even if a large system font exceeds the bar.
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth),
            child: Text(
              name,
              textAlign: TextAlign.start,
              maxLines: bounds.maxHeight >= 2 * lineHeight ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        );
      },
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: logo == null
          ? title
          : JmsImage(
              image: logo,
              disableBlur: true,
              stackFit: StackFit.passthrough,
              alignment: imageAlignment,
              frameBuilder: (_, child, frame, _) => frame == null
                  ? title
                  : Semantics(
                      image: true,
                      label: name,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: size.width * 0.25),
                        child: child,
                      ),
                    ),
              imageErrorBuilder: (_, _, _) => title,
              placeHolder: title,
              fit: BoxFit.contain,
            ),
    );
  }
}
