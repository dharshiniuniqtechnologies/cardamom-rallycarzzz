import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/yolo_detection.dart';

// ─── Coin type definitions ────────────────────────────────────────────────────
class CoinType {
  final String label;
  final double diameterMm;
  final String description;
  const CoinType(this.label, this.diameterMm, this.description);
}

const List<CoinType> kCoinTypes = [
  CoinType('₹1',     21.93, 'Indian ₹1 coin'),
  CoinType('₹2',     23.0,  'Indian ₹2 coin'),
  CoinType('₹5',     23.0,  'Indian ₹5 coin'),
  CoinType('₹10',    27.0,  'Indian ₹10 bimetallic'),
  CoinType('25¢',    24.26, 'US Quarter'),
  CoinType('Custom',  0.0,  'Enter your own'),
];

// ─── Result object ────────────────────────────────────────────────────────────
class ReviewResult {
  final List<YoloDetection> adjustedDetections;
  final double coinDiameterMm;
  ReviewResult(this.adjustedDetections, this.coinDiameterMm);
}

// ─── Ellipse state ────────────────────────────────────────────────────────────
class CoinEllipse {
  double cx, cy;   // center in IMAGE pixels
  double rx, ry;   // semi-axes in IMAGE pixels
  double angle;    // rotation in radians

  CoinEllipse({required this.cx, required this.cy,
               required this.rx, required this.ry, this.angle = 0});

  CoinEllipse copyWith({double? cx, double? cy,
                        double? rx, double? ry, double? angle}) =>
      CoinEllipse(
        cx: cx ?? this.cx, cy: cy ?? this.cy,
        rx: rx ?? this.rx, ry: ry ?? this.ry,
        angle: angle ?? this.angle,
      );

