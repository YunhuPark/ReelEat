double? _double(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
String? _text(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// 서버가 고른 지점을 얼마나 믿을 수 있나.
enum MatchLevel {
  sure,

  /// 같은 이름이 여러 곳이거나 이름·지역이 어긋난다. 사용자가 확인해야 한다.
  unsure,

  /// 지도에서 가게를 못 찾았다.
  none,
}

/// 고를 수 있는 지점 하나.
class Candidate {
  const Candidate(this.place, {this.inArea = false});

  final Place place;

  /// 릴스에 나온 지역에 있다.
  final bool inArea;
}

/// 릴스에서 읽은 이름·지역과, 지도에서 찾은 후보들.
class PlaceMatch {
  const PlaceMatch({required this.level, this.reason, this.name, this.area, this.candidates = const []});

  final MatchLevel level;
  final String? reason;
  final String? name;
  final String? area;

  /// 그럴듯한 순서. 첫 번째가 서버가 고른 곳이다.
  final List<Candidate> candidates;

  static PlaceMatch? fromApi(Object? json) {
    if (json is! Map) return null;
    final query = json['query'] is Map ? json['query'] as Map : const {};
    final byId = <String, Candidate>{};
    if (json['candidates'] is List) {
      for (final c in json['candidates'] as List) {
        final p = Place.fromApi({'coordinates': c});
        if (p != null) byId.putIfAbsent(p.id, () => Candidate(p, inArea: (c as Map)['location_match'] == true));
      }
    }
    return PlaceMatch(
      level: switch (json['confidence']) {
        'low' => MatchLevel.unsure,
        'none' => MatchLevel.none,
        _ => MatchLevel.sure,
      },
      reason: _text(json['reason']),
      name: _text(query['name']),
      area: _text(query['location']),
      candidates: byId.values.toList(),
    );
  }
}

/// 저장한(또는 저장할) 가게 하나.
class Place {
  const Place({
    required this.name,
    this.category,
    this.kind,
    this.address,
    this.lat,
    this.lng,
    this.reelUrl,
    this.thumbnailUrl,
    this.savedAt,
    this.visited = false,
    this.listName,
    this.link,
    this.naverFetchedAt,
    this.match,
  });

  /// 네이버 검색에서 받은 상세(주소·좌표·업종)를 기기에 둘 수 있는 시간.
  /// 검색 특약 2.4: 기기 보관은 24시간 또는 새 질의까지.
  static const naverDetailTtl = Duration(hours: 24);

  final String name;
  final String? category;

  /// 지도에 적힌 자세한 업종. "생선회", "냉면" 같은 것.
  final String? kind;
  final String? address;
  final double? lat;
  final double? lng;
  final String? reelUrl;
  final String? thumbnailUrl;
  final DateTime? savedAt;
  final bool visited;

  /// 내가 만든 리스트 이름. null 이면 기본(가고싶어요)에만 있다.
  final String? listName;

  /// 네이버가 준 원본 링크. 비어 있는 결과가 흔하다.
  /// 없으면 [NaverMap.webUri] 로 만든 지도 검색 주소를 원본 링크로 쓴다.
  final String? link;

  /// 네이버 검색에서 상세(주소·좌표·업종)를 마지막으로 받은 때.
  /// 이 시각에서 24시간이 지나면 상세만 지우고, 볼 때 다시 불러온다.
  final DateTime? naverFetchedAt;

  /// 결과 화면에서만 쓴다. 저장하면 사라진다([copyWith], [toJson]).
  final PlaceMatch? match;

  bool get needsCheck => match?.level == MatchLevel.unsure;

  /// 같은 가게인지 가르는 값. 이름과 주소가 같으면 같은 곳이다.
  String get id => '$name|${address ?? ''}';

  bool get located => lat != null && lng != null;

  /// 네이버에서 받은 상세(주소·좌표·업종)가 있는지.
  bool get hasNaverDetails =>
      address != null || lat != null || lng != null || category != null || kind != null;

  /// 받은 지 24시간이 지났거나, 언제 받았는지 모르는 옛 저장이라 상세를 지워야 하는지.
  bool naverDetailsExpired(DateTime now) =>
      hasNaverDetails &&
      (naverFetchedAt == null || !now.isBefore(naverFetchedAt!.add(naverDetailTtl)));

  /// 상세를 비워 둔 저장. 화면을 열 때 다시 불러와야 한다.
  bool get needsNaverRefresh => !hasNaverDetails && naverFetchedAt != null;

  /// 네이버 상세만 비운 사본. 내가 정한 이름·리스트·릴스 주소·원본 링크는 남긴다.
  /// 받은 시각은 "다시 불러와야 함" 표시로 남겨 둔다(다시 불러오면 새 시각이 된다).
  Place withoutNaverDetails() => Place(
        name: name,
        reelUrl: reelUrl,
        thumbnailUrl: thumbnailUrl,
        savedAt: savedAt,
        visited: visited,
        listName: listName,
        link: link,
        naverFetchedAt: naverFetchedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      );

  /// 네이버 상세(주소·좌표·업종)만 새 조회 결과로 바꾼다.
  /// 내가 정한 이름·리스트·릴스 링크는 그대로 둔다.
  Place withNaverDetails(Place fresh) => Place(
        name: name,
        category: fresh.category ?? category,
        kind: fresh.kind ?? kind,
        address: fresh.address ?? address,
        lat: fresh.lat ?? lat,
        lng: fresh.lng ?? lng,
        reelUrl: reelUrl,
        thumbnailUrl: thumbnailUrl,
        savedAt: savedAt,
        visited: visited,
        listName: listName,
        link: link ?? fresh.link,
        naverFetchedAt: fresh.hasNaverDetails
            ? (fresh.naverFetchedAt ?? DateTime.now())
            : naverFetchedAt,
      );

  /// 분석·검색 응답의 restaurants[] 항목 하나.
  /// 이름이 없으면 저장할 수 없으므로 null.
  static Place? fromApi(Object? item, {String? reelUrl, String? thumbnailUrl, DateTime? now}) {
    if (item is! Map) return null;
    final data = item['data'] is Map ? item['data'] as Map : const {};
    final at = item['coordinates'] is Map ? item['coordinates'] as Map : const {};
    final name = _text(data['name']) ?? _text(at['name']);
    if (name == null) return null;
    final lat = _double(at['lat']), lng = _double(at['lng']);
    final match = PlaceMatch.fromApi(item['match']);
    // 가게를 못 찾으면 서버는 동네 좌표만 준다. 가게 위치로 쓰면 거리와 지도가 틀린다.
    final found = match?.level != MatchLevel.none;
    final located = found && lat != null && lng != null && (lat != 0 || lng != 0);
    final category = _text(data['category']) ?? _text(at['category']);
    final kind = found ? _text(_text(at['naver_category'])?.split('>').last) : null;
    final address = (found ? _text(at['full_address']) : null) ?? _text(data['location']);
    final hasDetails = address != null || located || category != null || kind != null;
    return Place(
      name: name,
      category: category,
      kind: kind,
      address: address,
      lat: located ? lat : null,
      lng: located ? lng : null,
      reelUrl: reelUrl,
      thumbnailUrl: thumbnailUrl,
      link: _text(at['link']),
      naverFetchedAt: hasDetails ? (now ?? DateTime.now()) : null,
      match: match,
    );
  }

  /// 이 가게를 [source] 와 같은 릴스에서 나온 것으로 만든다.
  Place inReel(Place source, {PlaceMatch? match}) => Place(
        name: name,
        category: category ?? source.category,
        kind: kind,
        address: address,
        lat: lat,
        lng: lng,
        reelUrl: source.reelUrl,
        thumbnailUrl: source.thumbnailUrl,
        link: link,
        naverFetchedAt: naverFetchedAt ?? (hasNaverDetails ? DateTime.now() : null),
        match: match,
      );

  static Place? fromJson(Object? json) {
    if (json is! Map || _text(json['name']) == null) return null;
    return Place(
      name: _text(json['name'])!,
      category: _text(json['category']),
      kind: _text(json['kind']),
      address: _text(json['address']),
      lat: _double(json['lat']),
      lng: _double(json['lng']),
      reelUrl: _text(json['reelUrl']),
      thumbnailUrl: _text(json['thumbnailUrl']),
      savedAt: DateTime.tryParse(_text(json['savedAt']) ?? ''),
      visited: json['visited'] == true,
      listName: _text(json['listName']),
      link: _text(json['link']),
      naverFetchedAt: DateTime.tryParse(_text(json['naverFetchedAt']) ?? ''),
    );
  }

  Map<String, Object?> toJson() => {
        'name': name,
        'category': category,
        'kind': kind,
        'address': address,
        'lat': lat,
        'lng': lng,
        'reelUrl': reelUrl,
        'thumbnailUrl': thumbnailUrl,
        'savedAt': savedAt?.toIso8601String(),
        'visited': visited,
        'listName': listName,
        'link': link,
        'naverFetchedAt': naverFetchedAt?.toIso8601String(),
      };

  Place copyWith({DateTime? savedAt, bool? visited, String? Function()? listName, DateTime? naverFetchedAt}) => Place(
        name: name,
        category: category,
        kind: kind,
        address: address,
        lat: lat,
        lng: lng,
        reelUrl: reelUrl,
        thumbnailUrl: thumbnailUrl,
        savedAt: savedAt ?? this.savedAt,
        visited: visited ?? this.visited,
        listName: listName == null ? this.listName : listName(),
        link: link,
        naverFetchedAt: naverFetchedAt ?? this.naverFetchedAt,
      );
}

/// 아직 가게로 저장하지 않은 릴스. 분석 중에 닫았거나, 링크만 남겨 둔 것.
class PendingReel {
  const PendingReel({required this.url, required this.addedAt, this.jobId});

  final String url;
  final DateTime addedAt;

  /// 서버에서 돌고 있던 작업. 다시 열면 이어서 본다.
  final String? jobId;

  static PendingReel? fromJson(Object? json) {
    if (json is! Map || _text(json['url']) == null) return null;
    return PendingReel(
      url: _text(json['url'])!,
      jobId: _text(json['jobId']),
      addedAt: DateTime.tryParse(_text(json['addedAt']) ?? '') ?? DateTime.now(),
    );
  }

  Map<String, Object?> toJson() =>
      {'url': url, 'jobId': jobId, 'addedAt': addedAt.toIso8601String()};
}

enum StageState { pending, active, done, skipped, failed }

class JobStage {
  const JobStage(this.key, this.label, this.state);
  final String key;
  final String label;
  final StageState state;
}

/// GET /analyze/jobs/{id} 응답.
class AnalyzeJob {
  const AnalyzeJob({
    required this.id,
    required this.status,
    this.stages = const [],
    this.found,
    this.places = const [],
    this.error,
    this.pollAfter = const Duration(seconds: 1),
  });

  final String id;
  final String status;
  final List<JobStage> stages;
  final int? found;
  final List<Place> places;
  final ApiError? error;
  final Duration pollAfter;

  bool get done => status == 'done';
  bool get failed => status == 'failed';

  factory AnalyzeJob.fromJson(Map<String, Object?> json, {required String reelUrl}) {
    final result = json['result'] is Map ? json['result'] as Map : const {};
    final thumb = _text(result['thumbnail_url']);
    return AnalyzeJob(
      id: '${json['job_id']}',
      status: '${json['status']}',
      found: _int(json['found']),
      stages: [
        if (json['stages'] is List)
          for (final s in json['stages'] as List)
            if (s is Map)
              JobStage(
                '${s['key']}',
                '${s['label']}',
                StageState.values.asNameMap()['${s['state']}'] ?? StageState.pending,
              ),
      ],
      places: placesFrom(result['restaurants'], reelUrl: reelUrl, thumbnailUrl: thumb),
      error: json['error'] is Map
          ? ApiError.fromJson(Map<String, Object?>.from(json['error'] as Map))
          : null,
      pollAfter: Duration(milliseconds: (_int(json['poll_after_ms']) ?? 1000).clamp(300, 10000)),
    );
  }
}

/// 같은 가게가 두 번 나오면 처음 것만 남긴다.
List<Place> placesFrom(Object? list, {String? reelUrl, String? thumbnailUrl}) {
  final byId = <String, Place>{};
  if (list is List) {
    for (final item in list) {
      final p = Place.fromApi(item, reelUrl: reelUrl, thumbnailUrl: thumbnailUrl);
      if (p != null) byId.putIfAbsent(p.id, () => p);
    }
  }
  return byId.values.toList();
}

/// 서버의 표준 실패 응답. 앱은 [code] 로 갈라지고 [message] 는 그대로 보여 준다.
class ApiError implements Exception {
  const ApiError(this.code, this.message, {this.retryable = false, this.retryAfter});

  static const network = ApiError(
    'network',
    '인터넷 연결을 확인해주세요.',
    retryable: true,
  );
  static const unexpected = ApiError(
    'internal_error',
    '알 수 없는 오류가 났어요. 잠시 후 다시 시도해주세요.',
    retryable: true,
  );

  final String code;
  final String message;
  final bool retryable;
  final Duration? retryAfter;

  factory ApiError.fromJson(Map<String, Object?> json) {
    final wait = _int(json['retry_after']);
    return ApiError(
      _text(json['code']) ?? unexpected.code,
      _text(json['message']) ?? unexpected.message,
      retryable: json['retryable'] == true,
      retryAfter: wait == null || wait <= 0 ? null : Duration(seconds: wait),
    );
  }

  @override
  String toString() => 'ApiError($code)';
}
