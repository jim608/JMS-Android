import 'package:material_ui/material_ui.dart';

class ControlPanelInfoItem extends StatelessWidget {
  final Widget? icon;
  final String label;
  final String info;
  const ControlPanelInfoItem({
    super.key,
    this.icon,
    required this.label,
    required this.info,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (icon != null) ...[
              icon!,
            ],
            Flexible(child: Text(label)),
          ],
        ),
        Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(6.0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: DefaultTextStyle(
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: Theme.of(context).colorScheme.onPrimary,
                  ),
              child: Text(info),
            ),
          ),
        ),
      ],
    );
  }
}
