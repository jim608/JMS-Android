import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/screens/seerr/widgets/seerr_card_button.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/clickable_text.dart';

class SeerrPosterCard extends ConsumerWidget {
  final SeerrDashboardPosterModel poster;
  final double? aspectRatio;
  final Function(bool value)? onFocusChanged;

  const SeerrPosterCard({
    required this.poster,
    this.aspectRatio,
    this.onFocusChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = poster.images.primary ?? poster.images.backDrop?.lastOrNull;

    Widget content = Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Expanded(
          child: seerrCardButton(
            context,
            ref,
            poster,
            onFocusChanged: onFocusChanged,
            child: JmsImage(
              image: image,
              placeHolder: Center(
                child: Text(
                  poster.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
            requestShortcut: (request) => Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    onPressed: request,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(IconsaxPlusBold.add_square, color: Theme.of(context).colorScheme.onPrimary, size: 21),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            context.localized.request,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: Theme.of(context).colorScheme.onPrimary,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            overlays: [
              if (poster.hasDisplayStatus)
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(6.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: poster.displayStatusColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3.0),
                        child: Icon(
                          switch (poster.mediaStatus) {
                            SeerrMediaStatus.available => IconsaxPlusLinear.import_3,
                            _ => Icons.remove_rounded,
                          },
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.all(6.0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      poster.type == SeerrMediaType.movie
                          ? context.localized.mediaTypeMovie(1)
                          : context.localized.mediaTypeSeries(1),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.onPrimaryContainer,
                          ),
                    ),
                  ),
                ),
              )
            ],
          ),
        ),
        ExcludeFocus(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                poster.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              ClickableText(
                opacity: 0.65,
                text: poster.releaseYear?.toString() ?? "",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ],
    );

    if (aspectRatio != null) {
      content = AspectRatio(aspectRatio: aspectRatio!, child: content);
    }

    return content;
  }
}
