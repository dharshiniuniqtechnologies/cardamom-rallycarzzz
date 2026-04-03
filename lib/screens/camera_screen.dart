import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'processing_screen.dart';
import 'history_screen.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _isInit = false;
  bool _isCapturing = false;
  bool _permissionDenied = false;
  bool _isFlashOn = false;
  double _coinDiameterMm = 27.0;

  static const Map<String, double> _coinOptions = {
    'Indian ₹10 (27 mm)': 27.0,
    'Indian ₹5 (23 mm)': 23.0,
    'Indian ₹2 (25 mm)': 25.0,
    'Indian ₹1 (21.9 mm)': 21.9,
    'US Quarter (24.26 mm)': 24.26,
    'Euro €1 (23.25 mm)': 23.25,
    'Custom…': -1,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestPermissionAndInit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      ctrl.dispose();
      if (mounted) setState(() => _isInit = false);
    } else if (state == AppLifecycleState.resumed) {
      _requestPermissionAndInit();
    }
  }

  Future<void> _requestPermissionAndInit() async {
    // Ask for camera permission at runtime
    final status = await Permission.camera.request();
    if (!mounted) return;

    if (status.isGranted) {
      setState(() => _permissionDenied = false);
      await _initCamera();
    } else {
      setState(() {
        _permissionDenied = true;
        _isInit = false;
      });
    }
  }

  Future<void> _initCamera() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) return;

    final ctrl = CameraController(
      cameras.first,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await ctrl.initialize();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      _controller = ctrl;
      setState(() => _isInit = true);
    } catch (e) {
      debugPrint('Camera init error: $e');
      ctrl.dispose();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _takePicture() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isTakingPicture || _isCapturing) return;

    setState(() => _isCapturing = true);
    try {
      final XFile image = await ctrl.takePicture();
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ProcessingScreen(
              imagePath: image.path,
              coinDiameterMm: _coinDiameterMm,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  void _toggleFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    try {
      final newMode = _isFlashOn ? FlashMode.off : FlashMode.torch;
      await ctrl.setFlashMode(newMode);
      setState(() => _isFlashOn = !_isFlashOn);
    } catch (e) {
      debugPrint('Flash error: $e');
    }
  }

  Future<void> _pickGalleryImage() async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: ImageSource.gallery);
      if (file != null && mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ProcessingScreen(
              imagePath: file.path,
              coinDiameterMm: _coinDiameterMm,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showCoinPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A2A1A),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white30,
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 16),
            const Text('Select Reference Coin',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ..._coinOptions.entries.map((e) => ListTile(
                  title: Text(e.key,
                      style: const TextStyle(color: Colors.white70)),
                  trailing: _coinDiameterMm == e.value
                      ? const Icon(Icons.check_circle,
                          color: Color(0xFF4CAF50))
                      : null,
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (e.value == -1) {
                      await _showCustomDiameterDialog();
                    } else {
                      setState(() => _coinDiameterMm = e.value);
                    }
                  },
                )),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomDiameterDialog() async {
    final ctrl = TextEditingController(text: _coinDiameterMm.toString());
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2A1A),
        title: const Text('Custom Coin Diameter',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            suffixText: 'mm',
            suffixStyle: TextStyle(color: Colors.white54),
            enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF4CAF50))),
            focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF81C784))),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel',
                  style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text)),
              child: const Text('OK',
                  style: TextStyle(color: Color(0xFF4CAF50)))),
        ],
      ),
    );
    if (result != null && result > 0) {
      setState(() => _coinDiameterMm = result);
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Build
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: _permissionDenied
          ? _buildPermissionDenied()
          : !_isInit
              ? const Center(child: CircularProgressIndicator(color: Color(0xFF4CAF50)))
              : _buildCamera(),
    );
  }

  Widget _buildPermissionDenied() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.camera_alt_outlined, color: Colors.white38, size: 72),
            const SizedBox(height: 24),
            const Text('Camera Permission Required',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            const Text(
                'Please grant camera access so the app can capture cardamom images.',
                style: TextStyle(color: Colors.white54, fontSize: 14),
                textAlign: TextAlign.center),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: () async {
                final opened = await openAppSettings();
                if (!opened && mounted) {
                  _requestPermissionAndInit();
                }
              },
              icon: const Icon(Icons.settings),
              label: const Text('Open Settings'),
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32)),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _requestPermissionAndInit,
              child: const Text('Try Again',
                  style: TextStyle(color: Color(0xFF81C784))),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildCamera() {
    return Stack(
      // StackFit.expand: forces the Stack to fill the Scaffold body,
      // and each non-positioned child also expands to fill it.
      fit: StackFit.expand,
      children: [
        // ── 1) Camera preview – direct (non-positioned) child ─────────
        //    This gives the Stack its size.
        CameraPreview(_controller!),

        // ── 2) Viewfinder corner overlay ──────────────────────────────
        CustomPaint(painter: _ViewfinderPainter()),

        // ── 3) Top app bar ────────────────────────────────────────────
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Title
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Cardamom',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              shadows: [Shadow(blurRadius: 4)])),
                      Text('Measurement',
                          style: TextStyle(
                              color: const Color(0xFF81C784).withValues(alpha: 0.9),
                              fontSize: 13,
                              shadows: const [Shadow(blurRadius: 4)])),
                    ],
                  ),
                  Row(
                    children: [
                      // Flash icon
                      Container(
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: _isFlashOn ? Colors.white : Colors.black38,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: IconButton(
                          onPressed: _toggleFlash,
                          icon: Icon(
                            _isFlashOn ? Icons.flash_on : Icons.flash_off,
                            color: _isFlashOn ? Colors.black : Colors.white,
                          ),
                          tooltip: 'Toggle Flash',
                        ),
                      ),
                      // History icon
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.black38,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: IconButton(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const HistoryScreen()),
                          ),
                          icon: const Icon(Icons.history, color: Colors.white),
                          tooltip: 'History',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        // ── 4) Guidance text ──────────────────────────────────────────
        Positioned(
          top: 110,
          left: 0,
          right: 0,
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'Place cardamoms & a coin on a flat surface',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ),
        ),

        // ── 5) Bottom controls ────────────────────────────────────────
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildBottomBar(),
        ),
      ],
    );
  }

  Widget _buildBottomBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
          stops: [0.0, 1.0],
        ),
      ),
      // SafeArea only at the bottom so we respect navigation bar
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Coin size picker
              GestureDetector(
                onTap: _showCoinPicker,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.monetization_on_outlined,
                          color: Color(0xFF81C784), size: 20),
                      const SizedBox(width: 6),
                      Text(
                        '${_coinDiameterMm.toStringAsFixed(1)} mm',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),

              // Shutter button
              GestureDetector(
                onTap: _isCapturing ? null : _takePicture,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isCapturing
                        ? const Color(0xFF4CAF50)
                        : Colors.white.withValues(alpha: 0.15),
                    border: Border.all(color: Colors.white, width: 3.5),
                    boxShadow: const [
                      BoxShadow(
                          color: Colors.black38,
                          blurRadius: 12,
                          spreadRadius: 2),
                    ],
                  ),
                  child: _isCapturing
                      ? const Center(
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2.5))
                      : const Icon(Icons.camera_alt,
                          color: Colors.white, size: 32),
                ),
              ),

              // Gallery button
              GestureDetector(
                onTap: _isCapturing ? null : _pickGalleryImage,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Icon(Icons.photo_library, color: Colors.white70, size: 24),
                ),
              ),

              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Viewfinder corner marks
