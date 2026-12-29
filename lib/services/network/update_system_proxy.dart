import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/network/system_proxy_service.dart';

class UpdateSystemProxy {
  UpdateSystemProxy._();

  static const _channel = MethodChannel('com.predidit.kazumi/proxy');
  static SystemProxyState _state = const SystemProxyState();

  /// Read the current network settings before checking or downloading an update.
  static Future<void> refresh() async {
    Map<String, Object?>? settings;
    try {
      settings = await _channel.invokeMapMethod<String, Object?>(
        'getSystemProxy',
      );
    } on MissingPluginException {
      // Windows uses the existing registry watcher; Linux uses the environment.
    } on PlatformException catch (error) {
      KazumiLogger().w('Update: could not read system proxy', error: error);
    }

    final bypass = (settings?['bypass'] as List<Object?>? ?? const [])
        .whereType<String>()
        .map((pattern) => pattern.trim().toLowerCase())
        .toList();
    _state = SystemProxyState(
      httpProxy: _endpoint(settings?['http']),
      httpsProxy: _endpoint(settings?['https']),
      bypassPatterns: bypass,
      bypassLocal:
          settings?['bypassLocal'] == true || bypass.contains('<local>'),
    );
  }

  // HttpClient calls this again for each GitHub release-asset redirect.
  static String findProxy(Uri url) {
    if (SystemProxyService.isActive) return SystemProxyService.findProxy(url);
    final proxy = url.scheme == 'https' ? _state.httpsProxy : _state.httpProxy;
    if (proxy != null) return _state.findProxy(url);
    return HttpClient.findProxyFromEnvironment(url);
  }

  static (String, int)? _endpoint(Object? value) {
    if (value case [
      String host,
      int port,
    ] when host.isNotEmpty && port > 0 && port <= 65535) {
      return (host, port);
    }
    return null;
  }
}
