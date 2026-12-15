import 'package:jms/seerr/seerr_source.dart';

class JmsConfig {
  static JmsConfig _instance = JmsConfig._();
  JmsConfig._();

  static String? get baseUrl => _instance._baseUrl;
  static set baseUrl(String? value) => _instance._baseUrl = value;
  String? _baseUrl;

  static String? get seerrBaseUrl => _instance._seerrBaseUrl;
  static set seerrBaseUrl(String? value) =>
      _instance._seerrBaseUrl = normalizeConfiguredSeerrSource(value);
  String? _seerrBaseUrl;

  static String? get diagnosticsEndpoint => _instance._diagnosticsEndpoint;
  String? _diagnosticsEndpoint;

  static void fromJson(Map<String, dynamic> json) =>
      _instance = JmsConfig._fromJson(json);

  factory JmsConfig._fromJson(Map<String, dynamic> json) {
    final config = JmsConfig._();
    final newUrl = json['baseUrl'] as String?;
    final newSeerrUrl = json['seerrBaseUrl'] as String?;

    config._baseUrl = newUrl?.isEmpty == true ? null : newUrl;
    config._seerrBaseUrl = normalizeConfiguredSeerrSource(newSeerrUrl);
    config._diagnosticsEndpoint = json['diagnosticsEndpoint'] is String
        ? json['diagnosticsEndpoint'] as String
        : null;

    return config;
  }
}