  /// Build a filled binary mask for this ellipse
  Uint8List buildMask(int imgW, int imgH) {
    final mask = Uint8List(imgW * imgH);
    final cosA = cos(angle), sinA = sin(angle);
    final rx2 = rx * rx, ry2 = ry * ry;

    final int y0 = max(0, (cy - max(rx, ry)).floor());
    final int y1 = min(imgH - 1, (cy + max(rx, ry)).ceil());
    final int x0 = max(0, (cx - max(rx, ry)).floor());
    final int x1 = min(imgW - 1, (cx + max(rx, ry)).ceil());

    for (int iy = y0; iy <= y1; iy++) {
      final double dy = iy - cy;
      for (int ix = x0; ix <= x1; ix++) {
        final double dx = ix - cx;
        final double lx = dx * cosA + dy * sinA;
        final double ly = -dx * sinA + dy * cosA;
        if ((lx * lx / rx2) + (ly * ly / ry2) <= 1.0) {
          mask[iy * imgW + ix] = 255;
        }
      }
    }
    return mask;
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// ReviewScreen
// ═══════════════════════════════════════════════════════════════════════════════
class ReviewScreen extends StatefulWidget {
  final String imagePath;
  final List<YoloDetection> detections;
  final int imageWidth;
  final int imageHeight;

  const ReviewScreen({
    super.key,
    required this.imagePath,
    required this.detections,
    required this.imageWidth,
    required this.imageHeight,
  });

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen>
    with TickerProviderStateMixin {

  // Coin ellipse (in IMAGE pixels)
  late CoinEllipse _ellipse;
  late CoinEllipse _resetEllipse; // snapshot for reset

  // Coin type
  int    _coinTypeIdx  = 3;   // default ₹10
  double _customDiamMm = 27.0;
  final  _customCtrl   = TextEditingController(text: '27.0');

  // UI state
  bool _editMode = false;  // true=edit overlay, false=zoom/pan
  bool _isLoading = false;

  final _transformCtrl  = TransformationController();
  late final TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _initEllipse();
  }

  void _initEllipse() {
    final coins = widget.detections.where((d) => d.classId == 1).toList();
    if (coins.isNotEmpty) {
      final coin = coins.first;
      final mask = coin.mask;
      final int w = widget.imageWidth;
      final int h = widget.imageHeight;

      int minX = w, maxX = 0;
      int minY = h, maxY = 0;
      bool found = false;

      // Extract tight bounds directly from segmentation mask
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          if (mask[y * w + x] > 0) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            found = true;
          }
        }
      }

      if (found && maxX > minX && maxY > minY) {
        _ellipse = CoinEllipse(
          cx: (minX + maxX) / 2.0,
          cy: (minY + maxY) / 2.0,
          rx: (maxX - minX) / 2.0,
          ry: (maxY - minY) / 2.0,
        );
      } else {
        // Fallback to bounding box if mask is somehow empty
        final b = coin.bbox;
        _ellipse = CoinEllipse(
          cx: (b.left + b.right)  / 2,
          cy: (b.top  + b.bottom) / 2,
          rx: b.width  / 2,
          ry: b.height / 2,
        );
      }
    } else {
      _ellipse = CoinEllipse(
        cx: widget.imageWidth  / 2,
        cy: widget.imageHeight / 2,
        rx: widget.imageWidth  * 0.12,
        ry: widget.imageWidth  * 0.12,
      );
    }
    _resetEllipse = _ellipse.copyWith();
  }

  double get _selectedDiamMm {
    final ct = kCoinTypes[_coinTypeIdx];
    return ct.diameterMm > 0 ? ct.diameterMm : _customDiamMm;
  }

  // ─── Slider limits ────────────────────────────────────────────────────────
  double get _maxX => widget.imageWidth.toDouble();
  double get _maxY => widget.imageHeight.toDouble();
  double get _maxR => min(widget.imageWidth, widget.imageHeight) / 2;

  // ─── Confirm ──────────────────────────────────────────────────────────────
  Future<void> _confirm() async {
    setState(() => _isLoading = true);
    final int w = widget.imageWidth, h = widget.imageHeight;
    final coinMask = _ellipse.buildMask(w, h);

    final adjusted = <YoloDetection>[];
    adjusted.add(YoloDetection(
      classId: 1,
      className: 'Coin',
      confidence: 1.0,
      bbox: Rect.fromCenter(
          center: Offset(_ellipse.cx, _ellipse.cy),
          width: _ellipse.rx * 2, height: _ellipse.ry * 2),
      mask: coinMask,
    ));
    for (final d in widget.detections.where((d) => d.classId == 0)) {
      adjusted.add(d);
    }
    if (mounted) {
      Navigator.of(context).pop(ReviewResult(adjusted, _selectedDiamMm));
    }
  }

  // ─── Build ───────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final pods = widget.detections.where((d) => d.classId == 0).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0D1B0D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A160A),
        title: const Text('Review & Adjust',
            style: TextStyle(
                color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18)),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          // Reset button
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.amber),
            tooltip: 'Reset to YOLO detection',
            onPressed: () => setState(() {
              _ellipse    = _resetEllipse.copyWith();
              _transformCtrl.value = Matrix4.identity();
            }),
          ),
          // Mode toggle
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              onPressed: () => setState(() => _editMode = !_editMode),
              icon: Icon(_editMode ? Icons.zoom_in : Icons.edit,
                  color: _editMode ? Colors.amber : Colors.white70, size: 16),
              label: Text(_editMode ? 'Zoom' : 'Edit',
                  style: TextStyle(
                      color: _editMode ? Colors.amber : Colors.white70)),
            ),
          ),
        ],
      ),
      body: Column(children: [
        // ── Mode hint banner ────────────────────────────────────────────────
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          color: _editMode
              ? Colors.amber.withOpacity(0.12)
              : Colors.blue.withOpacity(0.08),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          child: Row(children: [
            Icon(_editMode ? Icons.touch_app : Icons.zoom_in,
                color: _editMode ? Colors.amber : Colors.blue[300], size: 16),
            const SizedBox(width: 8),
            Text(
              _editMode
                  ? '✏️ EDIT mode — adjust sliders to fit the coin ellipse'
                  : '🔍 ZOOM mode — pinch/drag to zoom in on the image',
              style: TextStyle(
                  color: _editMode ? Colors.amber : Colors.blue[300],
                  fontSize: 12),
            ),
          ]),
        ),

        // ── Image area ──────────────────────────────────────────────────────
        Expanded(
          flex: 6,
          child: ClipRect(
            child: InteractiveViewer(
              transformationController: _transformCtrl,
              panEnabled: !_editMode,
              scaleEnabled: !_editMode,
              minScale: 0.5,
              maxScale: 6.0,
              child: CustomPaint(
                foregroundPainter: _EllipseOverlayPainter(
                  imageW:    widget.imageWidth,
                  imageH:    widget.imageHeight,
                  ellipse:   _ellipse,
                  pods:      pods,
                  diamMm:    _selectedDiamMm,
                  editMode:  _editMode,
                ),
                child: Image.file(
                  File(widget.imagePath),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),

        // ── Tab panel ───────────────────────────────────────────────────────
        Expanded(
          flex: 4,
          child: Column(children: [
            TabBar(
              controller: _tabCtrl,
              labelColor: Colors.greenAccent,
              unselectedLabelColor: Colors.white38,
              indicatorColor: Colors.greenAccent,
              tabs: const [
                Tab(icon: Icon(Icons.radio_button_unchecked, size: 16),
                    text: 'Coin Shape'),
                Tab(icon: Icon(Icons.price_change_outlined, size: 16),
                    text: 'Coin Type'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  _buildShapeTab(),
                  _buildTypeTab(),
                ],
              ),
            ),
          ]),
        ),

        // ── Confirm button ──────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _isLoading ? null : _confirm,
              icon: _isLoading
                  ? const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline),
              label: Text(
                _isLoading ? 'Processing…'
                    : 'Confirm & Measure  (${_selectedDiamMm.toStringAsFixed(1)}mm)',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2E8B57),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  // ─── Shape adjustment tab ─────────────────────────────────────────────────
  Widget _buildShapeTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(children: [
        // Ellipse stats
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.05),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _stat('Cx', '${_ellipse.cx.toInt()}px'),
              _stat('Cy', '${_ellipse.cy.toInt()}px'),
              _stat('W', '${(_ellipse.rx * 2).toInt()}px'),
              _stat('H', '${(_ellipse.ry * 2).toInt()}px'),
              _stat('∠', '${(_ellipse.angle * 180 / pi).toInt()}°'),
            ],
          ),
        ),
        const SizedBox(height: 4),

        _slider('⟺  Center X', _ellipse.cx, 0, _maxX, (v) =>
            setState(() => _ellipse = _ellipse.copyWith(cx: v))),
        _slider('⟸⟹ Center Y', _ellipse.cy, 0, _maxY, (v) =>
            setState(() => _ellipse = _ellipse.copyWith(cy: v))),
        _slider('↔  Width',    _ellipse.rx * 2, 10, _maxR * 2, (v) =>
            setState(() => _ellipse = _ellipse.copyWith(rx: v / 2))),
        _slider('↕  Height',   _ellipse.ry * 2, 10, _maxR * 2, (v) =>
            setState(() => _ellipse = _ellipse.copyWith(ry: v / 2))),
        _slider('↻  Rotation', _ellipse.angle * 180 / pi, -90, 90, (v) =>
            setState(() => _ellipse = _ellipse.copyWith(angle: v * pi / 180))),

        const SizedBox(height: 4),
        // Make circle button
        TextButton.icon(
          onPressed: () => setState(() =>
              _ellipse = _ellipse.copyWith(
                  rx: (_ellipse.rx + _ellipse.ry) / 2,
                  ry: (_ellipse.rx + _ellipse.ry) / 2,
                  angle: 0)),
          icon: const Icon(Icons.circle_outlined, size: 14,
              color: Colors.white54),
          label: const Text('Make Perfect Circle',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
        ),
      ]),
    );
  }

  // ─── Coin type tab ────────────────────────────────────────────────────────
  Widget _buildTypeTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Select your reference coin:',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8, runSpacing: 8,
            children: List.generate(kCoinTypes.length, (i) {
              final ct = kCoinTypes[i];
              final sel = i == _coinTypeIdx;
              return GestureDetector(
                onTap: () => setState(() => _coinTypeIdx = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: sel
                        ? const Color(0xFF2E8B57)
                        : Colors.white.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: sel ? const Color(0xFF2E8B57)
                            : Colors.white24),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ct.label,
                          style: TextStyle(
                              color: sel ? Colors.white : Colors.white70,
                              fontWeight: FontWeight.bold,
                              fontSize: 14)),
                      if (ct.diameterMm > 0)
                        Text('${ct.diameterMm}mm',
                            style: TextStyle(
                                color: sel
                                    ? Colors.white70
                                    : Colors.white38,
                                fontSize: 10)),
                    ],
                  ),
                ),
              );
            }),
          ),
          if (_coinTypeIdx == kCoinTypes.length - 1) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _customCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Custom diameter (mm)',
                labelStyle: const TextStyle(color: Colors.white54),
                suffixText: 'mm',
                suffixStyle:
                    const TextStyle(color: Colors.greenAccent),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        const BorderSide(color: Colors.white24)),
                filled: true,
                fillColor: Colors.white10,
              ),
              onChanged: (v) => setState(
                  () => _customDiamMm =
                      double.tryParse(v) ?? _customDiamMm),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF2E8B57).withOpacity(0.15),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: const Color(0xFF2E8B57).withOpacity(0.4)),
            ),
            child: Row(children: [
              const Icon(Icons.straighten,
                  color: Colors.greenAccent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${kCoinTypes[_coinTypeIdx].label} = '
                  '${_selectedDiamMm.toStringAsFixed(2)} mm  '
                  '→  1 pixel ≈ '
                  '${(_selectedDiamMm / (_ellipse.rx * 2)).toStringAsFixed(3)} mm/px',
                  style: const TextStyle(
                      color: Colors.greenAccent, fontSize: 12),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────
  Widget _slider(String label, double value, double min, double max,
      ValueChanged<double> onChanged) {
    return Row(children: [
      SizedBox(
        width: 90,
        child: Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8)),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            activeColor: Colors.amber,
            inactiveColor: Colors.white12,
            onChanged: onChanged,
          ),
        ),
      ),
      SizedBox(
        width: 38,
        child: Text(value.toStringAsFixed(0),
            textAlign: TextAlign.right,
            style: const TextStyle(color: Colors.white54, fontSize: 11)),
      ),
    ]);
  }

  Widget _stat(String label, String value) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: const TextStyle(color: Colors.white38, fontSize: 10)),
      Text(value, style: const TextStyle(
          color: Colors.amber, fontSize: 12, fontWeight: FontWeight.bold)),
    ],
  );

  @override
  void dispose() {
    _customCtrl.dispose();
    _tabCtrl.dispose();
    _transformCtrl.dispose();
    super.dispose();
  }
}

