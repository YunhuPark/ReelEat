import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import 'api.dart';
import 'models.dart';
import 'reel_link.dart';

/// 위치·클립보드처럼 기기에 묻는 일. 안 되면 조용히 null 을 준다.
class Device {
  const Device();

  Future<bool> _allowed({required bool ask}) async {
    var p = await Geolocator.checkPermission();
    if (ask && p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.always || p == LocationPermission.whileInUse;
  }

  /// [ask] 가 false 면 권한 창을 띄우지 않는다. 분석이 늦어지지 않게 3초만 기다린다.
  Future<LatLng?> location({bool ask = false}) async {
    try {
      if (!await _allowed(ask: ask)) return null;
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 3),
        ),
      );
      return (lat: p.latitude, lng: p.longitude);
    } on Object {
      return _lastKnown();
    }
  }

  Future<LatLng?> _lastKnown() async {
    if (kIsWeb) return null;
    try {
      final p = await Geolocator.getLastKnownPosition();
      return p == null ? null : (lat: p.latitude, lng: p.longitude);
    } on Object {
      return null;
    }
  }

  /// 복사해 둔 릴스 주소. 웹은 붙여넣기 허용 창이 떠서 건너뛴다.
  Future<String?> copiedReel() async {
    if (kIsWeb) return null;
    try {
      if (!await Clipboard.hasStrings()) return null;
      return findReelUrl((await Clipboard.getData(Clipboard.kTextPlain))?.text);
    } on Object {
      return null;
    }
  }
}

double? kmBetween(LatLng? from, Place p) => from == null || !p.located
    ? null
    : Geolocator.distanceBetween(from.lat, from.lng, p.lat!, p.lng!) / 1000;

String kmLabel(double km) => km < 1
    ? '${(km * 100).round() * 10}m'
    : '${km < 10 ? km.toStringAsFixed(1) : km.round()}km';
