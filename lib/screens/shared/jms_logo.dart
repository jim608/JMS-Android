import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/screens/shared/jms_icon.dart';
import 'package:jms/util/application_info.dart';
import 'package:jms/util/theme_extensions.dart';

class JmsLogo extends ConsumerWidget {
  final String? title;

  const JmsLogo({this.title, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Hero(
      tag: "JMS_Logo_Tag",
      child: Wrap(
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          JmsIcon(size: title == null ? 100 : 80),
          Semantics(
            header: true,
            child: Text(
              title ?? ref.read(applicationInfoProvider).name,
              style: title == null ? context.textTheme.displayLarge : context.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
