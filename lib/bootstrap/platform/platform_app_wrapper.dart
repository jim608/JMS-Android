import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/bootstrap/app_bootstrap.dart';
import 'package:jms/bootstrap/platform/base_app_wrapper.dart';
import 'package:jms/bootstrap/platform/desktop_platform_wrapper.dart';
import 'package:jms/bootstrap/platform/mobile_app_wrapper.dart';
import 'package:jms/bootstrap/platform/web_app_wrapper.dart';

class PlatformAppWrapper extends StatelessWidget {
  const PlatformAppWrapper({super.key, required this.builder});

  final PlatformAppBuilder builder;

  @override
  Widget build(BuildContext context) {
    // Resizing and switching input devices don't change the host platform.
    if (kIsWeb) return WebAppWrapper(builder: builder);
    if (isDesktopPlatform) return DesktopAppWrapper(builder: builder);
    return MobileAppWrapper(builder: builder);
  }
}
