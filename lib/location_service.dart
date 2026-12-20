import 'dart:async';
import 'dart:io';

import 'package:geolocator/geolocator.dart';
import 'package:native_exif/native_exif.dart';

enum LocationStartResult { ok, serviceDisabled, denied, deniedForever }

/// 촬영 시 바로 쓸 수 있도록 현재 위치를 백그라운드로 계속 받아 두고,
/// 사진 파일의 EXIF 에 GPS 정보를 기록한다.
class LocationService {
  StreamSubscription<Position>? _subscription;
  Position? _lastPosition;

  bool get isRunning => _subscription != null;

  /// 위치 수신 시작. [requestPermission] 이 true 면 권한이 없을 때 요청한다.
  Future<LocationStartResult> start({bool requestPermission = true}) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return LocationStartResult.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && requestPermission) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      return LocationStartResult.deniedForever;
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      return LocationStartResult.denied;
    }

    if (_subscription == null) {
      _lastPosition ??= await Geolocator.getLastKnownPosition();
      _subscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen(
        (position) => _lastPosition = position,
        onError: (Object e) => print('위치 수신 오류: $e'),
      );
    }
    return LocationStartResult.ok;
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
  }

  /// 촬영 시점에 쓸 위치. 최근 2분 안의 위치가 있으면 그것을, 없으면 잠깐 측정한다.
  Future<Position?> currentPosition() async {
    final last = _lastPosition;
    if (last != null &&
        DateTime.now().difference(last.timestamp) < const Duration(minutes: 2)) {
      return last;
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 3),
        ),
      );
      _lastPosition = position;
      return position;
    } catch (e) {
      print('현재 위치 측정 실패: $e');
      return last; // 오래된 위치라도 있으면 사용
    }
  }

  /// 사진 파일 EXIF 에 GPS 좌표 기록
  static Future<bool> writeGpsExif(File photo, Position position) async {
    Exif? exif;
    try {
      exif = await Exif.fromPath(photo.path);
      final values = <String, Object>{
        'GPSLatitude': position.latitude.abs().toString(),
        'GPSLatitudeRef': position.latitude >= 0 ? 'N' : 'S',
        'GPSLongitude': position.longitude.abs().toString(),
        'GPSLongitudeRef': position.longitude >= 0 ? 'E' : 'W',
      };
      await exif.writeAttributes(values);
      return true;
    } catch (e) {
      print('GPS EXIF 기록 실패: $e');
      return false;
    } finally {
      await exif?.close();
    }
  }
}
