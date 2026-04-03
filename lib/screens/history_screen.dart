import 'dart:io';
import 'package:flutter/material.dart';
import '../models/measurement_model.dart';
import '../services/database_service.dart';
import 'result_screen.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late Future<List<MeasurementSession>> _sessionsFuture;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _sessionsFuture = DatabaseService().getAllSessions();
  }

  Future<void> _delete(int id) async {
    await DatabaseService().deleteSession(id);
    setState(_reload);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1B0D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D1B0D),
        foregroundColor: Colors.white,
        title: const Text('Measurement History',
            style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: FutureBuilder<List<MeasurementSession>>(
        future: _sessionsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
                child: CircularProgressIndicator(color: Color(0xFF4CAF50)));
          }
          if (snapshot.hasError) {
            return Center(
              child: Text('Error: ${snapshot.error}',
                  style: const TextStyle(color: Colors.red)),
            );
          }

          final sessions = snapshot.data ?? [];

          if (sessions.isEmpty) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, color: Colors.white24, size: 64),
                  SizedBox(height: 16),
                  Text('No scans yet.',
                      style: TextStyle(color: Colors.white38, fontSize: 16)),
                  SizedBox(height: 8),
                  Text('Your measurement history will appear here.',
                      style: TextStyle(color: Colors.white24, fontSize: 13)),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: sessions.length,
            itemBuilder: (_, i) {
              final session = sessions[i];
              return _HistoryCard(
                session: session,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ResultScreen(session: session)),
                ),
                onDelete: () async {
                  final confirmed = await _confirmDelete(context);
                  if (confirmed == true && session.id != null) {
                    await _delete(session.id!);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }

  Future<bool?> _confirmDelete(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2A1A),
        title: const Text('Delete Scan?',
            style: TextStyle(color: Colors.white)),
        content: const Text('This will permanently remove this scan record.',
            style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel',
                  style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete',
                  style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  final MeasurementSession session;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _HistoryCard({
    required this.session,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final imageExists = File(session.imagePath).existsSync();
    final ts = session.timestamp;
    final dateStr =
        '${ts.day.toString().padLeft(2, '0')}/${ts.month.toString().padLeft(2, '0')}/${ts.year}'
        '  ${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A2A1A),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          children: [
            // Thumbnail
            ClipRRect(
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(16)),
              child: imageExists
                  ? Image.file(File(session.imagePath),
                      width: 90,
                      height: 90,
                      fit: BoxFit.cover)
                  : Container(
                      width: 90,
                      height: 90,
                      color: Colors.white10,
                      child: const Icon(Icons.broken_image,
                          color: Colors.white24, size: 36)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${session.count} pods',
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                    const SizedBox(height: 4),
                    Text('Ø ${session.meanDiameter.toStringAsFixed(2)} mm avg',
                        style: const TextStyle(
                            color: Color(0xFF81C784), fontSize: 13)),
                    const SizedBox(height: 4),
                    Text(dateStr,
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 11)),
                  ],
                ),
              ),
            ),
            // Delete button
            IconButton(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline,
                  color: Colors.white24, size: 22),
              tooltip: 'Delete',
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
