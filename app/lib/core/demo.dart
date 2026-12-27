import 'api.dart';
import 'models.dart';

/// 서버 없이 화면을 돌려 보는 예시 응답. 가게는 모두 지어낸 것이다.
/// 릴스 주소에 none / busy / down 이 들어 있으면 그 실패를 흉내 낸다.
class DemoReelApi implements ReelApi {
  DemoReelApi({this.step = const Duration(milliseconds: 1100)});

  final Duration step;
  final Map<String, DateTime> _started = {};

  static const _labels = {
    'fetch': '릴스 불러오기',
    'caption': '캡션에서 가게 찾기',
    'frames': '영상 장면에서 간판 읽기',
    'match': '네이버 지도에서 위치 맞추기',
    'details': '메뉴·별점 정리',
  };

  static const samplePlaces = [
    Place(
      name: '가나돈카츠 연남점', category: '일식', address: '서울 마포구 연남동 (예시)',
      lat: 37.5627, lng: 126.9255, placeId: 'demo-1', rating: 4.5, reviewCount: 812,
      kind: '돈가스', phone: '02-000-0000',
      menu: [
        MenuItem('로스카츠', price: '12,000원', note: '두툼한 등심', signature: true),
        MenuItem('히레카츠', price: '13,000원'),
        MenuItem('모둠카츠', price: '16,000원', sizes: [(label: '소', price: '16,000원'), (label: '대', price: '29,000원')]),
      ],
    ),
    Place(
      name: '다라마베이커리', category: '카페/디저트', address: '서울 성동구 성수동 (예시)',
      lat: 37.5446, lng: 127.0557, placeId: 'demo-2', rating: 4.6, reviewCount: 1203,
      menu: [MenuItem('소금빵', price: '3,500원', signature: true), MenuItem('크림치즈 바게트', price: '6,800원')],
    ),
    Place(
      name: '바사식당 연남점', category: '한식', address: '서울 마포구 연남동 (예시)',
      lat: 37.5640, lng: 126.9231, placeId: 'demo-3', rating: 4.3, reviewCount: 356,
      menu: [MenuItem('김치찌개', price: '9,000원')],
      match: PlaceMatch(level: MatchLevel.unsure, reason: 'branches', name: '바사식당', area: '마포', candidates: _branches),
    ),
    Place(name: '아자떡볶이', category: '분식', address: '망원동',
        match: PlaceMatch(level: MatchLevel.none, reason: 'not_found', name: '아자떡볶이', area: '망원동')),
  ];

  static const _branches = [
    Candidate(Place(name: '바사식당 연남점', category: '한식', address: '서울 마포구 연남동 (예시)',
        lat: 37.5640, lng: 126.9231, placeId: 'demo-3'), inArea: true),
    Candidate(Place(name: '바사식당 홍대점', category: '한식', address: '서울 마포구 서교동 (예시)',
        lat: 37.5536, lng: 126.9216), inArea: true),
    Candidate(Place(name: '바사식당 본점', category: '한식', address: '서울 종로구 익선동 (예시)',
        lat: 37.5743, lng: 126.9896)),
  ];

  @override
  Future<AnalyzeJob> startJob(String url, {LatLng? at}) async {
    if (url.contains('busy')) {
      throw const ApiError('server_busy', '지금 분석 요청이 몰렸어요. 잠시 후 다시 시도해주세요.',
          retryable: true, retryAfter: Duration(seconds: 15));
    }
    final id = 'demo-${_started.length}';
    _started[id] = DateTime.now();
    return getJob(id, url: url);
  }

  @override
  Future<AnalyzeJob> getJob(String id, {required String url}) async {
    final began = _started[id];
    if (began == null) {
      throw const ApiError('job_not_found', '분석 작업을 찾을 수 없어요. 처음부터 다시 시도해주세요.');
    }
    final none = url.contains('none'), down = url.contains('down');
    final path = none ? ['fetch', 'caption', 'frames'] : ['fetch', 'caption', 'match', 'details'];
    final at = DateTime.now().difference(began).inMilliseconds ~/ step.inMilliseconds;
    final failed = (down && at >= 1) || (none && at >= path.length);
    final done = !failed && at >= path.length;
    final last = down ? 0 : path.length - 1;
    return AnalyzeJob(
      id: id,
      status: failed ? 'failed' : (done ? 'done' : 'running'),
      found: !none && at >= 2 ? samplePlaces.length : null,
      pollAfter: const Duration(milliseconds: 300),
      stages: [
        for (final MapEntry(:key, :value) in _labels.entries)
          JobStage(key, value, () {
            final i = path.indexOf(key);
            if (i < 0) return at > 1 || failed ? StageState.skipped : StageState.pending;
            if (failed && i == last) return StageState.failed;
            if (i < at) return StageState.done;
            return i == at ? StageState.active : StageState.pending;
          }()),
      ],
      places: done ? [for (final p in samplePlaces) _from(p, url)] : const [],
      error: !failed
          ? null
          : down
              ? const ApiError('source_unavailable', '지금은 이 릴스를 불러올 수 없어요. 잠시 후 다시 시도해주세요.',
                  retryable: true)
              : const ApiError('not_found', '릴스에서 가게 정보를 찾지 못했어요.'),
    );
  }

  static Place _from(Place p, String url) => p.inReel(Place(name: '', reelUrl: url), match: p.match);

  @override
  Future<Place> details(Place candidate) async {
    await Future<void>.delayed(step);
    return Place.fromJson({
      ...candidate.toJson(),
      'placeId': 'demo-${candidate.name}', 'rating': 4.1, 'reviewCount': 128, 'menu': ['된장찌개 9,000원'],
    })!;
  }

  @override
  Future<List<Place>> lookup(String name, {LatLng? at, String? reelUrl}) async {
    await Future<void>.delayed(step);
    if (name.contains('없는')) {
      throw const ApiError('place_not_found', '그 이름의 가게를 찾지 못했어요. 동네 이름을 같이 적어보세요.');
    }
    return [_from(samplePlaces.first, reelUrl ?? '')];
  }
}
