import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/ech_adapter.dart';
import 'package:kazumi/request/core/network_error_mapper.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/network/bangumi_acceleration.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/bangumi_mirror_credentials.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:kazumi/utils/crypto.dart';

class BangumiClient {
  BangumiClient._();

  static final BangumiClient instance = BangumiClient._();

  Future<dynamic> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    String? accessToken,
    CancelToken? cancelToken,
  }) => _request(
    'GET',
    url,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    accessToken: accessToken,
    cancelToken: cancelToken,
  );

  Future<dynamic> post(
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    CancelToken? cancelToken,
  }) => _request(
    'POST',
    url,
    data: data,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    cancelToken: cancelToken,
  );

  Future<dynamic> _request(
    String method,
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(url);
    final protectedMirrorRequest = requiresBangumiMirrorSignature(uri, method);
    final route = _route(
      uri,
      requiresAuth,
      protectedMirrorRequest: protectedMirrorRequest,
    );
    try {
      return await _send(
        method,
        url,
        uri: uri,
        route: route,
        protectedMirrorRequest: protectedMirrorRequest,
        data: data,
        queryParameters: queryParameters,
        requiresAuth: requiresAuth,
        accessToken: accessToken,
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      if (route == BangumiAcceleration.mirror &&
          protectedMirrorRequest &&
          e.response?.statusCode == 401 &&
          cancelToken?.isCancelled != true) {
        KazumiLogger().d(
          'Bangumi mirror returned 401; retrying official API via ECH',
        );
        try {
          return await _send(
            method,
            url,
            uri: uri,
            route: BangumiAcceleration.ech,
            protectedMirrorRequest: protectedMirrorRequest,
            data: data,
            queryParameters: queryParameters,
            requiresAuth: requiresAuth,
            accessToken: accessToken,
            cancelToken: cancelToken,
          );
        } on DioException catch (retryError) {
          throw await NetworkErrorMapper.mapException(retryError);
        }
      }
      throw await NetworkErrorMapper.mapException(e);
    }
  }

  Future<dynamic> _send(
    String method,
    String url, {
    required Uri uri,
    required BangumiAcceleration route,
    required bool protectedMirrorRequest,
    Object? data,
    Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final response = await DioFactory.bangumiDio.request(
      route == BangumiAcceleration.mirror
          ? ApiEndpoints.bangumiMirrorDomain +
                uri.path +
                (uri.hasQuery ? '?${uri.query}' : '')
          : url,
      data: data,
      queryParameters: queryParameters,
      options: Options(
        method: method,
        headers: _headers(
          route: route,
          protectedMirrorRequest: protectedMirrorRequest,
          requiresAuth: requiresAuth,
          accessToken: accessToken,
          method: method,
          path: uri.path,
          data: data,
        ),
        extra: route == BangumiAcceleration.ech ? echExtra : null,
      ),
      cancelToken: cancelToken,
    );
    return response.data;
  }

  /// User-scoped requests always reach the official API over ECH.
  /// Local builds may lack the private mirror signing credentials; protected
  /// public requests fall back to the official API over ECH.
  BangumiAcceleration _route(
    Uri uri,
    bool requiresAuth, {
    required bool protectedMirrorRequest,
  }) {
    if (!ApiEndpoints.bangumiPublicApiHosts.contains(uri.host)) {
      return BangumiAcceleration.direct;
    }
    if (requiresAuth) {
      return BangumiAcceleration.ech;
    }
    final current = BangumiAcceleration.current;
    if (current == BangumiAcceleration.mirror &&
        protectedMirrorRequest &&
        !hasBangumiMirrorCredentials) {
      return BangumiAcceleration.ech;
    }
    return current;
  }

  Map<String, dynamic> _headers({
    required BangumiAcceleration route,
    required bool protectedMirrorRequest,
    required bool requiresAuth,
    String? accessToken,
    required String method,
    required String path,
    Object? data,
  }) {
    final headers = <String, dynamic>{...bangumiHTTPHeader};
    final bangumiSyncEnable = GStorage.getSetting(
      SettingsKeys.bangumiSyncEnable,
    );
    final token =
        (accessToken ??
                GStorage.getSetting<String>(SettingsKeys.bangumiAccessToken))
            .trim();
    if ((requiresAuth || bangumiSyncEnable) && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    if (route == BangumiAcceleration.mirror &&
        protectedMirrorRequest &&
        hasBangumiMirrorCredentials) {
      final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final body = data == null ? '' : jsonEncode(data);
      headers['X-AppId'] = bangumiMirrorCredentials['id'];
      headers['X-Timestamp'] = timestamp;
      headers['X-Signature'] = generateBangumiMirrorSearchSignature(
        method: method,
        path: path,
        body: body,
        timestamp: timestamp,
      );
    }
    return headers;
  }
}
