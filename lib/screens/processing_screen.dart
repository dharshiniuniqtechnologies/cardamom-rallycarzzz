import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;
import '../models/measurement_model.dart';
import '../services/native_bridge.dart';
import '../services/database_service.dart';
import '../services/yolo_service.dart';
import 'result_screen.dart';
import 'review_screen.dart';

class ProcessingScreen extends StatefulWidget {
  final String imagePath;
  final double coinDiameterMm;

  const ProcessingScreen({
    super.key,
    required this.imagePath,
    this.coinDiameterMm = 27.0, // Indian ₹10 coin = 27mm
  });

  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  late Animation<double> _pulse;

  final List<_Stage> _stages = [
    _Stage('Copying Image to Cache',    Icons.download_outlined),
    _Stage('Running YOLO AI Model',     Icons.auto_awesome),
    _Stage('Validating Coin',           Icons.radio_button_unchecked),
    _Stage('Segmenting Cardamom Pods',  Icons.scatter_plot_outlined),
    _Stage('Measuring Exact Diameters', Icons.straighten),
    _Stage('Grading Quality',           Icons.grade_outlined),
    _Stage('Saving Results',            Icons.save_outlined),
  ];
  int _currentStage = 0;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.8, end: 1.0).animate(
        CurvedAnimation(parent: _animCtrl, curve: Curves.easeInOut));
    _runPipeline();
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  void _advanceTo(int stage) {
    if (mounted) setState(() => _currentStage = stage);
  }

  /// Copies any image to the app's permanent Documents folder for stable access.
  Future<String> _ensureCachedImage(String sourcePath) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final dest = File('${docsDir.path}/cardamom_$ts.jpg');

    final sourceFile = File(sourcePath);
    if (await sourceFile.exists()) {
      await sourceFile.copy(dest.path);
    } else {
      throw Exception(
          'Source image not found.\nPlease re-capture or re-select the image.');
    }
    return dest.path;
  }

  Future<void> _runPipeline() async {
    try {
      final bridge = NativeBridge();

      // ── Stage 0: Copy image to stable cache path ────────────────────────────
      _advanceTo(0);
      final safeImagePath = await _ensureCachedImage(widget.imagePath);

      // ── Stage 1: Run YOLO model ─────────────────────────────────────────────
      // Decode image once here — we reuse pixels everywhere to avoid re-read errors
      _advanceTo(1);
      final imageBytes = await File(safeImagePath).readAsBytes();
      final decodedImage = img.decodeImage(imageBytes);
      if (decodedImage == null) throw Exception('Failed to decode image.');
      final int w = decodedImage.width;
      final int h = decodedImage.height;
      // Extract RGBA bytes ONCE — passed directly to C++ later
      final Uint8List rgbaPixels = decodedImage.getBytes(order: img.ChannelOrder.rgba);

      final docsDir2 = await getApplicationDocumentsDirectory();
      final ts2 = DateTime.now().millisecondsSinceEpoch;
      final outPath = '${docsDir2.path}/annotated_$ts2.jpg';

      final yolo = YoloService();
      final detections = await yolo.detect(safeImagePath);

      // ── Stage 2: Validate exactly ONE coin ─────────────────────────────────
      _advanceTo(2);
      final coins = detections.where((d) => d.classId == 1).toList();
      final pods  = detections.where((d) => d.classId == 0).toList();

      if (coins.isEmpty) {
        throw Exception(
            '❌ No reference coin detected!\n\nPlease place ONE coin in the image and try again.');
      }
      if (coins.length > 1) {
        throw Exception(
            '⚠️ ${coins.length} coins detected!\n\nPlease use exactly ONE reference coin.');
      }
      if (pods.isEmpty) {
        throw Exception(
            '❌ No cardamom pods detected!\n\nMake sure pods are visible and well-lit.');
      }

      // ── Stage 2.5: Show Review Screen to user ──────────────────────────────
      // User can adjust the coin circle and select coin type
      if (!mounted) return;
      final reviewResult = await Navigator.of(context).push<ReviewResult>(
        MaterialPageRoute(
          builder: (_) => ReviewScreen(
            imagePath:   safeImagePath,
            detections:  detections,
            imageWidth:  w,
            imageHeight: h,
          ),
        ),
      );

      // User cancelled the review screen
      if (reviewResult == null) {
        if (mounted) Navigator.of(context).pop();
        return;
      }

      final adjustedDetections = reviewResult.adjustedDetections;
      final confirmedCoinDiameter = reviewResult.coinDiameterMm;

      // ── Stage 3: Build combined label mask ─────────────────────────────────
      _advanceTo(3);
      // Use adjusted detections from review screen
      final adjustedCoins = adjustedDetections.where((d) => d.classId == 1).toList();
      final adjustedPods  = adjustedDetections.where((d) => d.classId == 0).toList();

      // Label mask: 0 = background, 1..N = object index
      final Uint8List labelMask = Uint8List(w * h);
      final List<int> classIds  = [0]; // index 0 = background

      // Coin always at label index 1
      classIds.add(1);
      final Uint8List coinMask = adjustedCoins[0].mask;
      for (int p = 0; p < w * h; p++) {
        if (coinMask[p] == 255) labelMask[p] = 1;
      }

      // Pods start at label index 2+
      for (int i = 0; i < adjustedPods.length; i++) {
        classIds.add(0);
        final Uint8List podMask = adjustedPods[i].mask;
        final int labelIdx = i + 2;
        for (int p = 0; p < w * h; p++) {
          if (podMask[p] == 255) labelMask[p] = labelIdx;
        }
      }

      final int numDetections = adjustedCoins.length + adjustedPods.length;

      // ── Stage 4: OpenCV measurement from YOLO masks ─────────────────────────
      _advanceTo(4);
      final session = await bridge.measureFromYolo(
        imagePath: safeImagePath,
        labelMask: labelMask,
        classIds: classIds,
        numDetections: numDetections,
        rgbaPixels: rgbaPixels,
        imageWidth: w,
        imageHeight: h,
        coinDiameterMm: confirmedCoinDiameter, // ← from user review!
        outPath: outPath,
      );

      // ── Stage 5: Grade quality (already in C++, just advance UI) ───────────
      _advanceTo(5);
      await Future.delayed(const Duration(milliseconds: 200));

      // ── Stage 6: Save to DB ─────────────────────────────────────────────────
      _advanceTo(6);
      final db = DatabaseService();
      final id = await db.insertSession(session);
      final savedSession = MeasurementSession(
        id: id,
        imagePath: session.imagePath,
        annotatedImagePath: session.annotatedImagePath,
        timestamp: session.timestamp,
        coinRadiusPx: session.coinRadiusPx,
        scaleMmPerPx: session.scaleMmPerPx,
        pods: session.pods,
      );

      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => ResultScreen(session: savedSession)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _errorMessage = e.toString().replaceFirst('Exception: ', ''));
        _animCtrl.stop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: const Color(0xFF0D1B0D),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 24),
              const Text('Processing',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                _errorMessage == null ? 'AI Analysis in progress…' : 'An error occurred',
                style: TextStyle(
                    color: _errorMessage == null
                        ? Colors.white54
                        : Colors.redAccent,
                    fontSize: 14),
              ),
              const SizedBox(height: 32),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  File(widget.imagePath),
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    height: 180,
                    color: Colors.white12,
                    child: const Icon(Icons.image_not_supported,
                        color: Colors.white38, size: 48),
                  ),
                ),
              ),
              const SizedBox(height: 32),
              Expanded(
                child: ListView.separated(
                  itemCount: _stages.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (_, i) {
                    final stage   = _stages[i];
                    final done    = i < _currentStage;
                    final active  = i == _currentStage && _errorMessage == null;
                    final pending = i > _currentStage;

                    return AnimatedOpacity(
                      duration: const Duration(milliseconds: 300),
                      opacity: pending ? 0.4 : 1.0,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 32,
                            child: done
                                ? const Icon(Icons.check_circle,
                                    color: Color(0xFF4CAF50), size: 22)
                                : active
                                    ? ScaleTransition(
                                        scale: _pulse,
                                        child: Icon(stage.icon,
                                            color: colorScheme.primary,
                                            size: 22),
                                      )
                                    : Icon(stage.icon,
                                        color: Colors.white24, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(stage.label,
                                style: TextStyle(
                                    color: pending
                                        ? Colors.white38
                                        : Colors.white,
                                    fontSize: 14,
                                    fontWeight: active
                                        ? FontWeight.bold
                                        : FontWeight.normal)),
                          ),
                          if (active)
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colorScheme.primary),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.red.withOpacity(0.4))),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Go Back & Retry'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red[900]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Stage {
  final String label;
  final IconData icon;
  const _Stage(this.label, this.icon);
}
