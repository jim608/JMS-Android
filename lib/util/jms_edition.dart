import 'package:flutter/services.dart';

/// This tree contains the independent JMS rewrite. The original line retains
/// its own installation, settings and choice of stable or beta updates.
const bool jmsEarlyEdition = false;

enum JmsEdition { stable, beta, early }

enum EditionLaunch { opened, missing, untrusted, unavailable }

/// No package names, URLs or credentials cross this boundary. Android checks
/// the fixed sibling package and its signing identity before launching it.
Future<EditionLaunch> openOtherEdition() async {
  const bridge = MethodChannel('com.jim608.jms/editions');
  try {
    final result = await bridge.invokeMethod<String>('openOtherEdition');
    return switch (result) {
      'opened' => EditionLaunch.opened,
      'missing' => EditionLaunch.missing,
      'untrusted' => EditionLaunch.untrusted,
      _ => EditionLaunch.unavailable,
    };
  } on PlatformException {
    return EditionLaunch.unavailable;
  } on MissingPluginException {
    return EditionLaunch.unavailable;
  }
}