// ─── Overlay painter ──────────────────────────────────────────────────────────
class _EllipseOverlayPainter extends CustomPainter {
  final int imageW, imageH;
  final CoinEllipse ellipse;
  final List<YoloDetection> pods;
  final double diamMm;
  final bool editMode;

  _EllipseOverlayPainter({
    required this.imageW, required this.imageH,
    required this.ellipse, required this.pods,
    required this.diamMm, required this.editMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double s  = min(size.width / imageW, size.height / imageH);
    final double ox = (size.width  - imageW * s) / 2;
    final double oy = (size.height - imageH * s) / 2;
    Offset toC(Offset p) => Offset(p.dx * s + ox, p.dy * s + oy);

    // ── Pod ellipses ──────────────────────────────────────────────────────
    final podPaint = Paint()
      ..color = Colors.greenAccent.withOpacity(0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final pod in pods) {
      final b  = pod.bbox;
      final tl = toC(Offset(b.left, b.top));
      final br = toC(Offset(b.right, b.bottom));
      canvas.drawOval(Rect.fromPoints(tl, br), podPaint);
      final tp = TextPainter(
        text: TextSpan(
            text: ' Pod ',
            style: const TextStyle(color: Colors.greenAccent, fontSize: 9)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(tl.dx, tl.dy - tp.height));
    }

    // ── Coin ellipse ──────────────────────────────────────────────────────
    final cc = toC(Offset(ellipse.cx, ellipse.cy));
    final crx = ellipse.rx * s;
    final cry = ellipse.ry * s;

    canvas.save();
    canvas.translate(cc.dx, cc.dy);
    canvas.rotate(ellipse.angle);

    // Glow
    canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: crx * 2 + 6, height: cry * 2 + 6),
        Paint()
          ..color = Colors.amber.withOpacity(0.2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8);

    // Main ellipse
    canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: crx * 2, height: cry * 2),
        Paint()
          ..color = editMode ? Colors.amber : Colors.amber.withOpacity(0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = editMode ? 3 : 2);

    // Axis lines in edit mode
    if (editMode) {
      final axPaint = Paint()
        ..color = Colors.amber.withOpacity(0.5)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(-crx, 0), Offset(crx, 0), axPaint);
      canvas.drawLine(Offset(0, -cry), Offset(0, cry), axPaint);

      // Handles at ends of axes
      final hPaint = Paint()..color = Colors.white;
      for (final pt in [
        Offset(-crx, 0), Offset(crx, 0),
        Offset(0, -cry), Offset(0, cry),
      ]) {
        canvas.drawCircle(pt, 7, hPaint);
        canvas.drawCircle(pt, 7,
            Paint()
              ..color = Colors.amber
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
      }
    }

    // Center dot
    canvas.drawCircle(Offset.zero, 5, Paint()..color = Colors.amber);

    canvas.restore();

    // Label below ellipse
    final lbl = TextPainter(
      text: TextSpan(
        text: ' 🪙 ${diamMm.toStringAsFixed(1)}mm ',
        style: TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: editMode ? FontWeight.bold : FontWeight.normal),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final maxR = max(crx, cry);
    final lblPos = Offset(cc.dx - lbl.width / 2, cc.dy + maxR + 8);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(lblPos.dx, lblPos.dy, lbl.width, lbl.height),
            const Radius.circular(4)),
        Paint()..color = Colors.amber.withOpacity(0.85));
    lbl.paint(canvas, lblPos);
  }

  @override
  bool shouldRepaint(_EllipseOverlayPainter o) =>
      o.ellipse.cx    != ellipse.cx ||
      o.ellipse.cy    != ellipse.cy ||
      o.ellipse.rx    != ellipse.rx ||
      o.ellipse.ry    != ellipse.ry ||
      o.ellipse.angle != ellipse.angle ||
      o.diamMm        != diamMm ||
      o.editMode      != editMode;
}
