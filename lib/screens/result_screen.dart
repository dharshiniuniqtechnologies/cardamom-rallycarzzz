import 'dart:io';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../models/measurement_model.dart';

class ResultScreen extends StatefulWidget {
  final MeasurementSession session;
  const ResultScreen({super.key, required this.session});

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  MeasurementSession get s => widget.session;

  // ── Grade Pie Chart ──────────────────────────────────────────────────────
  List<PieChartSectionData> _buildGradePieChart() {
    final dist = s.gradeDistribution;
    final total = s.count;
    if (total == 0) return [];

    return [
      PieChartSectionData(
        value: dist['A']!.toDouble(),
        title: '${((dist['A']! / total) * 100).toStringAsFixed(1)}%',
        color: const Color(0xFF2E7D32),
        radius: 50,
        titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
      ),
      PieChartSectionData(
        value: dist['B']!.toDouble(),
        title: '${((dist['B']! / total) * 100).toStringAsFixed(1)}%',
        color: const Color(0xFF4CAF50),
        radius: 50,
        titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
      ),
      PieChartSectionData(
        value: dist['C']!.toDouble(),
        title: '${((dist['C']! / total) * 100).toStringAsFixed(1)}%',
        color: const Color(0xFF81C784),
        radius: 50,
        titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
      ),
      PieChartSectionData(
        value: dist['D']!.toDouble(),
        title: '${((dist['D']! / total) * 100).toStringAsFixed(1)}%',
        color: const Color(0xFFC8E6C9),
        radius: 50,
        titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F3D2E)),
      ),
    ];
  }



  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FA),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F3D2E),
        foregroundColor: Colors.white,
        title: const Text('Analysis Results',
            style: TextStyle(fontWeight: FontWeight.bold)),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: const Color(0xFF2E8B57),
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          tabs: const [
            Tab(text: 'Dashboard', icon: Icon(Icons.dashboard)),
            Tab(text: 'Pod Details', icon: Icon(Icons.list)),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildOverviewTab(),
          _buildPodsTab(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.popUntil(context, (r) => r.isFirst),
        backgroundColor: const Color(0xFF2E8B57),
        icon: const Icon(Icons.home, color: Colors.white),
        label: const Text('Home', style: TextStyle(color: Colors.white)),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 1: Overview
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildOverviewTab() {
    final decision = s.qualityDecision;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Quality Decision Banner ──────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
            decoration: BoxDecoration(
              color: Color(decision.colorHex),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Color(decision.colorHex).withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                const Icon(Icons.verified, color: Colors.white, size: 32),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Batch Quality Decision',
                          style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                      Text(decision.label,
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Photo + overlay (tap for fullscreen) ───────────────────────
          GestureDetector(
            onTap: () => _openFullScreenImage(context),
            child: Container(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  children: [
                    Image.file(
                      File(s.annotatedImagePath ?? s.imagePath),
                      height: 240,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                    const Positioned(
                      top: 8,
                      right: 8,
                      child: Icon(Icons.fullscreen, color: Colors.white, size: 28),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // ── Batch Summary Card ───────────────────────────────────────────
          const Text('Batch Summary',
              style: TextStyle(
                  color: Color(0xFF0F3D2E),
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.6,
            children: [
              _StatCard('Total Pods', '${s.count}', Icons.scatter_plot, const Color(0xFF0F3D2E)),
              _StatCard('Avg Width', '${s.meanWidth.toStringAsFixed(2)} mm', Icons.straighten, const Color(0xFF2E8B57)),
              _StatCard('Max Width', '${s.maxWidth.toStringAsFixed(2)} mm', Icons.arrow_upward, const Color(0xFF4CAF50)),
              _StatCard('Min Width', '${s.minWidth.toStringAsFixed(2)} mm', Icons.arrow_downward, const Color(0xFF81C784)),
            ],
          ),

          const SizedBox(height: 20),

          // ── Grade Distribution ───────────────────────────────────────────
          if (s.pods.length >= 2) ...[
            const Text('Grade Distribution',
                style: TextStyle(
                    color: Color(0xFF0F3D2E),
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Container(
              height: 220,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            sectionsSpace: 2,
                            centerSpaceRadius: 30,
                            sections: _buildGradePieChart(),
                          ),
                        ),
                        Text(
                          '${s.count}\nPods',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0F3D2E)),
                        )
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  _buildPieLegend(),
                ],
              ),
            ),
          ],

          const SizedBox(height: 80), // FAB clearance
        ],
      ),
    );
  }

  Widget _buildPieLegend() {
    final dist = s.gradeDistribution;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _LegendRow('A (≥7.5mm)', const Color(0xFF2E7D32), dist['A']!),
        const SizedBox(height: 8),
        _LegendRow('B (6.5-7.4mm)', const Color(0xFF4CAF50), dist['B']!),
        const SizedBox(height: 8),
        _LegendRow('C (5.5-6.4mm)', const Color(0xFF81C784), dist['C']!),
        const SizedBox(height: 8),
        _LegendRow('D (<5.5mm)', const Color(0xFFC8E6C9), dist['D']!),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 2: Pod list
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildPodsTab() {
    if (s.pods.isEmpty) {
      return const Center(
        child: Text('No pods detected.',
            style: TextStyle(color: Colors.black54)),
      );
    }

    // Sort by Width descending (primary grading factor)
    final sorted = List<PodMeasurement>.from(s.pods)
      ..sort((a, b) => b.widthMm.compareTo(a.widthMm));

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      itemCount: sorted.length,
      itemBuilder: (_, i) {
        final pod = sorted[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              // Grade badge
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _gradeColor(pod.grade),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(pod.grade,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 20)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Grade ${pod.grade}',
                        style: const TextStyle(
                            color: Color(0xFF0F3D2E),
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(
                      'Width: ${pod.widthMm.toStringAsFixed(1)} mm  |  Length: ${pod.feretDiameterMm.toStringAsFixed(1)} mm',
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Color _gradeColor(String grade) {
    switch (grade) {
      case 'A': return const Color(0xFF2E7D32);
      case 'B': return const Color(0xFF4CAF50);
      case 'C': return const Color(0xFF81C784);
      case 'D': return const Color(0xFFBCAAA4);
      default: return Colors.grey;
    }
  }

  void _openFullScreenImage(BuildContext ctx) {
    final imgPath = s.annotatedImagePath ?? s.imagePath;
    Navigator.push(
      ctx,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('Annotated Image'),
            actions: [
              IconButton(
                icon: const Icon(Icons.save_alt),
                tooltip: 'Save to Downloads',
                onPressed: () async {
                  try {
                    final file = File(imgPath);
                    if (await file.exists()) {
                      final downloadsDir = Directory('/storage/emulated/0/Download');
                      if (!await downloadsDir.exists()) {
                        await downloadsDir.create(recursive: true);
                      }
                      final name = 'cardamom_${DateTime.now().millisecondsSinceEpoch}.jpg';
                      await file.copy('${downloadsDir.path}/$name');
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(
                            content: Text('Saved to Downloads/$name'),
                            backgroundColor: const Color(0xFF2E7D32),
                          ),
                        );
                      }
                    }
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text('Save failed: $e'), backgroundColor: Colors.red),
                      );
                    }
                  }
                },
              ),
            ],
          ),
          body: Center(
            child: InteractiveViewer(
              panEnabled: true,
              minScale: 0.5,
              maxScale: 4.0,
              child: Image.file(File(imgPath)),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Stat card widget
// ─────────────────────────────────────────────────────────────────────────────

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard(this.label, this.value, this.icon, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Icon(icon, color: color, size: 24),
          Text(value,
              style: TextStyle(
                  color: color,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          Text(label,
              style: const TextStyle(color: Colors.black54, fontSize: 12, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  final String label;
  final Color color;
  final int count;

  const _LegendRow(this.label, this.color, this.count);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.black87, fontWeight: FontWeight.w500)),
        const SizedBox(width: 8),
        Text('($count)', style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ],
    );
  }
}
