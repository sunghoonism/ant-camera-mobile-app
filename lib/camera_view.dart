import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 촬영한 사진을 저장할 전체 파일 경로를 돌려주는 함수
typedef PhotoPathBuilder = Future<String> Function();

/// 사진 비율. 카메라가 직접 해당 비율로 찍도록 해상도 프리셋으로 선택한다.
enum PhotoAspect {
  /// 4:3 - 센서 최대 해상도 (대부분 12MP 이상)
  ratio4x3('4:3', ResolutionPreset.max),

  /// 16:9 - 최대 4K(3840x2160, 약 8MP), 미지원 기기는 그 아래 16:9 해상도
  ratio16x9('16:9', ResolutionPreset.ultraHigh);

  const PhotoAspect(this.label, this.preset);
  final String label;
  final ResolutionPreset preset;
}

/// 공식 `camera` 패키지 기반 카메라 화면.
///
/// 미리보기, 촬영, 플래시 전환, 전/후면 전환, 핀치 줌, 탭 초점을 제공하고
/// 촬영한 사진은 [pathBuilder]가 돌려준 경로로 옮겨 저장한다.
class AntCameraView extends StatefulWidget {
  const AntCameraView({
    super.key,
    required this.pathBuilder,
    this.onPhotoSaved,
    this.onError,
    this.locationEnabled = false,
    this.onLocationToggle,
  });

  final PhotoPathBuilder pathBuilder;
  final void Function(File file)? onPhotoSaved;
  final void Function(Object error)? onError;

  /// GPS(위치 정보 저장) 켜짐 여부와 토글 콜백. 콜백이 없으면 버튼을 숨긴다.
  final bool locationEnabled;
  final VoidCallback? onLocationToggle;

  @override
  State<AntCameraView> createState() => _AntCameraViewState();
}

