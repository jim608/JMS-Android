import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/util/router_extension.dart';

class _Router extends Fake implements StackRouter {
  _Router({this.hasLocalPage = true, this.hasHistory = true, this.allowPop = true});

  final bool hasLocalPage;
  final bool hasHistory;
  final bool allowPop;
  int localPops = 0;
  int historyPops = 0;

  @override
  bool canPop({bool ignoreChildRoutes = false, bool ignoreParentRoutes = false, bool ignorePagelessRoutes = false}) =>
      hasLocalPage;

  @override
  Future<bool> maybePop<T extends Object?>([T? result]) async {
    localPops++;
    return hasLocalPage && allowPop;
  }

  @override
  bool get canNavigateBack => hasHistory;

  @override
  void back() => historyPops++;
}

void main() {
  test('details return to the invoking library without replaying the browser history', () async {
    final router = _Router();
    expect(await router.popBack(), isTrue);
    expect(router.localPops, 1);
    expect(router.historyPops, 0);
    final button = router.backButton()!;
    (button as IconButton).onPressed!();
    expect(router.localPops, 2);
    expect(router.historyPops, 0);
  });

  test('a page that declines to pop does not trigger a second browser navigation', () async {
    final router = _Router(allowPop: false);
    expect(await router.popBack(), isFalse);
    expect(router.historyPops, 0);
  });

  test('a direct entry can go back only with a browser history entry', () async {
    final fresh = _Router(hasLocalPage: false, hasHistory: false);
    expect(fresh.backButton(), isNull);
    expect(await fresh.popBack(), isFalse);
    expect(fresh.historyPops, 0);

    final linked = _Router(hasLocalPage: false);
    expect(linked.backButton() != null, kIsWeb);
    expect(await linked.popBack(), kIsWeb);
    expect(linked.historyPops, kIsWeb ? 1 : 0);
  });
}
