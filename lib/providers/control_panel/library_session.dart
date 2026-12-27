import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';

// Folder IDs are only unique within a server. A draft may not even have an ID.
void listenForLibrarySessionChanges(Ref ref, void Function() clear) {
  ref.onAccountReset(clear);
  ref.listen(serverUrlProvider, (_, _) => clear());
  ref.listen(
    userProvider.select(
      (user) => (user?.id, user?.credentials, user?.policy?.isAdministrator, user?.policy?.isDisabled),
    ),
    (_, _) => clear(),
  );
}
