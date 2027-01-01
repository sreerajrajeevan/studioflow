import 'package:dio/dio.dart';

import 'token_store.dart';

/// A server error with a message that is safe to show.
class CloudApiException implements Exception {
  CloudApiException(this.message, {this.status, this.code, this.contact});

  final String message;
  final int? status;

  /// Machine-readable reason, e.g. STUDIO_LOCKED.
  final String? code;

  /// For a locked studio: how to reach the admin.
  final String? contact;

  /// The platform admin locked this studio.
  bool get isStudioLocked => status == 423 || code == 'STUDIO_LOCKED';

  /// No connection / timeout — retry later, nothing is wrong with the data.
  bool get isOffline => status == null;
  bool get isAuth => status == 401;

  @override
  String toString() => message;
}

/// Thin client for the StudioFlow API (backend/). Keeps the short-lived
/// access token in memory and refreshes it once on a 401 using the
/// refresh token from [TokenStore].
class CloudApi {
  CloudApi({
    required String baseUrl,
    required TokenStore tokens,
    Dio? dio,
  })  : _tokens = tokens,
        _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = _normalize(baseUrl)
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 30)
      ..sendTimeout = const Duration(seconds: 30)
      ..contentType = 'application/json'
      ..validateStatus = (_) => true;
  }

  /// Whether this server keeps login times and leave requests.
  bool get supportsLeave => false;

  final Dio _dio;
  final TokenStore _tokens;
  String? _accessToken;
  Future<void>? _refreshing;

  static String _normalize(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return '$u/api/v1';
  }

  // --- Auth ---

  Future<Map<String, dynamic>> register({
    required String studioName,
    required String ownerName,
    required String email,
    required String password,
    Map<String, Object?>? profile,
  }) async {
    final body = await _send('POST', '/auth/register', auth: false, body: {
      'studioName': studioName,
      'ownerName': ownerName,
      'email': email,
      'password': password,
      if (profile != null) 'profile': profile,
    });
    return _session(body);
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final body = await _send('POST', '/auth/login',
        auth: false, body: {'email': email, 'password': password});
    return _session(body);
  }

  /// Google sign-in (owner or team member). Throws a 404
  /// [CloudApiException] when no studio is linked to the account yet.
  Future<Map<String, dynamic>> googleSignIn(String idToken) async {
    final body = await _send('POST', '/auth/google',
        auth: false, body: {'idToken': idToken});
    return _session(body);
  }

  /// Creates a studio owned by the Google account.
  Future<Map<String, dynamic>> googleRegister({
    required String idToken,
    required String studioName,
    String? ownerName,
    Map<String, Object?>? profile,
  }) async {
    final body = await _send('POST', '/auth/google/register', auth: false, body: {
      'idToken': idToken,
      'studioName': studioName,
      if (ownerName != null && ownerName.trim().isNotEmpty)
        'ownerName': ownerName.trim(),
      if (profile != null) 'profile': profile,
    });
    return _session(body);
  }

  /// A team member joins with the owner's invite code.
  Future<Map<String, dynamic>> join({
    required String idToken,
    required String code,
  }) async {
    final body = await _send('POST', '/auth/join',
        auth: false, body: {'idToken': idToken, 'code': code});
    return _session(body);
  }

  /// Checks who a Google account is WITHOUT changing this device's
  /// session (the counter's "owner, confirm it's you"). The session the
  /// server opened for the check is closed again.
  Future<Map<String, dynamic>> whoIs(String idToken) async {
    final body = await _send('POST', '/auth/google',
        auth: false, body: {'idToken': idToken}) as Map<String, dynamic>;
    final refresh = body['refreshToken'] as String?;
    if (refresh != null) {
      try {
        await _send('POST', '/auth/logout',
            auth: false, body: {'refreshToken': refresh});
      } on CloudApiException {
        // It expires on its own.
      }
    }
    return (body['user'] as Map).cast<String, dynamic>();
  }

  Future<void> logout() async {
    final refresh = await _tokens.readRefreshToken();
    _accessToken = null;
    await _tokens.writeRefreshToken(null);
    if (refresh != null) {
      try {
        await _send('POST', '/auth/logout',
            auth: false, body: {'refreshToken': refresh});
      } on CloudApiException {
        // Signing out locally always succeeds.
      }
    }
  }

  Future<bool> hasSession() async => await _tokens.readRefreshToken() != null;

  Future<Map<String, dynamic>> _session(dynamic body) async {
    final map = body as Map<String, dynamic>;
    _accessToken = map['accessToken'] as String?;
    final refresh = map['refreshToken'] as String?;
    if (refresh != null) await _tokens.writeRefreshToken(refresh);
    return (map['user'] as Map).cast<String, dynamic>();
  }

  Future<void> _refresh() {
    return _refreshing ??= () async {
      try {
        final refresh = await _tokens.readRefreshToken();
        if (refresh == null) {
          throw CloudApiException('Signed out. Sign in again.', status: 401);
        }
        final body = await _send('POST', '/auth/refresh',
            auth: false, body: {'refreshToken': refresh});
        await _session(body);
      } on CloudApiException catch (e) {
        if (e.isAuth) await _tokens.writeRefreshToken(null);
        rethrow;
      } finally {
        _refreshing = null;
      }
    }();
  }

  // --- Requests ---

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> put(String path, Object body) =>
      _send('PUT', path, body: body);

  Future<dynamic> post(String path, [Object? body]) =>
      _send('POST', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
    bool retried = false,
  }) async {
    if (auth && _accessToken == null) await _refresh();
    Response<dynamic> response;
    try {
      response = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          headers: {
            if (auth && _accessToken != null)
              'Authorization': 'Bearer $_accessToken',
          },
        ),
      );
    } on DioException catch (e) {
      throw CloudApiException(
        e.type == DioExceptionType.badResponse
            ? 'The server returned an error.'
            : 'Can’t reach the server. Check the internet connection.',
      );
    }
    final status = response.statusCode ?? 0;
    if (status == 401 && auth && !retried) {
      _accessToken = null;
      await _refresh();
      return _send(method, path,
          body: body, query: query, auth: auth, retried: true);
    }
    if (status >= 200 && status < 300) return response.data;
    final data = response.data;
    final detail = data is Map && data['detail'] is String
        ? data['detail'] as String
        : 'Request failed ($status).';
    throw CloudApiException(
      detail,
      status: status,
      code: data is Map && data['code'] is String ? data['code'] as String : null,
      contact:
          data is Map && data['contact'] is String ? data['contact'] as String : null,
    );
  }
}
