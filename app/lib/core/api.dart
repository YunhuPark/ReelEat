import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

typedef LatLng = ({double lat, double lng});

/// 실패하면 언제나 [ApiError] 를 던진다.
abstract class ReelApi {
  Future<AnalyzeJob> startJob(String url, {LatLng? at});
  Future<AnalyzeJob> getJob(String id, {required String url});

  /// 릴스에서 못 찾았을 때 이름을 직접 넣어 찾는다. [area] 는 릴스에서 읽은 지역.
  Future<List<Place>> lookup(String name, {String? area, LatLng? at, String? reelUrl});
}

class HttpReelApi implements ReelApi {
  HttpReelApi(String baseUrl, {this.token = '', http.Client? client})
      : _base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        _client = client ?? http.Client();

  final String _base;
  final String token;
  final http.Client _client;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token.isNotEmpty) 'X-API-Token': token,
      };

  Future<Map<String, Object?>> _send(
    Future<http.Response> Function() request, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final http.Response response;
    try {
      response = await request().timeout(timeout);
    } on Exception {
      throw ApiError.network;
    }
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw ApiError.unexpected; // 프록시의 HTML 오류 페이지 등
    }
    if (body is! Map<String, Object?>) throw ApiError.unexpected;
    if (body['success'] != true) throw ApiError.fromJson(body);
    return body;
  }

  Map<String, Object?> _where(LatLng? at) => {'user_lat': at?.lat, 'user_lng': at?.lng};

  @override
  Future<AnalyzeJob> startJob(String url, {LatLng? at}) async {
    final body = await _send(() => _client.post(
          Uri.parse('$_base/analyze/jobs'),
          headers: _headers,
          body: jsonEncode({'url': url, ..._where(at)}),
        ));
    return AnalyzeJob.fromJson(body, reelUrl: url);
  }

  @override
  Future<AnalyzeJob> getJob(String id, {required String url}) async {
    final body = await _send(() => _client.get(
          Uri.parse('$_base/analyze/jobs/${Uri.encodeComponent(id)}'),
          headers: _headers,
        ));
    return AnalyzeJob.fromJson(body, reelUrl: url);
  }

  @override
  Future<List<Place>> lookup(String name, {String? area, LatLng? at, String? reelUrl}) async {
    final body = await _send(
      () => _client.post(
        Uri.parse('$_base/places/lookup'),
        headers: _headers,
        body: jsonEncode({
          'name': name,
          // 서버는 80자까지 받는다
          if (area != null) 'location': area.length > 80 ? area.substring(0, 80) : area,
          ..._where(at),
        }),
      ),
      timeout: const Duration(seconds: 40), // 검색어를 바꿔 가며 찾느라 오래 걸릴 수 있다
    );
    return placesFrom(body['restaurants'], reelUrl: reelUrl);
  }
}
