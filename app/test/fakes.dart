import 'package:reeleat/core/api.dart';
import 'package:reeleat/core/device.dart';
import 'package:reeleat/core/models.dart';

const reel = 'https://www.instagram.com/reel/ABC123/';

const noodle = Place(name: '가나국수', category: '한식', address: '서울 마포구', lat: 37.56, lng: 126.92, placeId: '1', rating: 4.5, reviewCount: 1234, menu: [MenuItem('비빔국수', price: '9,000원')]);
const bakery = Place(name: '다라빵집', category: '카페/디저트', address: '서울 성동구', lat: 37.54, lng: 127.05, placeId: '2');
const unknown = Place(name: '바사식당', address: '연남동');

const yeonnam = Place(name: '사아돈카츠 연남점', category: '일식', address: '서울 마포구 연남동', lat: 37.56, lng: 126.92, placeId: '31');
const hongdae = Place(name: '사아돈카츠 홍대점', category: '일식', address: '서울 마포구 서교동', lat: 37.55, lng: 126.92);
const branches = Place(name: '사아돈카츠 연남점', category: '일식', address: '서울 마포구 연남동', lat: 37.56, lng: 126.92, placeId: '31', menu: [MenuItem('로스카츠', price: '12,000원')],
    match: PlaceMatch(level: MatchLevel.unsure, reason: 'branches', name: '사아돈카츠', area: '마포',
        candidates: [Candidate(yeonnam, inArea: true), Candidate(hongdae)]));

AnalyzeJob running(String id) => AnalyzeJob(id: id, status: 'running', stages: const [
      JobStage('fetch', '릴스 불러오기', StageState.done),
      JobStage('caption', '캡션에서 가게 찾기', StageState.active),
      JobStage('frames', '영상 장면에서 간판 읽기', StageState.pending),
    ]);
AnalyzeJob done(String id, List<Place> places) => AnalyzeJob(id: id, status: 'done', places: places);
AnalyzeJob failed(String id, ApiError e) => AnalyzeJob(id: id, status: 'failed', error: e);

/// 준비한 답을 차례로 준다. 답이 ApiError 면 던진다. 마지막 답은 계속 되풀이한다.
class FakeApi implements ReelApi {
  FakeApi({this.starts = const [], this.polls = const [], this.lookups = const [], this.detail = const []});

  final List<Object> starts;
  final List<Object> polls;
  final List<Object> lookups;
  final List<Object> detail;
  final List<Place> asked = [];
  int startCalls = 0, pollCalls = 0, lookupCalls = 0;
  final List<String> polledIds = [];

  T _next<T>(List<Object> answers, int i) {
    final a = answers[i < answers.length ? i : answers.length - 1];
    if (a is ApiError) throw a;
    return a as T;
  }

  @override
  Future<AnalyzeJob> startJob(String url, {LatLng? at}) async => _next(starts, startCalls++);

  @override
  Future<AnalyzeJob> getJob(String id, {required String url}) async {
    polledIds.add(id);
    return _next(polls, pollCalls++);
  }

  @override
  Future<List<Place>> lookup(String name, {LatLng? at, String? reelUrl}) async =>
      _next(lookups, lookupCalls++);

  @override
  Future<Place> details(Place candidate) async {
    asked.add(candidate);
    return _next(detail, asked.length - 1);
  }
}

class FakeDevice implements Device {
  const FakeDevice({this.here, this.clip});
  final LatLng? here;
  final String? clip;
  @override
  Future<LatLng?> location({bool ask = false}) async => here;
  @override
  Future<String?> copiedReel() async => clip;
}
