import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// 글자 값을 이름으로 넣고 꺼내는 저장소.
abstract class KeyValue {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// 캐시가 없는 API 를 쓴다. 공유 시트와 앱 본체가 서로 다른 엔진에서 같은 값을 읽기 때문이다.
class PrefsKeyValue implements KeyValue {
  final _prefs = SharedPreferencesAsync();
  @override
  Future<String?> read(String key) => _prefs.getString(key);
  @override
  Future<void> write(String key, String value) => _prefs.setString(key, value);
}

class MemoryKeyValue implements KeyValue {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// 내 가게와 아직 확인하지 않은 릴스. 기기 안에만 저장한다.
class PlaceStore extends ChangeNotifier {
  PlaceStore(this._kv, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const placesKey = 'places.v1';
  static const pendingKey = 'pending.v1';
  static const onboardedKey = 'onboarded.v1';
  static const seenClipKey = 'clipboard.seen.v1';

  final KeyValue _kv;
  final DateTime Function() _now;

  List<Place> _places = const [];
  List<PendingReel> _pending = const [];
  bool _onboarded = false;
  String? _seenClip;
  Future<void> _tail = Future.value();

  /// 최근에 저장한 것부터.
  List<Place> get places => _places;
  List<PendingReel> get pending => _pending;
  bool get onboarded => _onboarded;
  List<String> get listNames => {
        for (final p in _places)
          if (p.listName != null) p.listName!,
      }.toList();

  bool contains(String id) => _places.any((p) => p.id == id);
  Place? byId(String id) => _places.where((p) => p.id == id).firstOrNull;

  /// 읽고 고치고 쓰는 일을 한 줄로 세운다. 겹치면 나중 것이 앞의 저장을 지울 수 있다.
  Future<void> _run(Future<void> Function() task) {
    final next = _tail.then((_) => task());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<List<T>> _readList<T>(String key, T? Function(Object?) parse) async {
    final raw = await _kv.read(key);
    if (raw == null) return [];
    try {
      return [for (final item in jsonDecode(raw) as List) ?parse(item)];
    } on Object {
      // 읽을 수 없는 값을 다음 저장이 덮어쓰지 않게 따로 남겨 둔다.
      await _kv.write('$key.broken', raw);
      return [];
    }
  }

  Future<void> _reload() async {
    _places = await _readList(placesKey, Place.fromJson);
    _pending = await _readList(pendingKey, PendingReel.fromJson);
    _onboarded = await _kv.read(onboardedKey) == '1';
    _seenClip = await _kv.read(seenClipKey);
  }

  Future<void> load() => _run(() async {
        await _reload();
        notifyListeners();
      });

  Future<void> _edit(void Function() change) => _run(() async {
        await _reload();
        final places = _places, pending = _pending;
        change();
        if (!identical(places, _places)) {
          await _kv.write(placesKey, jsonEncode([for (final p in _places) p.toJson()]));
        }
        if (!identical(pending, _pending)) {
          await _kv.write(pendingKey, jsonEncode([for (final p in _pending) p.toJson()]));
        }
        notifyListeners();
      });

  /// 이미 있는 가게는 정보만 새로 바꾸고, 저장한 날과 가봤어요 표시는 그대로 둔다.
  Future<void> saveAll(Iterable<Place> incoming, {String? listName}) => _edit(() {
        final now = _now();
        final next = [..._places];
        for (final p in incoming.toList().reversed) {
          final at = next.indexWhere((x) => x.id == p.id);
          if (at < 0) {
            next.insert(0, p.copyWith(savedAt: now, infoAt: now, listName: () => listName));
          } else {
            final old = next[at];
            next[at] = p.copyWith(
              savedAt: old.savedAt,
              infoAt: now,
              visited: old.visited,
              listName: () => listName ?? old.listName,
            );
          }
        }
        _places = next;
      });

  Future<void> setVisited(String id, bool visited) => _edit(() {
        _places = [for (final p in _places) p.id == id ? p.copyWith(visited: visited) : p];
      });

  static const _infoLife = Duration(days: 7);

  /// 별점·메뉴를 받은 지 오래됐거나, 메뉴 사진이 생기기 전에 저장한 가게인가.
  bool stale(Place p) =>
      p.placeId != null && (p.infoAt == null || _now().difference(p.infoAt!) > _infoLife);

  /// 별점·전화·메뉴만 새것으로 바꾼다.
  Future<void> refresh(String id, Place info) => _edit(() {
        _places = [for (final p in _places) p.id == id ? p.copyWith(info: info, infoAt: _now()) : p];
      });

  Future<void> remove(String id) =>
      _edit(() => _places = [for (final p in _places) if (p.id != id) p]);

  /// 지운 것을 되돌린다. 저장한 날 순서대로 제자리에 들어간다.
  Future<void> restore(Place place) => _edit(() {
        if (contains(place.id)) return;
        final oldest = DateTime.fromMillisecondsSinceEpoch(0);
        final next = [..._places];
        final at = next.indexWhere(
            (p) => (p.savedAt ?? oldest).isBefore(place.savedAt ?? oldest));
        next.insert(at < 0 ? next.length : at, place);
        _places = next;
      });

  Future<void> keepPending(String url, {String? jobId}) => _edit(() {
        _pending = [
          PendingReel(url: url, jobId: jobId, addedAt: _now()),
          for (final p in _pending)
            if (p.url != url) p,
        ];
      });

  Future<void> dropPending(String url) =>
      _edit(() => _pending = [for (final p in _pending) if (p.url != url) p]);

  Future<void> finishOnboarding() => _run(() async {
        await _kv.write(onboardedKey, '1');
        _onboarded = true;
        notifyListeners();
      });

  /// 클립보드에서 본 릴스 가운데 아직 권하지 않은 것만 돌려준다.
  String? freshClip(String? url) {
    if (url == null || url == _seenClip) return null;
    if (_places.any((p) => p.reelUrl == url) || _pending.any((p) => p.url == url)) return null;
    return url;
  }

  Future<void> markClipSeen(String url) => _run(() async {
        await _kv.write(seenClipKey, url);
        _seenClip = url;
      });
}