// ─────────────────────────────────────────────────────────────────────────────

class _ViewfinderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF4CAF50)
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Leave room for the top bar and bottom controls
    const hMargin = 32.0;
    const vTop = 96.0;
    const vBottom = 140.0;
    const cornerLen = 28.0;

    final rect = Rect.fromLTRB(
        hMargin, vTop, size.width - hMargin, size.height - vBottom);

    void drawCorner(double x, double y, double sx, double sy) {
      canvas.drawLine(Offset(x, y), Offset(x + sx * cornerLen, y), paint);
      canvas.drawLine(Offset(x, y), Offset(x, y + sy * cornerLen), paint);
    }

    drawCorner(rect.left, rect.top, 1, 1);
    drawCorner(rect.right, rect.top, -1, 1);
    drawCorner(rect.left, rect.bottom, 1, -1);
    drawCorner(rect.right, rect.bottom, -1, -1);

    // Centre crosshair (faint)
    paint
      ..color = Colors.white30
      ..strokeWidth = 1.0;
    final cx = size.width / 2;
    final cy = (rect.top + rect.bottom) / 2;
    canvas.drawLine(Offset(cx - 10, cy), Offset(cx + 10, cy), paint);
    canvas.drawLine(Offset(cx, cy - 10), Offset(cx, cy + 10), paint);
  }

  @override
  bool shouldRepaint(_ViewfinderPainter _) => false;
}