class _AntCameraViewState extends State<AntCameraView>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  CameraDescription? _currentCamera;

  String? _errorMessage;
  bool _isTakingPicture = false;
  bool _showShutterFlash = false;
  File? _lastPhoto;

  FlashMode _flashMode = FlashMode.off;

  static const String _aspectPrefKey = 'photoAspect';
  PhotoAspect _aspect = PhotoAspect.ratio4x3;
  bool _isReconfiguring = false;

  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;

  Offset? _focusPoint;
  Timer? _focusTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setupCameras();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (state == AppLifecycleState.inactive) {
      // 백그라운드로 갈 때 카메라를 놓아줘야 다른 앱이 사용할 수 있다.
      if (controller == null || !controller.value.isInitialized) return;
      _controller = null;
      controller.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && _currentCamera != null) {
        _initController(_currentCamera!);
      }
    }
  }

  Future<void> _setupCameras() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAspect = prefs.getString(_aspectPrefKey);
      _aspect = PhotoAspect.values.firstWhere(
        (a) => a.name == savedAspect,
        orElse: () => PhotoAspect.ratio4x3,
      );
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() => _errorMessage = 'No camera found on this device.');
        return;
      }
      final back = _cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras.first,
      );
      await _initController(back);
    } on CameraException catch (e) {
      _handleCameraException(e);
    }
  }

  Future<void> _initController(CameraDescription description) async {
    final oldController = _controller;
    _controller = null;
    if (mounted) setState(() {});
    await oldController?.dispose();

    final controller = CameraController(
      description,
      _aspect.preset,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    _currentCamera = description;

    try {
      await controller.initialize();
      // 초기화 도중 화면이 사라졌거나 다른 컨트롤러로 바뀐 경우
      if (!mounted || _currentCamera != description) {
        await controller.dispose();
        return;
      }

      final results = await Future.wait([
        controller.getMinZoomLevel(),
        controller.getMaxZoomLevel(),
      ]);
      _minZoom = results[0];
      _maxZoom = results[1];
      // 최신 기기는 최소 줌이 0.6x(초광각)인 경우가 있어 기본 1.0x 로 시작한다.
      _currentZoom = 1.0.clamp(_minZoom, _maxZoom).toDouble();
      if (_currentZoom != _minZoom) {
        try {
          await controller.setZoomLevel(_currentZoom);
        } on CameraException {
          _currentZoom = _minZoom;
        }
      }

      try {
        await controller.setFlashMode(_flashMode);
      } on CameraException {
        // 전면 카메라 등 플래시가 없는 경우
        _flashMode = FlashMode.off;
      }

      setState(() {
        _controller = controller;
        _errorMessage = null;
      });
    } on CameraException catch (e) {
      await controller.dispose();
      _handleCameraException(e);
    }
  }

  void _handleCameraException(CameraException e) {
    debugPrint('CameraException: ${e.code} ${e.description}');
    final message = switch (e.code) {
      'CameraAccessDenied' ||
      'CameraAccessDeniedWithoutPrompt' ||
      'CameraAccessRestricted' =>
        'Camera access was denied. Please allow it in settings.',
      _ => 'Camera error: ${e.description ?? e.code}',
    };
    if (mounted) setState(() => _errorMessage = message);
    widget.onError?.call(e);
  }

  Future<void> _takePicture() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isTakingPicture ||
        controller.value.isTakingPicture) {
      return;
    }

    setState(() {
      _isTakingPicture = true;
      _showShutterFlash = true;
    });
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _showShutterFlash = false);
    });

    try {
      final XFile shot = await controller.takePicture();
      final targetPath = await widget.pathBuilder();
      await shot.saveTo(targetPath);

      // 플러그인이 만든 임시 파일 정리
      if (shot.path != targetPath) {
        try {
          await File(shot.path).delete();
        } catch (_) {}
      }

      final saved = File(targetPath);
      debugPrint('사진 저장 완료: $targetPath');
      if (mounted) setState(() => _lastPhoto = saved);
      widget.onPhotoSaved?.call(saved);
    } on CameraException catch (e) {
      _handleCameraException(e);
    } catch (e) {
      debugPrint('사진 저장 실패: $e');
      widget.onError?.call(e);
    } finally {
      if (mounted) setState(() => _isTakingPicture = false);
    }
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (controller == null) return;
    // 손전등(torch) 모드는 촬영 전부터 불이 켜져 혼란스러우므로 제외
    const order = [FlashMode.off, FlashMode.auto, FlashMode.always];
    final next = order[(order.indexOf(_flashMode) + 1) % order.length];
    try {
      await controller.setFlashMode(next);
      setState(() => _flashMode = next);
    } on CameraException catch (e) {
      debugPrint('플래시 설정 실패: ${e.code}');
    }
  }

  // 사진 비율 전환 (4:3 <-> 16:9). 카메라를 새 해상도로 다시 연다.
  Future<void> _toggleAspect() async {
    final camera = _currentCamera;
    if (camera == null || _isReconfiguring || _isTakingPicture) return;
    final next = PhotoAspect
        .values[(_aspect.index + 1) % PhotoAspect.values.length];
    setState(() {
      _aspect = next;
      _isReconfiguring = true;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_aspectPrefKey, next.name);
      await _initController(camera);
    } finally {
      if (mounted) setState(() => _isReconfiguring = false);
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _currentCamera == null) return;
    if (_isReconfiguring || _isTakingPicture) return;
    final currentDirection = _currentCamera!.lensDirection;
    final next = _cameras.firstWhere(
      (c) => c.lensDirection != currentDirection,
      orElse: () =>
          _cameras[(_cameras.indexOf(_currentCamera!) + 1) % _cameras.length],
    );
    await _initController(next);
  }

  Future<void> _onTapPreview(TapUpDetails details, BoxConstraints box) async {
    final controller = _controller;
    if (controller == null) return;
    final point = Offset(
      details.localPosition.dx / box.maxWidth,
      details.localPosition.dy / box.maxHeight,
    );
    setState(() => _focusPoint = details.localPosition);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _focusPoint = null);
    });
    try {
      if (controller.value.focusPointSupported) {
        await controller.setFocusPoint(point);
      }
      if (controller.value.exposurePointSupported) {
        await controller.setExposurePoint(point);
      }
    } on CameraException catch (e) {
      debugPrint('초점 설정 실패: ${e.code}');
    }
  }

  Future<void> _onScaleUpdate(ScaleUpdateDetails details) async {
    final controller = _controller;
    if (controller == null || details.pointerCount < 2) return;
    final zoom = (_baseZoom * details.scale).clamp(_minZoom, _maxZoom);
    if (zoom == _currentZoom) return;
    setState(() => _currentZoom = zoom);
    try {
      await controller.setZoomLevel(zoom);
    } on CameraException catch (e) {
      debugPrint('줌 설정 실패: ${e.code}');
    }
  }

  IconData get _flashIcon => switch (_flashMode) {
        FlashMode.off => Icons.flash_off,
        FlashMode.auto => Icons.flash_auto,
        FlashMode.always || FlashMode.torch => Icons.flash_on,
      };

  @override
  Widget build(BuildContext context) {
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  setState(() => _errorMessage = null);
                  _setupCameras();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return Stack(
      children: [
        // 미리보기: 가로폭에 맞추고 아래쪽 정렬 (잘리지 않도록)
        Align(
          alignment: Alignment.bottomCenter,
          child: _buildPreview(controller),
        ),

        // 셔터 효과
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _showShutterFlash ? 0.6 : 0.0,
            duration: const Duration(milliseconds: 80),
            child: Container(color: Colors.black),
          ),
        ),

        // 상단 컨트롤
        Positioned(
          top: 10,
          left: 10,
          right: 10,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  _roundButton(icon: _flashIcon, onPressed: _toggleFlash),
                  if (widget.onLocationToggle != null) ...[
                    const SizedBox(width: 8),
                    _roundButton(
                      icon: widget.locationEnabled
                          ? Icons.location_on
                          : Icons.location_off,
                      onPressed: widget.onLocationToggle!,
                      color: widget.locationEnabled
                          ? Colors.lightGreenAccent
                          : Colors.white54,
                    ),
                  ],
                  const SizedBox(width: 8),
                  _ratioButton(),
                ],
              ),
              if (_maxZoom > _minZoom)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_currentZoom.toStringAsFixed(1)}x',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),

        // 하단 컨트롤: 마지막 사진 / 셔터 / 카메라 전환
        Positioned(
          left: 20,
          right: 20,
          bottom: 16,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildThumbnail(),
              _buildShutterButton(),
              _cameras.length > 1
                  ? _roundButton(
                      icon: Icons.cameraswitch, onPressed: _switchCamera)
                  : const SizedBox(width: 44),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreview(CameraController controller) {
    // value.aspectRatio 는 가로 기준(width/height)이므로 세로 화면에서는 뒤집는다.
    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;
    final ratio = isPortrait
        ? 1 / controller.value.aspectRatio
        : controller.value.aspectRatio;

    return AspectRatio(
      aspectRatio: ratio,
      child: CameraPreview(
        controller,
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _onTapPreview(d, box),
            onScaleStart: (_) => _baseZoom = _currentZoom,
            onScaleUpdate: _onScaleUpdate,
            child: Stack(
              children: [
                if (_focusPoint != null)
                  Positioned(
                    left: _focusPoint!.dx - 30,
                    top: _focusPoint!.dy - 30,
                    child: IgnorePointer(
                      child: Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.yellow, width: 1.5),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShutterButton() {
    return GestureDetector(
      onTap: _takePicture,
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        padding: const EdgeInsets.all(4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _isTakingPicture ? Colors.white54 : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail() {
    final photo = _lastPhoto;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white70),
      ),
      clipBehavior: Clip.antiAlias,
      child: photo == null
          ? null
          : Image.file(
              photo,
              key: ValueKey(photo.path),
              fit: BoxFit.cover,
              cacheWidth: 120,
              gaplessPlayback: true,
            ),
    );
  }

  // 현재 사진 비율을 글자로 보여주는 원형 버튼 (누르면 전환)
  Widget _ratioButton() {
    return Material(
      color: Colors.black.withValues(alpha: 0.5),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _toggleAspect,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Text(
              _aspect.label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    required VoidCallback onPressed,
    Color color = Colors.white,
  }) {
    return Material(
      color: Colors.black.withValues(alpha: 0.5),
      shape: const CircleBorder(),
      child: IconButton(
        icon: Icon(icon, color: color, size: 22),
        padding: const EdgeInsets.all(6),
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        onPressed: onPressed,
      ),
    );
  }
}
