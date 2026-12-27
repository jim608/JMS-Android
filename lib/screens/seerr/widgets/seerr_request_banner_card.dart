import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/seerr/seerr_dashboard_model.dart';
import 'package:jms/screens/seerr/widgets/download_status_label.dart';
import 'package:jms/screens/seerr/widgets/seerr_card_button.dart';
import 'package:jms/screens/seerr/widgets/seerr_user_label.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';

class SeerrRequestBannerCard extends ConsumerWidget {
  final SeerrDashboardPosterModel poster;
  final void Function(SeerrDashboardPosterModel poster)? onTap;

  const SeerrRequestBannerCard({
    required this.poster,
    this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radius = JmsTheme.smallShape.borderRadius;
    final backgroundImage = poster.images.backDrop?.firstOrNull;
    final posterImage = poster.images.primary ?? poster.images.backDrop?.lastOrNull;
    final requestedByUser = poster.requestedBy as SeerrUserModel?;
    final seasonsList = poster.requestedSeasons ?? [];

    final overlayColor = Theme.of(context).colorScheme.surfaceDim;

    return AspectRatio(
      aspectRatio: 1.2,
      child: seerrCardButton(
        context,
        ref,
        poster,
        requestBanner: true,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (backgroundImage != null)
              JmsImage(
                image: backgroundImage,
                fit: BoxFit.cover,
              )
            else
              Container(
                color: Theme.of(context).colorScheme.surfaceContainer,
              ),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    overlayColor.withAlpha(220),
                    overlayColor.withAlpha(100),
                    overlayColor.withAlpha(50),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        if (poster.releaseYear?.isNotEmpty == true)
                          Text(
                            poster.releaseYear ?? '',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  color: Theme.of(context).colorScheme.onSurface,
                                ),
                          ),
                        Text(
                          poster.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                        ),
                        if (poster.type == SeerrMediaType.tvshow && seasonsList.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '${context.localized.season(seasonsList.length)}: ${seasonsList.join(', ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurface,
                                  ),
                            ),
                          ),
                        const Spacer(),
                        if (requestedByUser != null)
                          DefaultTextStyle(
                            child: SeerrUserLabel(user: requestedByUser),
                            style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                                  color: Theme.of(context).colorScheme.onSurface,
                                ),
                          ),
                        if (poster.hasDisplayStatus)
                          DownloadStatusLabel(
                            poster: poster,
                            filterSeasons:
                                poster.type == SeerrMediaType.tvshow && seasonsList.isNotEmpty ? seasonsList : null,
                          ),
                      ],
                    ),
                  ),
                  if (posterImage != null)
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        color: Theme.of(context).colorScheme.surfaceContainer,
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(width: 1.5, color: Colors.white.withAlpha(45)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: AspectRatio(
                        aspectRatio: 0.65,
                        child: SizedBox(
                          width: 105,
                          child: JmsImage(
                            image: posterImage,
                            fit: BoxFit.cover,
                            disableBlur: false,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
