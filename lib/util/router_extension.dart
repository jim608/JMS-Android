import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';

extension RouterExtension on StackRouter {
  Future<bool> popBack() async {
    // Keep the current tab, scroll position and pop guards when a local page
    // is available. Browser history can point to an earlier dashboard tab.
    if (!kIsWeb || canPop()) return maybePop();
    if (!canNavigateBack) return false;
    back();
    return true;
  }

  Widget? backButton() {
    if (!canPop() && !(kIsWeb && canNavigateBack)) return null;
    return IconButton(onPressed: popBack, icon: const BackButtonIcon());
  }
}
