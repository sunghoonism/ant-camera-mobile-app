import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';




import 'settings.dart';
import 'permissions.dart';
import 'camera_view.dart';
import 'location_service.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ant Camera',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.lightGreen),
        useMaterial3: true,
      ),
      home: const AntCameraScreen(),
    );
  }
}
class AntCameraScreen extends StatefulWidget {
  const AntCameraScreen({super.key});

  @override
  State<AntCameraScreen> createState() => _AntCameraScreenState();
}

class _AntCameraScreenState extends State<AntCameraScreen>
    with WidgetsBindingObserver {
  final List<String> defaultTags = ['my', 'home', 'company', 'school', 'etc'];
  List<String> tags = [];
  String? selectedTag = "etc";
  bool _isCustomPath = false;
  final TextEditingController _tagController = TextEditingController();
  
  // 사진 저장 위치 관련 변수
  String? _photoSavePath;
  final TextEditingController _pathController = TextEditingController();

  // 위치 정보 저장 상태
  bool _saveLocationInfo = true; // 기본값: GPS 켜짐
  final LocationService _locationService = LocationService();

  // 화면 위쪽 알림 (아래쪽 SnackBar 는 촬영 버튼을 가려서 위쪽에 직접 표시)
  String? _topMessage;
  String? _topMessageDetail;
  Timer? _topMessageTimer;

  static const String _antGalleryPackage = 'com.ant_revolution.ant_gallary';
  static const MethodChannel _appsChannel = MethodChannel('ant_camera/apps');
  
  // 권한 상태
  bool _permissionsGranted = false;
  
  // 폴더 선택 중복 실행 방지
  bool _isSelectingFolder = false;

  @override
  void initState() {
    super.initState();
    print('========== AntCamera 앱 시작 ==========');
    print('initState 호출됨');
    _loadTags();
    _loadSavePath();
    _loadSelectedTag();
    WidgetsBinding.instance.addObserver(this);
    _checkAndRequestPermissions();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 백그라운드에서는 위치 수신을 멈춰 배터리를 아낀다.
    if (state == AppLifecycleState.paused) {
      _locationService.stop();
    } else if (state == AppLifecycleState.resumed) {
      _syncLocationService();
    }
  }

  // 권한 확인 및 요청
  Future<void> _checkAndRequestPermissions() async {
    final result = await PermissionManager.checkAndRequestPermissions(context);
    if (!mounted) return;
    setState(() {
      _permissionsGranted = result;
    });
    _syncLocationService();
  }

  // GPS 설정에 맞춰 위치 수신 시작/중지 (권한 요청은 하지 않음)
  Future<void> _syncLocationService() async {
    if (_saveLocationInfo) {
      await _locationService.start(requestPermission: false);
    } else {
      _locationService.stop();
    }
  }

  // GPS 버튼: 위치 정보 저장 켜기/끄기
  Future<void> _toggleLocation() async {
    bool enable = !_saveLocationInfo;
    String message = enable ? 'GPS on: location will be saved' : 'GPS off';

    if (enable) {
      final result = await _locationService.start();
      switch (result) {
        case LocationStartResult.ok:
          break;
        case LocationStartResult.serviceDisabled:
          enable = false;
          message = 'Please turn on location services on your device.';
        case LocationStartResult.denied:
          enable = false;
          message = 'Location permission is required for GPS.';
        case LocationStartResult.deniedForever:
          enable = false;
          message = 'Location permission is blocked. Please allow it in settings.';
      }
    } else {
      _locationService.stop();
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saveLocationInfo', enable);
    if (!mounted) return;
    setState(() => _saveLocationInfo = enable);
    _showTopMessage(message);
  }

  // 화면 위쪽에 잠깐 메시지 표시. [detail] 이 있으면 'View Details' 버튼으로 보여준다.
  void _showTopMessage(
    String message, {
    String? detail,
    Duration duration = const Duration(seconds: 2),
  }) {
    _topMessageTimer?.cancel();
    setState(() {
      _topMessage = message;
      _topMessageDetail = detail;
    });
    _topMessageTimer = Timer(duration, () {
      if (mounted) setState(() => _topMessage = null);
    });
  }

  Widget _buildTopMessage() {
    final message = _topMessage;
    return Positioned(
      top: 62, // 플래시/GPS 버튼 줄 바로 아래
      left: 12,
      right: 12,
      child: IgnorePointer(
        // 메시지가 없거나 상세 버튼이 없으면 터치를 카메라 화면으로 통과시킨다.
        ignoring: message == null || _topMessageDetail == null,
        child: AnimatedOpacity(
          opacity: message == null ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: const EdgeInsets.only(left: 14, right: 4),
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      message ?? '',
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ),
                ),
                if (_topMessageDetail != null)
                  TextButton(
                    onPressed: () => _showTopMessage(
                      _topMessageDetail!,
                      duration: const Duration(seconds: 3),
                    ),
                    child: const Text(
                      'View Details',
                      style: TextStyle(color: Colors.lightGreenAccent),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Ant Gallery 앱 실행 (없으면 플레이스토어 페이지로 이동)
  Future<void> _openAntGallery() async {
    try {
      final result = await _appsChannel.invokeMethod<String>(
        'openAppOrStore',
        {'packageName': _antGalleryPackage},
      );
      if (result == 'failed' && mounted) {
        _showTopMessage('Could not open Ant Gallery or Play Store.');
      }
    } catch (e) {
      print('Ant Gallery 실행 실패: $e');
      if (mounted) _showTopMessage('Could not open Ant Gallery.');
    }
  }

  Future<void> _loadTags() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTags = prefs.getStringList('tags');
    
    setState(() {
      tags = savedTags ?? List.from(defaultTags);
    });
  }



  // 저장 경로를 불러오는 함수
  Future<void> _loadSavePath() async {
    final settings = await SettingsDialog.loadSavePath();
    setState(() {
      _photoSavePath = settings['photoSavePath'];
      _isCustomPath = settings['isCustomPath'];
      _saveLocationInfo = settings['saveLocationInfo'];
      _pathController.text = settings['photoSavePath'];
    });
    _syncLocationService();
  }

  // 기본 사진 저장 경로 가져오기
  Future<String> _getDefaultPhotoPath() async {
    return await SettingsDialog.getDefaultPhotoPath();
  }



  // 선택된 태그 불러오기
  Future<void> _loadSelectedTag() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTag = prefs.getString('selectedTag');
    if (savedTag != null) {
      setState(() {
        selectedTag = savedTag;
      });
    }
  }

  // 선택된 태그 저장
  Future<void> _saveSelectedTag(String tag) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selectedTag', tag);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationService.stop();
    _topMessageTimer?.cancel();
    _tagController.dispose();
    _pathController.dispose();
    super.dispose();
  }

  // 설정 다이얼로그 표시
  void _showSettingsDialog() {
    SettingsDialog.showSettingsDialog(
      context,
      pathController: _pathController,
      saveLocationInfo: _saveLocationInfo,
      isSelectingFolder: _isSelectingFolder,
      onSelectingFolderChanged: (value) {
        setState(() {
          _isSelectingFolder = value;
        });
      },
      onSaveLocationInfoChanged: (value) {
        setState(() {
          _saveLocationInfo = value;
        });
        _syncLocationService();
      },
      onPathChanged: (path, isCustom) {
        setState(() {
          _photoSavePath = path;
          _isCustomPath = isCustom;
          _pathController.text = path;
        });
      },
      tags: tags,
      selectedTag: selectedTag,
      photoSavePath: _photoSavePath,
      onTagsChanged: (newTags) {
        setState(() {
          tags = newTags;
        });
      },
      onSelectedTagChanged: (newSelectedTag) {
        setState(() {
          selectedTag = newSelectedTag;
        });
      },
    );
  }





  // 촬영한 사진을 저장할 전체 경로 생성 (태그별 폴더)
  Future<String> _buildPhotoPath() async {
    // 사용자가 설정한 경로가 있으면 그것을 사용, 없으면 기본 경로 사용
    final String baseSavePath = (_isCustomPath && _photoSavePath != null)
        ? _photoSavePath!
        : await _getDefaultPhotoPath();
    final fileName = 'ANT_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final tag = selectedTag;
    final targetDir = tag != null ? '$baseSavePath/$tag' : baseSavePath;

    try {
      await Directory(targetDir).create(recursive: true);
      return '$targetDir/$fileName';
    } catch (e) {
      print('저장 폴더 생성 실패: $e → 앱 내부 저장소 사용');
      final appDir = await getApplicationDocumentsDirectory();
      final appPath = tag != null
          ? '${appDir.path}/AntCamera/$tag'
          : '${appDir.path}/AntCamera';
      await Directory(appPath).create(recursive: true);
      return '$appPath/$fileName';
    }
  }

  // 사진 저장 완료 알림
  Future<void> _onPhotoSaved(File file) async {
    // GPS 가 켜져 있으면 사진 EXIF 에 위치 기록
    bool? gpsSaved;
    if (_saveLocationInfo) {
      final position = await _locationService.currentPosition();
      gpsSaved = position != null &&
          await LocationService.writeGpsExif(file, position);
    }

    if (!mounted) return;
    final directory = file.parent.path;
    String message = selectedTag != null
        ? 'Photo saved in [$selectedTag] folder'
        : 'Photo saved in default folder';
    if (gpsSaved == false) message += ' (no GPS fix)';

    // 촬영 버튼을 가리지 않도록 화면 위쪽에 표시 (연속 촬영 시 새 메시지로 교체)
    _showTopMessage(message, detail: 'Save Path: $directory');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: _permissionsGranted 
        ? Stack(
          children: [
            // 카메라 영역을 SafeArea 내부에 배치하고 화면 비율에 맞게 조정
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 60),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8), // 테두리 반경 감소
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: AntCameraView(
                      pathBuilder: _buildPhotoPath,
                      onPhotoSaved: _onPhotoSaved,
                      locationEnabled: _saveLocationInfo,
                      onLocationToggle: _toggleLocation,
                      onError: (e) {
                        if (!mounted) return;
                        _showTopMessage(
                          'Error saving photo: $e',
                          duration: const Duration(seconds: 4),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),

            // 촬영/GPS 알림 (화면 위쪽)
            _buildTopMessage(),

            // 하단 태그 영역
            Positioned(
              bottom: 10,
              left: 0,
              right: 0,
              height: 40, // 높이 줄임
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                color: Colors.black,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // 태그 버튼들을 담는 리스트뷰
                    Expanded(
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.zero, // 패딩 제거
                        children: [
                          // 모든 태그 버튼 생성
                          ...tags.map((tag) => _buildTagButton(tag)),
                        ],
                      ),
                    ),
                    // 설정 아이콘을 리스트뷰 밖으로 빼서 오른쪽에 배치
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.settings, color: Colors.white, size: 18), // 아이콘 크기 줄임
                        padding: const EdgeInsets.all(4), // 패딩 줄임
                        constraints: const BoxConstraints(), // 제약 조건 제거
                        onPressed: () {
                          print('설정 버튼 클릭됨');
                          _showSettingsDialog();
                        },
                      ),
                    ),
                    // Ant Gallery 바로가기 (Android 전용, 미설치 시 플레이스토어로 이동)
                    if (Platform.isAndroid)
                      IconButton(
                        icon: const Icon(Icons.photo_library, color: Colors.white, size: 20),
                        padding: const EdgeInsets.only(left: 10, right: 4, top: 4, bottom: 4),
                        constraints: const BoxConstraints(),
                        tooltip: 'Open Ant Gallery',
                        onPressed: _openAntGallery,
                      ),
                  ],
                ),
              ),
            ),
          ],
        )
        : Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.no_photography,
                color: Colors.white70,
                size: 56,
              ),
              const SizedBox(height: 16),
              const Text(
                'Camera and storage permissions are required.',
                style: TextStyle(color: Colors.white, fontSize: 18),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  _checkAndRequestPermissions();
                },
                child: const Text('Request Permissions'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 태그 버튼 생성 함수 - 더 작게 조정
  Widget _buildTagButton(String? tag) {
    // 태그가 현재 선택된 태그와 일치하는지 확인
    final bool isSelected = tag == selectedTag;
    final String displayText = tag ?? 'etc';

    return Container(
      margin: const EdgeInsets.only(right: 10), // 마진 줄임
      child: ElevatedButton(
        onPressed: () {
          setState(() {
            selectedTag = tag ?? "etc"; // null을 "선택안함"으로 처리
          });
          _saveSelectedTag(selectedTag!); // 선택된 태그 저장
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: isSelected ? Colors.blue : Colors.black.withValues(alpha: 0.5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), // 패딩 더 줄임
          minimumSize: const Size(10, 24), // 크기 더 줄임
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        child: Text(
          displayText,
          style: TextStyle(
            color: Colors.white,
            fontSize: 16, // 폰트 크기 더 줄임
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

