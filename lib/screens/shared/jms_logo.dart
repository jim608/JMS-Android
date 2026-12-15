import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/screens/shared/jms_icon.dart';
import 'package:jms/util/application_info.dart';
import 'package:jms/util/theme_extensions.dart';

class JmsLogo extends ConsumerWidget {
  const JmsLogo({super.key});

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
          const JmsIcon(),
          Text(
            ref.read(applicationInfoProvider).name,
            style: context.textTheme.displayLarge,
            textAlign: TextAlign.center,
          )
        ],
      ),
    );
  }
}
