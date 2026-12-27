import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

// A login can restart before an account exists, including on the same server.
// Notify only active panes. Reading them here would make auth depend on its
// own temporary server URL and construct every pane just to empty it.
final _accountReset = StateProvider<int>((_) => 0);

extension AccountViewReset on Ref {
  void resetAccountViews() => read(_accountReset.notifier).state++;

  void onAccountReset(void Function() reset) => listen(_accountReset, (_, _) => reset());
}
