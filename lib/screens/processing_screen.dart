import 'dart:io';
import 'package:flutter/material.dart';
import '../models/measurement_model.dart';
import '../services/native_bridge.dart';
import '../services/database_service.dart';
import 'result_screen.dart';

class ProcessingScreen extends StatefulWidget {
  final String imagePath;
  final double coinDiameterMm;

  const ProcessingScreen({
    super.key,
    required this.imagePath,
    this.coinDiameterMm = 23.0,
  });

  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  late Animation<double> _pulse;

  // Pipeline stages
  final List<_Stage> _stages = [
    _Stage('Checking Image Quality', Icons.blur_linear),
    _Stage('Validating Lighting',    Icons.wb_sunny_outlined),
    _Stage('Detecting Scale Coin',   Icons.radio_button_unchecked),
    _Stage('Correcting Perspective', Icons.crop_free),
    _Stage('Segmenting Pods',        Icons.scatter_plot_outlined),
    _Stage('Measuring Diameters',    Icons.straighten),
    _Stage('Saving Results',         Icons.save_outlined),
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

  Future<void> _runPipeline() async {
    try {
      final bridge = NativeBridge();

      // Stage 0: Blur check
      _advanceTo(0);
      final blur = await bridge.computeBlurScore(widget.imagePath);
      if (blur < 80) {
        _showWarning('Image may be blurry (score: ${blur.toStringAsFixed(0)}).\nProceed with caution.');
      }

      // Stage 1: Lighting
      _advanceTo(1);
      final lum = await bridge.computeLuminance(widget.imagePath);
      if (lum < 55 || lum > 225) {
        _showWarning('Lighting may be poor (luminance: ${lum.toStringAsFixed(0)}).');
      }

      // Stages 2-5: Main measurement pipeline (runs C++ in isolate-like fashion)
      _advanceTo(2);
      await Future.delayed(const Duration(milliseconds: 200)); // let UI update

      _advanceTo(3);
      final extIdx = widget.imagePath.lastIndexOf('.');
      final outPath = extIdx != -1 
          ? '${widget.imagePath.substring(0, extIdx)}_annotated.jpg'
          : '${widget.imagePath}_annotated.jpg';
          
      final session = await bridge.measureCardamoms(
        imagePath: widget.imagePath,
        coinDiameterMm: widget.coinDiameterMm,
        outPath: outPath,
      );

      // Fake visual progress through remaining stages
      for (int s = 4; s <= 5; s++) {
        _advanceTo(s);
        await Future.delayed(const Duration(milliseconds: 150));
      }

      // Stage 6: Save to DB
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
          MaterialPageRoute(
              builder: (_) => ResultScreen(session: savedSession)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString().replaceFirst('Exception: ', ''));
        _animCtrl.stop();
      }
    }
  }

  void _showWarning(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: Colors.orange[800],
      duration: const Duration(seconds: 3),
    ));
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
              // ── Header ────────────────────────────────────────────────────
              const SizedBox(height: 24),
              const Text('Processing',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                _errorMessage == null ? 'Please wait…' : 'An error occurred',
                style: TextStyle(
                    color: _errorMessage == null
                        ? Colors.white54
                        : Colors.redAccent,
                    fontSize: 14),
              ),

              const SizedBox(height: 32),

              // ── Image thumbnail ───────────────────────────────────────────
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  File(widget.imagePath),
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),

              const SizedBox(height: 32),

              // ── Stage list ────────────────────────────────────────────────
              Expanded(
                child: ListView.separated(
                  itemCount: _stages.length,
                  separatorBuilder: (_, s) => const SizedBox(height: 4),
                  itemBuilder: (_, i) {
                    final stage = _stages[i];
                    final done    = i < _currentStage;
                    final active  = i == _currentStage && _errorMessage == null;
                    final pending = i > _currentStage;

                    final Color textColor = pending ? Colors.white38 : Colors.white;

                    return AnimatedOpacity(
                      duration: const Duration(milliseconds: 300),
                      opacity: pending ? 0.4 : 1.0,
                      child: Row(
                        children: [
                          // Status icon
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
                          Text(stage.label,
                              style: TextStyle(
                                  color: textColor,
                                  fontSize: 14,
                                  fontWeight: active
                                      ? FontWeight.bold
                                      : FontWeight.normal)),
                          if (active) ...[
                            const Spacer(),
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colorScheme.primary),
                            ),
                          ]
                        ],
                      ),
                    );
                  },
                ),
              ),

              // ── Error retry button ────────────────────────────────────────
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                  textAlign: TextAlign.center,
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
