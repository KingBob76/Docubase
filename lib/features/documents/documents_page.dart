import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/supabase_service.dart';
import '../../core/utils/format.dart';

const documentTypes = [
  'Invoice',
  'Purchase Order',
  'Payment Request',
  'Pengajuan Uang Muka (PUM)',
  'Pertanggungjawaban Uang Muka (PJUM)',
  'Reimbursement',
  'Surat Permohonan',
  'Lainnya',
];
const statuses = {
  'draft': 'Draft',
  'submitted': 'Terkirim',
  'waiting_signature': 'Menunggu Tanda Tangan',
  'signed': 'Disetujui',
  'need_revision': 'Perlu Revisi',
  'cancelled': 'Dibatalkan',
};

Future<Map<String, dynamic>?> _chooseRecentDocument(
    BuildContext context) async {
  final rows = await TrackerService().recentDocuments(limit: 30);
  if (!context.mounted) return null;
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: rows.isEmpty
            ? const Center(child: Text('Belum ada data dokumen sebelumnya.'))
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Pilih data sebelumnya',
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  ...rows.map((row) => ListTile(
                        title: Text(row['document_name']?.toString() ?? '—',
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${row['document_number'] ?? '—'} · ${row['document_type'] ?? '—'} · ${rupiah.format(row['total_amount'] ?? 0)}'),
                        onTap: () => Navigator.pop(context, row),
                      )),
                ],
              ),
      ),
    ),
  );
}

String _elapsedLabel(Duration elapsed) {
  final minutes = elapsed.inMinutes;
  if (minutes < 1) return 'kurang dari 1 menit';
  if (minutes < 60) return '$minutes menit';
  final hours = elapsed.inHours;
  final remainingMinutes = minutes % 60;
  if (hours < 24) {
    return remainingMinutes == 0
        ? '$hours jam'
        : '$hours jam $remainingMinutes menit';
  }
  final days = elapsed.inDays;
  final remainingHours = hours % 24;
  return remainingHours == 0 ? '$days hari' : '$days hari $remainingHours jam';
}

int? _parseOcrAmount(String value) {
  final decimal = RegExp(r'[.,]\d{2}$').firstMatch(value);
  final integerPart =
      decimal == null ? value : value.substring(0, decimal.start);
  return int.tryParse(integerPart.replaceAll(RegExp(r'\D'), ''));
}

class _RecognizedDocument {
  const _RecognizedDocument({
    this.number,
    this.type,
    this.name,
    this.amount,
  });

  final String? number;
  final String? type;
  final String? name;
  final int? amount;
}

Future<_RecognizedDocument> _recognizeDocumentImage(String path) async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    throw UnsupportedError('OCR tersedia di Android/iOS.');
  }
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final recognized =
        await recognizer.processImage(InputImage.fromFilePath(path));
    final text = recognized.text.replaceAll('\r', '');
    final number = RegExp(
      r'\b\d{2}\.\d{2}\s*/\s*SDM-U\s*/\s*(?:PUM|PR|PJUM)\s*/\s*[A-Z0-9./-]+',
      caseSensitive: false,
    ).firstMatch(text)?.group(0)?.replaceAll(RegExp(r'\s+'), '');
    final upper = text.toUpperCase();
    String? type;
    if (RegExp(r'PERTANGGUNG\s*JAWABAN\s+UANG\s+MUKA').hasMatch(upper) ||
        upper.contains('PJUM')) {
      type = 'Pertanggungjawaban Uang Muka (PJUM)';
    } else if (upper.contains('PENGAJUAN UANG MUKA') || upper.contains('PUM')) {
      type = 'Pengajuan Uang Muka (PUM)';
    } else if (upper.contains('PAYMENT REQUEST') ||
        number?.toUpperCase().contains('/PR/') == true) {
      type = 'Payment Request';
    }
    final lines = text.split('\n').map((line) => line.trim()).toList();
    final candidates = <(int, int)>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final rank = RegExp(r'UANG MUKA DIBAYARKAN', caseSensitive: false)
              .hasMatch(line)
          ? 5
          : RegExp(r'TOTAL BIAYA', caseSensitive: false).hasMatch(line)
              ? 4
              : RegExp(r'JUMLAH', caseSensitive: false).hasMatch(line)
                  ? 3
                  : RegExp(r'\bTOTAL\b', caseSensitive: false).hasMatch(line)
                      ? 2
                      : 0;
      if (rank == 0) continue;
      final values = RegExp(r'\d[\d.,]*')
          .allMatches(line)
          .map((match) => _parseOcrAmount(match.group(0)!))
          .whereType<int>()
          .where((value) => value > 0)
          .toList();
      if (values.isNotEmpty) candidates.add((rank * 1000 + i, values.last));
    }
    candidates.sort((a, b) => b.$1.compareTo(a.$1));
    return _RecognizedDocument(
      number: number,
      type: type,
      name: _extractDocumentName(text),
      amount: candidates.isEmpty ? null : candidates.first.$2,
    );
  } finally {
    await recognizer.close();
  }
}

String? _extractDocumentName(String text) {
  final lines = text
      .replaceAll('\r', '\n')
      .split('\n')
      .map((line) => line.trim())
      .toList();
  final label = RegExp(r'Periha[l1i]', caseSensitive: false);
  final sectionStart = RegExp(
    r'^\s*(?:\d+\s*[.)]?\s*)?(?:Menunjuk|Terkait)\b',
    caseSensitive: false,
  );
  for (var i = 0; i < lines.length; i++) {
    final match = label.firstMatch(lines[i]);
    if (match == null) continue;
    final parts = <String>[];
    final firstLine = lines[i]
        .substring(match.end)
        .replaceFirst(RegExp(r'^\s*[:：-]?\s*'), '')
        .trim();
    if (firstLine.isNotEmpty) parts.add(firstLine);
    for (var j = i + 1; j < lines.length; j++) {
      final line = lines[j];
      if (line.isEmpty || RegExp(r'^[_=—-]{3,}$').hasMatch(line)) continue;
      if (sectionStart.hasMatch(line) || RegExp(r'^\d+\s*[.)]').hasMatch(line))
        break;
      if (RegExp(r'^(Kepada|Dari|Tanggal)\b', caseSensitive: false)
          .hasMatch(line)) break;
      parts.add(line);
    }
    final title = parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title.isNotEmpty) return title;
  }

  // Fallback for OCR output that does not preserve line breaks around Perihal.
  final flattened = text.replaceAll(RegExp(r'\s+'), ' ');
  final fallback = RegExp(
    r'Periha[l1i]\s*[:：-]?\s*(.+?)(?=\s+\d+\s*[.)]?\s*(?:Menunjuk|Terkait)\b|\s+(?:Menunjuk|Terkait)\b|$)',
    caseSensitive: false,
  ).firstMatch(flattened)?.group(1);
  return fallback?.trim().isEmpty == true ? null : fallback?.trim();
}

class _BundleDocumentDraft {
  _BundleDocumentDraft()
      : number = TextEditingController(),
        name = TextEditingController(),
        amount = TextEditingController();

  final TextEditingController number;
  final TextEditingController name;
  final TextEditingController amount;
  String type = 'Payment Request';
  Uint8List? attachmentBytes;
  String? attachmentName;
  bool readingOcr = false;

  void dispose() {
    number.dispose();
    name.dispose();
    amount.dispose();
  }
}

String _newBundleId() {
  final random = math.Random.secure();
  final suffix =
      List.generate(20, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${DateTime.now().microsecondsSinceEpoch}-$suffix';
}

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({super.key});
  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  late Future<List<Map<String, dynamic>>> future;
  final search = TextEditingController();
  String status = 'all', type = 'all';
  bool deletingAll = false;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => future = TrackerService().documents(
        status: status == 'all' ? null : status,
      );
  void _onDocumentUpdated() => setState(_refresh);

  Future<void> _exportAllDocuments() async {
    try {
      // Export approved records only, independent of the current search and filters.
      final docs = (await TrackerService().documents())
          .where((doc) => doc['status']?.toString() == 'signed')
          .toList();
      if (!mounted) return;
      if (docs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Belum ada dokumen yang sudah disetujui untuk diekspor.'),
          ),
        );
        return;
      }

      String cell(Object? value) {
        var text = value?.toString() ?? '';
        if (RegExp(r'^[=+@\-]').hasMatch(text)) text = "'$text";
        return '"${text.replaceAll('"', '""')}"';
      }

      final total = docs.fold<num>(
        0,
        (sum, doc) => sum + ((doc['total_amount'] as num?) ?? 0),
      );
      final rows = <List<Object?>>[
        [
          'Jenis Rekaman',
          'Nama Bundle',
          'ID Bundle',
          'Nomor Dokumen',
          'Jenis Dokumen',
          'Nama Dokumen',
          'Total Harga (Rp)',
          'Status',
          'PIC Finance',
          'Departemen PIC',
          'Tanggal Submit',
          'Lampiran',
          'Dibuat Pada',
          'Disetujui Pada',
        ],
        ...docs.map((doc) {
          final profile = doc['profiles'];
          return <Object?>[
            doc['bundle_id'] == null ? 'Dokumen' : 'Dokumen dalam bundle',
            doc['bundle_name'] ?? '',
            doc['bundle_id'] ?? '',
            doc['document_number'] ?? '',
            doc['document_type'] ?? '',
            doc['document_name'] ?? '',
            doc['total_amount'] ?? 0,
            statuses[doc['status']?.toString()] ?? doc['status'] ?? '',
            (profile is Map ? profile['full_name'] : null) ??
                doc['pic_name'] ??
                '',
            (profile is Map ? profile['department'] : null) ??
                doc['pic_department'] ??
                '',
            doc['submitted_date'] ?? '',
            doc['file_url'] == null ? 'Belum ada' : 'Ada',
            doc['created_at'] ?? '',
            doc['signed_at'] ?? '',
          ];
        }),
        [
          'TOTAL KESELURUHAN',
          '',
          '',
          '',
          '',
          '',
          total,
          '',
          '',
          '',
          '',
          '',
          '',
          '',
        ],
      ];
      final csv = rows.map((row) => row.map(cell).join(',')).join('\r\n');
      final filename =
          'docubase-dokumen-disetujui-${DateFormat('yyyyMMdd-HHmm').format(DateTime.now())}.csv';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Ekspor dokumen disetujui ke CSV',
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['csv'],
        bytes: Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]),
      );
      if (path != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${docs.length} dokumen diekspor. Total harga: ${rupiah.format(total)}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ekspor semua dokumen gagal: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Daftar dokumen',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Ekspor dokumen yang sudah disetujui ke CSV',
                  onPressed: _exportAllDocuments,
                  icon: const Icon(Icons.file_download_outlined),
                ),
                IconButton(
                  tooltip: 'Hapus semua dokumen',
                  onPressed: deletingAll ? null : _deleteAll,
                  icon: deletingAll
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_sweep_outlined),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cari no. dokumen, nama, atau PIC',
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                _filterMenu(
                  DropdownButton<String>(
                    value: status,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: [
                      const DropdownMenuItem(
                          value: 'all', child: Text('Semua status')),
                      ...statuses.entries.map((e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value))),
                    ],
                    onChanged: (v) => setState(() {
                      status = v ?? 'all';
                      _refresh();
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                _filterMenu(
                  DropdownButton<String>(
                    value: type,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: [
                      const DropdownMenuItem(
                          value: 'all', child: Text('Semua jenis')),
                      ...documentTypes.map(
                          (e) => DropdownMenuItem(value: e, child: Text(e))),
                    ],
                    onChanged: (v) => setState(() => type = v ?? 'all'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Dokumen dari Supabase belum dapat dimuat. Periksa koneksi lalu coba lagi.\n${snap.error}',
                      ),
                    ),
                  );
                }
                final needle = search.text.toLowerCase();
                final docs = (snap.data ?? [])
                    .where(
                      (d) =>
                          (type == 'all' || d['document_type'] == type) &&
                          '${d['document_number']} ${d['document_name']} ${d['profiles']?['full_name'] ?? d['pic_name'] ?? ''}'
                              .toLowerCase()
                              .contains(needle),
                    )
                    .toList();
                if (docs.isEmpty) {
                  return const Center(
                      child: Text('Tidak ada dokumen yang cocok.'));
                }
                final grouped = <String, List<Map<String, dynamic>>>{};
                for (final doc in docs) {
                  final bundleId = doc['bundle_id']?.toString();
                  final key = bundleId == null || bundleId.isEmpty
                      ? 'document:${doc['id']}'
                      : 'bundle:$bundleId';
                  grouped.putIfAbsent(key, () => []).add(doc);
                }
                return RefreshIndicator(
                  onRefresh: () async => setState(_refresh),
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 90),
                    children: grouped.entries.map((entry) {
                      final items = entry.value;
                      if (items.first['bundle_id'] != null) {
                        return DocumentBundleCard(
                          documents: items,
                          onUpdated: _onDocumentUpdated,
                        );
                      }
                      return DocumentCard(
                        document: items.first,
                        onUpdated: _onDocumentUpdated,
                      );
                    }).toList(),
                  ),
                );
              },
            ),
          ),
        ],
      );

  Widget _filterMenu(Widget child) => Container(
        width: 170,
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          border:
              Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: child,
      );

  Future<void> _deleteAll() async {
    final code = await _requestDeletionCode(context, deleteAll: true);
    if (code == null || !mounted) return;
    setState(() => deletingAll = true);
    try {
      final count = await TrackerService().deleteDocumentsWithCode(code);
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$count dokumen dan lampirannya dihapus.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Penghapusan gagal: $error')),
      );
    } finally {
      if (mounted) setState(() => deletingAll = false);
    }
  }
}

Future<String?> _requestDeletionCode(
  BuildContext context, {
  required bool deleteAll,
  String? documentNumber,
  String? bundleName,
  int? bundleCount,
}) async {
  final code = TextEditingController();
  final confirmation = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(Icons.delete_forever_outlined,
          color: Theme.of(dialogContext).colorScheme.error),
      title: Text(deleteAll
          ? 'Hapus semua dokumen?'
          : bundleName != null
              ? 'Hapus seluruh bundle?'
              : 'Hapus dokumen?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(deleteAll
              ? 'Tindakan ini menghapus seluruh dokumen di Supabase untuk semua perangkat, termasuk lampiran, tanda tangan, dan riwayat. Tindakan tidak dapat dibatalkan.'
              : bundleName != null
                  ? 'Bundle "$bundleName" berisi ${bundleCount ?? 0} dokumen. Semua dokumen, lampiran, tanda tangan, dan riwayatnya akan dihapus permanen.'
                  : 'Dokumen ${documentNumber ?? ''}, lampiran, tanda tangan, dan riwayatnya akan dihapus permanen dari Supabase.'),
          if (deleteAll) ...[
            const SizedBox(height: 14),
            TextField(
              controller: confirmation,
              decoration: const InputDecoration(
                labelText: 'Ketik HAPUS SEMUA untuk melanjutkan',
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: code,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Kode aktivasi penghapusan',
              helperText: 'Kode ini berbeda dari kode aktivasi perangkat.',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Batal'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          onPressed: () {
            if (code.text.trim().isEmpty ||
                (deleteAll && confirmation.text.trim() != 'HAPUS SEMUA')) {
              return;
            }
            Navigator.pop(dialogContext, code.text.trim());
          },
          icon: const Icon(Icons.delete_outline),
          label: const Text('Hapus permanen'),
        ),
      ],
    ),
  );
  code.dispose();
  confirmation.dispose();
  return result;
}

class DocumentCard extends StatelessWidget {
  const DocumentCard({super.key, required this.document, this.onUpdated});
  final Map<String, dynamic> document;
  final VoidCallback? onUpdated;
  @override
  Widget build(BuildContext context) {
    final p = document['profiles'] as Map<String, dynamic>? ?? {};
    final state = document['status']?.toString() ?? 'draft';
    final color = _statusColor(context, state);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DocumentDetailPage(
              document: document,
              onUpdated: onUpdated,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      document['document_number'] ?? '—',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      statuses[state] ?? state,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                document['document_name'] ?? '—',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const SizedBox(height: 3),
              Text(
                  '${document['document_type'] ?? ''}  ·  ${rupiah.format(document['total_amount'] ?? 0)}'),
              const SizedBox(height: 4),
              Text(
                'PIC: ${p['full_name'] ?? document['pic_name'] ?? '—'}',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DocumentBundleCard extends StatelessWidget {
  const DocumentBundleCard({
    super.key,
    required this.documents,
    this.onUpdated,
  });

  final List<Map<String, dynamic>> documents;
  final VoidCallback? onUpdated;

  @override
  Widget build(BuildContext context) {
    final first = documents.first;
    final state = first['status']?.toString() ?? 'draft';
    final bundleName = first['bundle_name']?.toString().trim();
    final total = documents.fold<num>(
      0,
      (sum, item) => sum + ((item['total_amount'] as num?) ?? 0),
    );
    final color = _statusColor(context, state);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => DocumentBundleDetailPage(
              bundleId: first['bundle_id'].toString(),
              initialDocuments: documents,
              onUpdated: onUpdated,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.folder_copy_outlined),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  bundleName?.isNotEmpty == true
                      ? bundleName!
                      : 'Bundle dokumen',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(statuses[state] ?? state,
                    style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 8),
            Text('${documents.length} dokumen · ${rupiah.format(total)}'),
            const SizedBox(height: 6),
            Text(
              documents.map((d) => d['document_number'] ?? '—').join('  •  '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Text(
              'PIC: ${first['pic_name'] ?? '—'} · 1 tanda tangan untuk bundle',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ]),
        ),
      ),
    );
  }
}

class DocumentBundleDetailPage extends StatefulWidget {
  const DocumentBundleDetailPage({
    super.key,
    required this.bundleId,
    required this.initialDocuments,
    this.onUpdated,
  });

  final String bundleId;
  final List<Map<String, dynamic>> initialDocuments;
  final VoidCallback? onUpdated;

  @override
  State<DocumentBundleDetailPage> createState() =>
      _DocumentBundleDetailPageState();
}

class _DocumentBundleDetailPageState extends State<DocumentBundleDetailPage> {
  final service = TrackerService();
  late Future<List<Map<String, dynamic>>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = service.bundleDocuments(widget.bundleId);
  }

  Future<void> _reload() async {
    setState(() => future = service.bundleDocuments(widget.bundleId));
    await future;
    widget.onUpdated?.call();
  }

  Future<void> _signBundle(List<Map<String, dynamic>> docs) async {
    if (docs.isEmpty) return;
    final incomplete = docs
        .where((doc) =>
            (doc['document_number']?.toString().trim().isEmpty ?? true) ||
            (doc['document_type']?.toString().trim().isEmpty ?? true) ||
            (doc['document_name']?.toString().trim().isEmpty ?? true) ||
            doc['total_amount'] == null)
        .toList();
    final numbers = docs
        .map((doc) =>
            doc['document_number']?.toString().trim().toLowerCase() ?? '')
        .toList();
    final hasDuplicates = numbers.toSet().length != numbers.length;
    if (incomplete.isNotEmpty || hasDuplicates) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(hasDuplicates
              ? 'Nomor dokumen bundle harus berbeda.'
              : 'Lengkapi data setiap dokumen sebelum tanda tangan.')));
      return;
    }
    final missingAttachments =
        docs.where((doc) => doc['file_url'] == null).length;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Periksa bundle sebelum tanda tangan'),
        content: Text(
            '${docs.length} dokumen · ${docs.length - missingAttachments} lampiran tersedia.\n${missingAttachments == 0 ? 'Semua dokumen memiliki lampiran.' : '$missingAttachments dokumen belum memiliki lampiran. Bukti dapat ditambahkan setelah persetujuan.'}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Kembali')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Lanjutkan')),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    final picName = docs.first['pic_name']?.toString() ?? '';
    final total = docs.fold<num>(
      0,
      (sum, item) => sum + ((item['total_amount'] as num?) ?? 0),
    );
    final signature = await _captureSignature(
      context,
      picName.isEmpty ? 'PIC' : picName,
      documentNumber: '${docs.length} dokumen dalam bundle',
      documentName: docs.first['bundle_name']?.toString() ?? 'Bundle dokumen',
      amount: rupiah.format(total),
    );
    if (signature == null || !mounted) return;
    setState(() => busy = true);
    try {
      await service.signBundle(widget.bundleId, picName, signature);
      await _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '${docs.length} dokumen disetujui dengan satu tanda tangan PIC.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Persetujuan bundle gagal: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _exportBundle(List<Map<String, dynamic>> docs) async {
    if (docs.isEmpty) return;
    String cell(Object? value) {
      var text = value?.toString() ?? '';
      if (RegExp(r'^[=+@\-]').hasMatch(text)) text = "'$text";
      return '"${text.replaceAll('"', '""')}"';
    }

    final rows = <List<Object?>>[
      [
        'Nama Bundle',
        'Status',
        'PIC',
        'Nomor Dokumen',
        'Jenis',
        'Nama Dokumen',
        'Total',
        'Tanggal Submit',
        'Lampiran'
      ],
      ...docs.map((doc) => [
            doc['bundle_name'] ?? 'Bundle',
            statuses[doc['status']?.toString()] ?? doc['status'] ?? '',
            doc['pic_name'] ?? '',
            doc['document_number'] ?? '',
            doc['document_type'] ?? '',
            doc['document_name'] ?? '',
            doc['total_amount'] ?? 0,
            doc['submitted_date'] ?? '',
            doc['file_url'] == null
                ? 'Belum ada'
                : (doc['file_url'].toString().split('/').last),
          ]),
    ];
    final csv = rows.map((row) => row.map(cell).join(',')).join('\r\n');
    final filename = 'bundle-${DateTime.now().millisecondsSinceEpoch}.csv';
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Simpan ringkasan bundle',
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['csv'],
        bytes: Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)]),
      );
      if (path != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Ringkasan bundle berhasil diekspor.')));
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ekspor gagal: $e')));
    }
  }

  Future<void> _requestRevision() async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Minta revisi bundle'),
        content: TextField(
          controller: controller,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Alasan revisi'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().length >= 5) {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            child: const Text('Kirim'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || !mounted) return;
    setState(() => busy = true);
    try {
      await service.requestBundleRevision(widget.bundleId, reason);
      await _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Permintaan revisi gagal: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _deleteBundle(List<Map<String, dynamic>> docs) async {
    if (docs.isEmpty) return;
    final bundleName =
        docs.first['bundle_name']?.toString() ?? 'Bundle dokumen';
    final code = await _requestDeletionCode(
      context,
      deleteAll: false,
      bundleName: bundleName,
      bundleCount: docs.length,
    );
    if (code == null || !mounted) return;
    setState(() => busy = true);
    try {
      final count = await service.deleteBundleWithCode(code, widget.bundleId);
      widget.onUpdated?.call();
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text('Bundle dihapus: $count dokumen beserta lampirannya.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Penghapusan bundle gagal: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Bundle dokumen'),
          actions: [
            IconButton(
              tooltip: 'Ekspor ringkasan CSV',
              onPressed: busy
                  ? null
                  : () async {
                      try {
                        await _exportBundle(
                            await service.bundleDocuments(widget.bundleId));
                      } catch (e) {
                        if (mounted)
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text('Bundle gagal dimuat: $e')));
                      }
                    },
              icon: const Icon(Icons.file_download_outlined),
            ),
            IconButton(
              tooltip: 'Hapus bundle',
              onPressed: busy
                  ? null
                  : () async {
                      try {
                        final docs =
                            await service.bundleDocuments(widget.bundleId);
                        if (mounted) await _deleteBundle(docs);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Bundle gagal dimuat: $e')),
                          );
                        }
                      }
                    },
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: future,
          builder: (context, snapshot) {
            final docs = snapshot.data ?? widget.initialDocuments;
            if (snapshot.connectionState == ConnectionState.waiting &&
                docs.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                  child: Text('Bundle tidak dapat dimuat: ${snapshot.error}'));
            }
            final state = docs.isEmpty
                ? 'draft'
                : docs.first['status']?.toString() ?? 'draft';
            final total = docs.fold<num>(
              0,
              (sum, item) => sum + ((item['total_amount'] as num?) ?? 0),
            );
            return RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                      docs.isEmpty
                          ? 'Bundle'
                          : docs.first['bundle_name']?.toString() ?? 'Bundle',
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Text('${docs.length} dokumen · ${rupiah.format(total)}'),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text('Status: ${statuses[state] ?? state}'),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(children: [
                    const Icon(Icons.folder_copy_outlined),
                    const SizedBox(width: 8),
                    Text('Dokumen dalam bundle',
                        style: Theme.of(context).textTheme.titleMedium),
                  ]),
                  ...docs.map((doc) => Card(
                        child: ListTile(
                          title:
                              Text(doc['document_number']?.toString() ?? '—'),
                          subtitle: Text(
                              '${doc['document_name'] ?? '—'}\n${doc['document_type'] ?? ''} · ${rupiah.format(doc['total_amount'] ?? 0)}'),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailPage(
                                document: doc,
                                onUpdated: () {
                                  _reload();
                                },
                              ),
                            ),
                          ),
                        ),
                      )),
                  if (state == 'draft' || state == 'need_revision') ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: busy ? null : () => _signBundle(docs),
                      icon: const Icon(Icons.draw_rounded),
                      label: Text(busy
                          ? 'Memproses…'
                          : 'PIC setujui semua dengan 1 tanda tangan'),
                    ),
                    if (state == 'draft') ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: busy ? null : _requestRevision,
                        icon: const Icon(Icons.edit_note_rounded),
                        label: const Text('Tandai seluruh bundle perlu revisi'),
                      ),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      );
}

Color _statusColor(BuildContext context, String state) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (state) {
    'signed' => dark ? const Color(0xff63d69a) : const Color(0xff2f6b28),
    'need_revision' => dark ? const Color(0xffff9386) : const Color(0xffb03a26),
    'waiting_signature' =>
      dark ? const Color(0xffffd166) : const Color(0xff8a5a0b),
    'submitted' => dark ? const Color(0xff80baff) : const Color(0xff2a5f9e),
    _ => Theme.of(context).colorScheme.onSurfaceVariant,
  };
}

IconData _statusIcon(String state) => switch (state) {
      'signed' => Icons.verified_rounded,
      'need_revision' => Icons.edit_note_rounded,
      'waiting_signature' => Icons.hourglass_top_rounded,
      'submitted' => Icons.outgoing_mail,
      _ => Icons.drafts_outlined,
    };

String _statusTitle(String state) => switch (state) {
      'signed' => 'Disetujui & ditandatangani',
      'need_revision' => 'Perlu revisi',
      'waiting_signature' => 'Menunggu tanda tangan PIC',
      'submitted' => 'Terkirim',
      'cancelled' => 'Dibatalkan',
      _ => 'Menunggu tanda tangan PIC',
    };

class _FormSection extends StatelessWidget {
  const _FormSection(
      {required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(icon,
                  color: Theme.of(context).colorScheme.primary, size: 20)),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme.onSurface)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ])),
        ]),
      );
}

class CreateDocumentPage extends StatefulWidget {
  const CreateDocumentPage({super.key, this.document});
  final Map<String, dynamic>? document;
  @override
  State<CreateDocumentPage> createState() => _CreateDocumentPageState();
}

class _CreateDocumentPageState extends State<CreateDocumentPage> {
  final form = GlobalKey<FormState>();
  final number = TextEditingController(),
      name = TextEditingController(),
      amount = TextEditingController(),
      notes = TextEditingController(),
      customKind = TextEditingController(),
      manualPicName = TextEditingController();
  String kind = documentTypes.first;
  bool customKindMode = false;
  List<Map<String, dynamic>> picSuggestions = [];
  late Future<List<Map<String, dynamic>>> picFuture;
  DateTime submitted = DateTime.now();
  Uint8List? fileBytes;
  String? fileName;
  bool busy = false;
  bool readingPhoto = false;
  Timer? _draftTimer;
  bool _restoringDraft = false;
  String get _draftKey =>
      'docubase_local_document_${widget.document?['id'] ?? 'new'}';
  bool get isBundleDocument => widget.document?['bundle_id'] != null;
  @override
  void initState() {
    super.initState();
    picFuture = TrackerService().pics();
    picFuture.then((items) => picSuggestions = items);
    final existing = widget.document;
    if (existing != null) {
      number.text = existing['document_number']?.toString() ?? '';
      name.text = existing['document_name']?.toString() ?? '';
      amount.text = (existing['total_amount'] as num? ?? 0).toStringAsFixed(0);
      notes.text = existing['notes']?.toString() ?? '';
      final existingType = existing['document_type']?.toString() ?? '';
      if (documentTypes.contains(existingType) && existingType != 'Lainnya') {
        kind = existingType;
      } else {
        kind = 'Lainnya';
        customKindMode = true;
        customKind.text = existingType;
      }
      manualPicName.text = existing['pic_name']?.toString() ?? '';
      submitted =
          DateTime.tryParse(existing['submitted_date']?.toString() ?? '') ??
              DateTime.now();
    }
    for (final controller in [
      number,
      name,
      amount,
      notes,
      customKind,
      manualPicName
    ]) {
      controller.addListener(_scheduleLocalDraftSave);
    }
    _restoreLocalDraft();
  }

  Future<void> _restoreLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_draftKey);
    if (saved == null || !mounted) return;
    final restore = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pulihkan isian sebelumnya?'),
        content: const Text(
            'Data kolom tersimpan di perangkat. File lampiran perlu dipilih kembali.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hapus')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Pulihkan')),
        ],
      ),
    );
    if (!mounted) return;
    if (restore != true) {
      await prefs.remove(_draftKey);
      return;
    }
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      _restoringDraft = true;
      number.text = data['number']?.toString() ?? '';
      name.text = data['name']?.toString() ?? '';
      amount.text = data['amount']?.toString() ?? '';
      notes.text = data['notes']?.toString() ?? '';
      manualPicName.text = data['pic']?.toString() ?? '';
      final savedType = data['type']?.toString() ?? documentTypes.first;
      if (documentTypes.contains(savedType) && savedType != 'Lainnya') {
        kind = savedType;
        customKindMode = false;
      } else {
        kind = 'Lainnya';
        customKindMode = true;
        customKind.text = savedType;
      }
      submitted =
          DateTime.tryParse(data['submitted']?.toString() ?? '') ?? submitted;
      if (mounted) setState(() {});
    } catch (_) {
      await prefs.remove(_draftKey);
    } finally {
      _restoringDraft = false;
    }
  }

  void _scheduleLocalDraftSave() {
    if (_restoringDraft || !mounted) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 700), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _draftKey,
          jsonEncode({
            'number': number.text,
            'name': name.text,
            'amount': amount.text,
            'notes': notes.text,
            'pic': manualPicName.text,
            'type': customKindMode ? customKind.text : kind,
            'submitted': submitted.toIso8601String(),
          }));
    });
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    number.dispose();
    name.dispose();
    amount.dispose();
    notes.dispose();
    customKind.dispose();
    manualPicName.dispose();
    super.dispose();
  }

  Future<void> _takePhoto() async {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 88,
      maxWidth: 2200,
    );
    if (photo == null) return;
    setState(() {
      fileName = photo.name.isEmpty
          ? 'Lampiran_${DateTime.now().millisecondsSinceEpoch}.jpg'
          : photo.name;
    });
    fileBytes = await photo.readAsBytes();
    if (mounted) setState(() {});
  }

  Future<void> _recognizeDocumentPhoto() async {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
      maxWidth: 2600,
    );
    if (photo == null) return;
    await _readDocumentPhoto(photo.path);
  }

  Future<void> _readDocumentPhoto(String path) async {
    setState(() => readingPhoto = true);
    try {
      final detected = await _recognizeDocumentImage(path);
      var filled = 0;
      if (detected.number != null) {
        number.text = detected.number!;
        filled++;
      }
      if (detected.type != null) {
        kind = detected.type!;
        customKindMode = false;
        filled++;
      }
      if (detected.name != null && detected.name!.isNotEmpty) {
        name.text = detected.name!;
        filled++;
      }
      if (detected.amount != null) {
        amount.text = NumberFormat('#,##0', 'id_ID').format(detected.amount);
        filled++;
      }
      if (mounted) {
        setState(() {});
        _msg(filled == 0
            ? 'Teks dokumen tidak terbaca. Silakan isi data secara manual. Foto pemindaian tidak disimpan sebagai lampiran.'
            : '$filled data terdeteksi. Periksa kembali hasilnya sebelum disimpan.');
      }
    } catch (e) {
      if (mounted)
        _msg(e is UnsupportedError
            ? 'Pemindaian otomatis tersedia di Android/iOS.'
            : 'OCR gagal membaca foto. Silakan isi data secara manual.');
    } finally {
      if (mounted) setState(() => readingPhoto = false);
    }
  }

  Future<void> _pickAttachment() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      withData: true,
    );
    final picked = result?.files.single;
    if (picked?.bytes == null) return;
    setState(() {
      fileName = picked!.name;
      fileBytes = picked.bytes;
    });
  }

  Future<void> save(bool request) async {
    if (!form.currentState!.validate()) return;
    if (manualPicName.text.trim().isEmpty) {
      _msg('Nama PIC perlu diisi.');
      return;
    }
    Uint8List? signature;
    if (request) {
      signature = await _captureSignature(
        context,
        manualPicName.text.trim(),
        documentNumber: number.text.trim(),
        documentName: name.text.trim(),
        amount: rupiah.format(
          num.parse(amount.text.replaceAll(RegExp(r'[^0-9]'), '')),
        ),
      );
      if (signature == null) return;
    }
    setState(() => busy = true);
    try {
      String? filePath;
      if (fileBytes != null && fileName != null) {
        final ext = fileName!.split('.').last.toLowerCase();
        final mime = ext == 'pdf'
            ? 'application/pdf'
            : ext == 'png'
                ? 'image/png'
                : 'image/jpeg';
        filePath = await TrackerService().upload(
          'documents',
          '${DateTime.now().millisecondsSinceEpoch}_${fileName!}',
          fileBytes!,
          mime,
        );
      }
      final data = {
        'document_number': number.text.trim(),
        'document_type': customKindMode ? customKind.text.trim() : kind,
        'document_name': name.text.trim(),
        'total_amount': num.parse(
          amount.text.replaceAll(RegExp(r'[^0-9]'), ''),
        ),
        'pic_id': null,
        'pic_name': manualPicName.text.trim(),
        'pic_department': 'Finance',
        'submitted_date': DateFormat('yyyy-MM-dd').format(submitted),
        'file_url': filePath ?? widget.document?['file_url'],
        'notes': notes.text.trim(),
      };
      if (widget.document == null) {
        await TrackerService().createDocument(data,
            requestSignature: request, signature: signature);
      } else {
        await TrackerService().updateDocument(
          widget.document!['id'].toString(),
          data,
          requestSignature: request,
          signature: signature,
        );
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_draftKey);
      if (mounted) {
        Navigator.pop(
          context,
          widget.document == null ? true : (request ? 'signed' : 'saved'),
        );
        if (widget.document == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(request
                  ? 'Dokumen disetujui dan ditandatangani PIC.'
                  : 'Draft tersimpan di Supabase.'),
            ),
          );
        }
      }
    } catch (e) {
      _msg(
          'Gagal menyimpan atau mengirim data ke Supabase. Periksa koneksi dan akses perangkat. $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _msg(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(widget.document == null
                ? 'Tambah dokumen'
                : isBundleDocument
                    ? 'Perbaiki dokumen bundle'
                    : 'Perbaiki dokumen')),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: picFuture,
          builder: (context, snap) {
            return Form(
              key: form,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (widget.document != null) ...[
                    Card(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.lightbulb_outline_rounded,
                                  color: Color(0xff2a5f9e)),
                              SizedBox(width: 10),
                              Expanded(
                                  child: Text(
                                      isBundleDocument
                                          ? 'Perbaiki data dokumen ini. Setelah semua dokumen bundle siap, PIC menandatangani bundle satu kali.'
                                          : 'Perbaiki data sesuai catatan PIC. Setelah siap, kirim ulang agar PIC dapat meninjau kembali.',
                                      style: TextStyle(height: 1.4))),
                            ]),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  _FormSection(
                      icon: Icons.description_outlined,
                      title: 'Informasi dokumen',
                      subtitle:
                          'Pindai dokumen untuk mengisi identitas dan nilai secara otomatis.'),
                  TextButton.icon(
                    onPressed: () async {
                      final row = await _chooseRecentDocument(context);
                      if (row == null || !mounted) return;
                      final savedType = row['document_type']?.toString() ?? '';
                      setState(() {
                        if (documentTypes.contains(savedType) &&
                            savedType != 'Lainnya') {
                          kind = savedType;
                          customKindMode = false;
                        } else {
                          kind = 'Lainnya';
                          customKindMode = true;
                          customKind.text = savedType;
                        }
                        name.text = row['document_name']?.toString() ?? '';
                        amount.text = NumberFormat('#,##0', 'id_ID')
                            .format(row['total_amount'] ?? 0);
                        manualPicName.text =
                            row['pic_name']?.toString() ?? manualPicName.text;
                        notes.text = row['notes']?.toString() ?? '';
                      });
                      _scheduleLocalDraftSave();
                    },
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Salin data dokumen sebelumnya'),
                  ),
                  const Text(
                      'Isian tersimpan otomatis di perangkat. Lampiran perlu dipilih kembali setelah pemulihan.',
                      style: TextStyle(fontSize: 12)),
                  OutlinedButton.icon(
                    onPressed: readingPhoto ? null : _recognizeDocumentPhoto,
                    icon: readingPhoto
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.document_scanner_outlined),
                    label: Text(readingPhoto
                        ? 'Membaca dokumen…'
                        : 'Foto dokumen untuk isi otomatis'),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: number,
                    decoration: const InputDecoration(
                      labelText: 'No. Dokumen',
                      hintText: 'FIN/001/2026',
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'No. dokumen wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration:
                        const InputDecoration(labelText: 'Jenis Dokumen'),
                    items: [
                      ...documentTypes.where((e) => e != 'Lainnya'),
                      'Lainnya'
                    ]
                        .map((e) => DropdownMenuItem(
                            value: e,
                            child:
                                Text(e == 'Lainnya' ? 'Tulis jenis lain…' : e)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      kind = v ?? kind;
                      customKindMode = kind == 'Lainnya';
                      _scheduleLocalDraftSave();
                    }),
                  ),
                  if (customKindMode) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                        controller: customKind,
                        decoration: const InputDecoration(
                            labelText: 'Jenis dokumen lainnya',
                            hintText: 'Contoh: Berita Acara'),
                        validator: (v) => v == null || v.trim().isEmpty
                            ? 'Jenis dokumen perlu diisi.'
                            : null),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: name,
                    decoration:
                        const InputDecoration(labelText: 'Nama Dokumen'),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Nama dokumen wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: amount,
                    keyboardType: TextInputType.number,
                    inputFormatters: [ThousandsSeparatorInputFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'Total Harga (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                    validator: (v) => v == null ||
                            num.tryParse(v.replaceAll(RegExp(r'[^0-9]'), '')) ==
                                null
                        ? 'Masukkan nominal yang valid.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  const SizedBox(height: 22),
                  _FormSection(
                      icon: Icons.person_outline,
                      title: 'PIC & persetujuan',
                      subtitle:
                          'Tulis nama PIC; nama yang sering dipakai akan disarankan.'),
                  Autocomplete<String>(
                    initialValue: TextEditingValue(text: manualPicName.text),
                    optionsBuilder: (value) {
                      final query = value.text.trim().toLowerCase();
                      if (query.isEmpty) return const Iterable<String>.empty();
                      return picSuggestions
                          .map((item) => item['full_name'].toString())
                          .where((name) => name.toLowerCase().contains(query));
                    },
                    onSelected: (value) => manualPicName.text = value,
                    fieldViewBuilder:
                        (context, controller, focusNode, onSubmit) {
                      if (controller.text.isEmpty &&
                          manualPicName.text.isNotEmpty) {
                        controller.text = manualPicName.text;
                      }
                      return TextFormField(
                        controller: controller,
                        focusNode: focusNode,
                        textCapitalization: TextCapitalization.words,
                        onChanged: (value) => manualPicName.text = value,
                        decoration: const InputDecoration(
                            labelText: 'Nama PIC Finance',
                            hintText: 'Ketik nama PIC'),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'Nama PIC wajib diisi.'
                                : null,
                      );
                    },
                    optionsViewBuilder: (context, onSelected, options) => Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 300,
                          child: ListView(
                              shrinkWrap: true,
                              padding: const EdgeInsets.all(6),
                              children: options
                                  .map((option) => ListTile(
                                      leading: const Icon(Icons.person_outline),
                                      title: Text(option),
                                      subtitle: const Text('Sering digunakan'),
                                      onTap: () => onSelected(option)))
                                  .toList()),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                      'PIC dapat menandatangani langsung pada perangkat setelah formulir ini diisi.',
                      style: TextStyle(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Tanggal Submit: ${dateId.format(submitted)}'),
                    trailing: const Icon(Icons.calendar_month),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                        initialDate: submitted,
                      );
                      if (d != null)
                        setState(() {
                          submitted = d;
                          _scheduleLocalDraftSave();
                        });
                    },
                  ),
                  const SizedBox(height: 14),
                  _FormSection(
                      icon: Icons.attach_file,
                      title: 'Lampiran & catatan',
                      subtitle:
                          'Lampiran dan tanda tangan disimpan bersama dokumen di Supabase.'),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton.icon(
                      onPressed: _takePhoto,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('Foto'),
                    )),
                    const SizedBox(width: 10),
                    Expanded(
                        child: OutlinedButton.icon(
                      onPressed: _pickAttachment,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Pilih file'),
                    )),
                  ]),
                  if (fileName != null) ...[
                    const SizedBox(height: 8),
                    Chip(
                        avatar: const Icon(Icons.attach_file, size: 18),
                        label:
                            Text(fileName!, overflow: TextOverflow.ellipsis)),
                  ] else if (widget.document?['file_url'] != null) ...[
                    const SizedBox(height: 8),
                    Text(
                        'Lampiran saat ini: ${widget.document!['file_url'].toString().split('/').last}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: notes,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (opsional)',
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!isBundleDocument) ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed:
                            busy || readingPhoto ? null : () => save(true),
                        child: Text(
                          busy
                              ? 'Menyimpan…'
                              : widget.document == null
                                  ? 'Simpan & tanda tangani bersama PIC'
                                  : 'Simpan & tanda tangani ulang',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed:
                          busy || readingPhoto ? null : () => save(false),
                      child: Text(widget.document == null
                          ? 'Simpan draft'
                          : 'Simpan perubahan'),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
}

class ThousandsSeparatorInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue(text: '');
    final grouped = digits.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => '.',
    );
    return TextEditingValue(
      text: grouped,
      selection: TextSelection.collapsed(offset: grouped.length),
    );
  }
}

class CreateBundlePage extends StatefulWidget {
  const CreateBundlePage({super.key});

  @override
  State<CreateBundlePage> createState() => _CreateBundlePageState();
}

class _CreateBundlePageState extends State<CreateBundlePage> {
  final bundleName = TextEditingController();
  final picName = TextEditingController();
  final entries = <_BundleDocumentDraft>[
    _BundleDocumentDraft(),
    _BundleDocumentDraft(),
  ];
  DateTime submitted = DateTime.now();
  bool busy = false;
  Timer? _draftTimer;
  bool _restoringDraft = false;

  @override
  void initState() {
    super.initState();
    bundleName.addListener(_scheduleLocalDraftSave);
    picName.addListener(_scheduleLocalDraftSave);
    for (final entry in entries) {
      _listenEntry(entry);
    }
    _restoreLocalDraft();
  }

  void _listenEntry(_BundleDocumentDraft entry) {
    entry.number.addListener(_scheduleLocalDraftSave);
    entry.name.addListener(_scheduleLocalDraftSave);
    entry.amount.addListener(_scheduleLocalDraftSave);
  }

  Future<void> _restoreLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('docubase_local_bundle_draft');
    if (saved == null || !mounted) return;
    final restore = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pulihkan bundle sebelumnya?'),
        content: const Text(
            'Data kolom bundle tersimpan di perangkat. File lampiran perlu dipilih kembali.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Hapus')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Pulihkan')),
        ],
      ),
    );
    if (!mounted) return;
    if (restore != true) {
      await prefs.remove('docubase_local_bundle_draft');
      return;
    }
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      _restoringDraft = true;
      bundleName.text = data['name']?.toString() ?? '';
      picName.text = data['pic']?.toString() ?? '';
      submitted =
          DateTime.tryParse(data['submitted']?.toString() ?? '') ?? submitted;
      for (final entry in entries) {
        entry.dispose();
      }
      entries.clear();
      for (final raw in (data['entries'] as List? ?? const [])) {
        final row = Map<String, dynamic>.from(raw as Map);
        final entry = _BundleDocumentDraft()
          ..type = row['type']?.toString() ?? documentTypes.first;
        entry.number.text = row['number']?.toString() ?? '';
        entry.name.text = row['name']?.toString() ?? '';
        entry.amount.text = row['amount']?.toString() ?? '';
        entries.add(entry);
        _listenEntry(entry);
      }
      while (entries.length < 2) {
        final entry = _BundleDocumentDraft();
        entries.add(entry);
        _listenEntry(entry);
      }
      if (mounted) setState(() {});
    } catch (_) {
      await prefs.remove('docubase_local_bundle_draft');
    } finally {
      _restoringDraft = false;
    }
  }

  void _scheduleLocalDraftSave() {
    if (_restoringDraft || !mounted) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 700), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'docubase_local_bundle_draft',
          jsonEncode({
            'name': bundleName.text,
            'pic': picName.text,
            'submitted': submitted.toIso8601String(),
            'entries': entries
                .map((entry) => {
                      'number': entry.number.text,
                      'name': entry.name.text,
                      'amount': entry.amount.text,
                      'type': entry.type,
                    })
                .toList(),
          }));
    });
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    bundleName.dispose();
    picName.dispose();
    for (final entry in entries) {
      entry.dispose();
    }
    super.dispose();
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _scanEntry(_BundleDocumentDraft entry) async {
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
        maxWidth: 2600,
      );
      if (photo == null || !mounted) return;
      setState(() => entry.readingOcr = true);
      final detected = await _recognizeDocumentImage(photo.path);
      var fields = 0;
      if (detected.number != null) {
        entry.number.text = detected.number!;
        fields++;
      }
      if (detected.type != null && documentTypes.contains(detected.type)) {
        entry.type = detected.type!;
        fields++;
      }
      if (detected.name?.isNotEmpty == true) {
        entry.name.text = detected.name!;
        fields++;
      }
      if (detected.amount != null) {
        entry.amount.text =
            NumberFormat('#,##0', 'id_ID').format(detected.amount);
        fields++;
      }
      if (mounted) {
        setState(() {});
        _message(fields == 0
            ? 'Data dokumen ini belum terbaca. Isi kolomnya secara manual.'
            : '$fields data dokumen terdeteksi. Periksa kembali hasilnya.');
      }
    } catch (e) {
      if (mounted) {
        _message(e is UnsupportedError
            ? 'OCR tersedia di Android/iOS.'
            : 'Foto tidak dapat dibaca: $e');
      }
    } finally {
      if (mounted) setState(() => entry.readingOcr = false);
    }
  }

  Future<void> _attachEntry(_BundleDocumentDraft entry) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Foto lampiran dokumen'),
            onTap: () => Navigator.pop(context, 'camera'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Pilih PDF atau gambar'),
            onTap: () => Navigator.pop(context, 'file'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      Uint8List? bytes;
      String? name;
      if (choice == 'camera') {
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 88,
          maxWidth: 2200,
        );
        if (photo != null) {
          bytes = await photo.readAsBytes();
          name = photo.name.isEmpty
              ? 'Lampiran_${DateTime.now().millisecondsSinceEpoch}.jpg'
              : photo.name;
        }
      } else {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
          withData: true,
        );
        bytes = picked?.files.single.bytes;
        name = picked?.files.single.name;
      }
      if (bytes == null || name == null || !mounted) return;
      setState(() {
        entry.attachmentBytes = bytes;
        entry.attachmentName = name;
      });
    } catch (e) {
      if (mounted) _message('Lampiran tidak dapat dipilih: $e');
    }
  }

  Future<void> _save({required bool sign}) async {
    if (picName.text.trim().isEmpty) {
      _message('Nama PIC perlu diisi.');
      return;
    }
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry.number.text.trim().isEmpty ||
          entry.name.text.trim().isEmpty ||
          num.tryParse(entry.amount.text.replaceAll(RegExp(r'\D'), '')) ==
              null) {
        _message('Lengkapi nomor, jenis, nama, dan total dokumen ke-${i + 1}.');
        return;
      }
    }
    final numbers =
        entries.map((e) => e.number.text.trim().toLowerCase()).toSet();
    if (numbers.length != entries.length) {
      _message(
          'Setiap dokumen dalam bundle harus memiliki nomor yang berbeda.');
      return;
    }

    final name = bundleName.text.trim().isEmpty
        ? 'Bundle ${DateFormat('dd MMM yyyy HH:mm', 'id_ID').format(DateTime.now())}'
        : bundleName.text.trim();
    Uint8List? signature;
    final total = entries.fold<num>(
      0,
      (sum, entry) =>
          sum + num.parse(entry.amount.text.replaceAll(RegExp(r'\D'), '')),
    );
    if (sign) {
      signature = await _captureSignature(
        context,
        picName.text.trim(),
        documentNumber: '${entries.length} dokumen dalam bundle',
        documentName: name,
        amount: rupiah.format(total),
      );
      if (signature == null) return;
    }

    setState(() => busy = true);
    try {
      final service = TrackerService();
      final data = <Map<String, dynamic>>[];
      for (final entry in entries) {
        String? filePath;
        if (entry.attachmentBytes != null && entry.attachmentName != null) {
          final file = entry.attachmentName!;
          final ext = file.split('.').last.toLowerCase();
          final mime = ext == 'pdf'
              ? 'application/pdf'
              : ext == 'png'
                  ? 'image/png'
                  : 'image/jpeg';
          filePath = await service.upload(
            'documents',
            '${DateTime.now().microsecondsSinceEpoch}_$file',
            entry.attachmentBytes!,
            mime,
          );
        }
        data.add(<String, dynamic>{
          'document_number': entry.number.text.trim(),
          'document_type': entry.type,
          'document_name': entry.name.text.trim(),
          'total_amount':
              num.parse(entry.amount.text.replaceAll(RegExp(r'\D'), '')),
          'pic_id': null,
          'pic_name': picName.text.trim(),
          'pic_department': 'Finance',
          'submitted_date': DateFormat('yyyy-MM-dd').format(submitted),
          'file_url': filePath,
          'notes': '',
        });
      }
      final id = _newBundleId();
      await service.createBundle(id, name, data);
      if (sign && signature != null) {
        await service.signBundle(id, picName.text.trim(), signature);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('docubase_local_bundle_draft');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        final details = e.toString().toLowerCase();
        _message(details.contains('bundle_id') ||
                details.contains('pgrst204') ||
                details.contains('42703')
            ? 'Supabase belum mengenali kolom bundle. Jalankan supabase/migrations/202611100001_document_bundles.sql di SQL Editor, lalu coba lagi.'
            : 'Bundle gagal disimpan. Periksa koneksi Supabase. $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Tambah bundle dokumen')),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const _FormSection(
              icon: Icons.folder_copy_outlined,
              title: 'Informasi bundle',
              subtitle:
                  'Isi beberapa dokumen. PIC akan menandatangani seluruh bundle satu kali.',
            ),
            TextField(
              controller: bundleName,
              decoration:
                  const InputDecoration(labelText: 'Nama bundle (opsional)'),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                  'Isian disimpan otomatis di perangkat. Lampiran perlu dipilih kembali jika formulir dipulihkan.',
                  style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: picName,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nama PIC Finance'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Tanggal Submit: ${dateId.format(submitted)}'),
              trailing: const Icon(Icons.calendar_month),
              onTap: () async {
                final date = await showDatePicker(
                  context: context,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  initialDate: submitted,
                );
                if (date != null)
                  setState(() {
                    submitted = date;
                    _scheduleLocalDraftSave();
                  });
              },
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Text('Dokumen (${entries.length})',
                    style: Theme.of(context).textTheme.titleLarge),
              ),
              IconButton.filledTonal(
                tooltip: 'Tambah dokumen',
                onPressed: busy
                    ? null
                    : () => setState(() {
                          final entry = _BundleDocumentDraft();
                          entries.add(entry);
                          _listenEntry(entry);
                          _scheduleLocalDraftSave();
                        }),
                icon: const Icon(Icons.add),
              ),
            ]),
            ...entries.asMap().entries.map((item) {
              final index = item.key;
              final entry = item.value;
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text('Dokumen ${index + 1}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        if (entries.length > 2)
                          IconButton(
                            tooltip: 'Hapus dari bundle',
                            onPressed: busy
                                ? null
                                : () => setState(() {
                                      entries.removeAt(index).dispose();
                                      _scheduleLocalDraftSave();
                                    }),
                            icon: const Icon(Icons.delete_outline),
                          ),
                      ]),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: busy
                              ? null
                              : () async {
                                  final row =
                                      await _chooseRecentDocument(context);
                                  if (row == null || !mounted) return;
                                  final savedType =
                                      row['document_type']?.toString() ?? '';
                                  setState(() {
                                    if (documentTypes.contains(savedType))
                                      entry.type = savedType;
                                    entry.name.text =
                                        row['document_name']?.toString() ?? '';
                                    entry.amount.text =
                                        NumberFormat('#,##0', 'id_ID')
                                            .format(row['total_amount'] ?? 0);
                                  });
                                  _scheduleLocalDraftSave();
                                },
                          icon: const Icon(Icons.copy_all_outlined),
                          label: const Text('Pakai data sebelumnya'),
                        ),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: busy || entry.readingOcr
                              ? null
                              : () => _scanEntry(entry),
                          icon: entry.readingOcr
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.document_scanner_outlined),
                          label: Text(entry.readingOcr
                              ? 'Membaca dokumen…'
                              : 'Foto dokumen untuk isi otomatis'),
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: busy ? null : () => _attachEntry(entry),
                          icon: const Icon(Icons.attach_file_rounded),
                          label: const Text('Tambahkan lampiran dokumen ini'),
                        ),
                      ),
                      if (entry.attachmentName != null) ...[
                        const SizedBox(height: 4),
                        Chip(
                          avatar: const Icon(Icons.attach_file, size: 16),
                          label: Text(entry.attachmentName!,
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      TextField(
                        controller: entry.number,
                        decoration:
                            const InputDecoration(labelText: 'No. Dokumen'),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: entry.type,
                        decoration:
                            const InputDecoration(labelText: 'Jenis Dokumen'),
                        items: documentTypes
                            .where((type) => type != 'Lainnya')
                            .map((type) => DropdownMenuItem(
                                value: type, child: Text(type)))
                            .toList(),
                        onChanged: (value) => setState(() {
                          entry.type = value ?? entry.type;
                          _scheduleLocalDraftSave();
                        }),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: entry.name,
                        decoration:
                            const InputDecoration(labelText: 'Nama Dokumen'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: entry.amount,
                        keyboardType: TextInputType.number,
                        inputFormatters: [ThousandsSeparatorInputFormatter()],
                        decoration: const InputDecoration(
                          labelText: 'Total Harga',
                          prefixText: 'Rp ',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : () => _save(sign: true),
              icon: const Icon(Icons.draw_rounded),
              label:
                  Text(busy ? 'Menyimpan…' : 'Simpan & tanda tangan satu kali'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: busy ? null : () => _save(sign: false),
              child: const Text('Simpan bundle sebagai draft'),
            ),
            const SizedBox(height: 8),
            Text(
              'Setiap dokumen dapat dipindai dengan OCR dan memiliki satu lampiran sendiri. Foto OCR hanya mengisi data; foto lampiran disimpan bersama dokumen.',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      );
}

class DocumentDetailPage extends StatefulWidget {
  const DocumentDetailPage({super.key, required this.document, this.onUpdated});
  final Map<String, dynamic> document;
  final VoidCallback? onUpdated;
  @override
  State<DocumentDetailPage> createState() => _DocumentDetailPageState();
}

class _DocumentDetailPageState extends State<DocumentDetailPage> {
  final service = TrackerService();
  late Map<String, dynamic> document;
  late Future<List<Map<String, dynamic>>> historyFuture;
  bool actionBusy = false;

  @override
  void initState() {
    super.initState();
    document = Map<String, dynamic>.from(widget.document);
    historyFuture = service.history(document['id'].toString());
  }

  Future<void> _reload() async {
    final id = document['id'].toString();
    try {
      final latest = await service.document(id);
      if (!mounted) return;
      setState(() {
        document = latest;
        historyFuture = service.history(id);
      });
      widget.onUpdated?.call();
    } catch (e) {
      if (mounted) {
        _showMessage(
            'Status sudah diproses, tetapi detail belum termuat ulang. Tarik layar ke bawah untuk mencoba lagi. $e');
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _deleteDocument() async {
    final code = await _requestDeletionCode(
      context,
      deleteAll: false,
      documentNumber: document['document_number']?.toString(),
    );
    if (code == null || !mounted) return;
    setState(() => actionBusy = true);
    try {
      await service.deleteDocumentsWithCode(code,
          documentId: document['id'].toString());
      widget.onUpdated?.call();
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dokumen dan lampirannya dihapus.')),
      );
    } catch (error) {
      if (mounted) _showMessage('Penghapusan gagal: $error');
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  Future<void> _addAttachmentAfterApproval() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
          child: Wrap(children: [
        ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Ambil foto sekarang'),
            onTap: () => Navigator.pop(context, 'camera')),
        ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Pilih file PDF atau gambar'),
            onTap: () => Navigator.pop(context, 'file')),
      ])),
    );
    if (choice == null || !mounted) return;
    Uint8List? bytes;
    String? name;
    if (choice == 'camera') {
      final photo = await ImagePicker().pickImage(
          source: ImageSource.camera, imageQuality: 88, maxWidth: 2200);
      if (photo != null) {
        bytes = await photo.readAsBytes();
        name = photo.name.isEmpty
            ? 'Lampiran_${DateTime.now().millisecondsSinceEpoch}.jpg'
            : photo.name;
      }
    } else {
      final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
          withData: true);
      bytes = result?.files.single.bytes;
      name = result?.files.single.name;
    }
    if (bytes == null || name == null || !mounted) return;
    setState(() => actionBusy = true);
    try {
      final ext = name.split('.').last.toLowerCase();
      final mime = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';
      final path = await service.upload('documents',
          '${DateTime.now().millisecondsSinceEpoch}_$name', bytes, mime);
      await service.addApprovedAttachment(document['id'].toString(), path);
      await _reload();
      if (mounted) {
        _showMessage(
            'Lampiran berhasil ditambahkan ke dokumen yang disetujui.');
      }
    } catch (e) {
      if (mounted) _showMessage('Lampiran gagal disimpan: $e');
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  Future<void> _addAttachmentToDraft() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Ambil foto lampiran'),
            onTap: () => Navigator.pop(context, 'camera'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Pilih file PDF atau gambar'),
            onTap: () => Navigator.pop(context, 'file'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;

    Uint8List? bytes;
    String? fileName;
    try {
      if (choice == 'camera') {
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 88,
          maxWidth: 2200,
        );
        if (photo != null) {
          bytes = await photo.readAsBytes();
          fileName = photo.name.isEmpty
              ? 'Lampiran_${DateTime.now().millisecondsSinceEpoch}.jpg'
              : photo.name;
        }
      } else {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
          withData: true,
        );
        bytes = picked?.files.single.bytes;
        fileName = picked?.files.single.name;
      }
    } catch (e) {
      if (mounted) _showMessage('Lampiran tidak dapat diambil: $e');
      return;
    }
    if (bytes == null || fileName == null || !mounted) return;

    setState(() => actionBusy = true);
    try {
      final ext = fileName.split('.').last.toLowerCase();
      final mime = ext == 'pdf'
          ? 'application/pdf'
          : ext == 'png'
              ? 'image/png'
              : 'image/jpeg';
      final path = await service.upload(
        'documents',
        '${DateTime.now().millisecondsSinceEpoch}_$fileName',
        bytes,
        mime,
      );
      await service.addDraftAttachment(document['id'].toString(), path);
      await _reload();
      if (mounted) _showMessage('Lampiran berhasil ditambahkan ke draft.');
    } catch (e) {
      if (mounted) _showMessage('Lampiran draft gagal disimpan: $e');
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = document, p = d['profiles'] as Map<String, dynamic>? ?? {};
    final id = d['id'].toString(), state = d['status']?.toString() ?? 'draft';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Detail Dokumen'),
        actions: [
          IconButton(
            tooltip: 'Hapus dokumen',
            onPressed: actionBusy ? null : _deleteDocument,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: historyFuture,
          builder: (context, historySnapshot) {
            final history = historySnapshot.data ?? [];
            final lastRevision = history.reversed
                .where((event) => event['action'] == 'revision_requested')
                .firstOrNull;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
              children: [
                Text(d['document_name'] ?? '',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme.onSurface)),
                const SizedBox(height: 5),
                Text(d['document_number'] ?? '',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500)),
                const SizedBox(height: 16),
                _statusSummary(state),
                if (state == 'need_revision' && lastRevision != null) ...[
                  const SizedBox(height: 12),
                  _revisionReason(
                      lastRevision['description']?.toString() ?? ''),
                ],
                const SizedBox(height: 18),
                _sectionHeading(
                    'Informasi dokumen', Icons.description_outlined),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Column(children: [
                      _row('Jenis dokumen', d['document_type'] ?? '—'),
                      _row(
                          'Total nilai', rupiah.format(d['total_amount'] ?? 0)),
                      _row('Tanggal dibuat', '${d['submitted_date'] ?? '—'}'),
                      _row('PIC', p['full_name'] ?? d['pic_name'] ?? '—'),
                      _row('Divisi',
                          p['department'] ?? d['pic_department'] ?? '—'),
                      if (d['notes']?.toString().trim().isNotEmpty == true)
                        _row('Catatan', d['notes'].toString()),
                    ]),
                  ),
                ),
                const SizedBox(height: 18),
                _sectionHeading('Lampiran', Icons.attach_file_rounded),
                if (d['file_url'] != null)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final bytes =
                            await service.asset(d['file_url']?.toString());
                        if (!context.mounted || bytes == null) return;
                        final name = d['file_url']
                            .toString()
                            .split('_')
                            .skip(1)
                            .join('_');
                        await showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                                  title: Text(
                                      name.isEmpty ? 'Lampiran dokumen' : name),
                                  content: name.toLowerCase().endsWith('.pdf')
                                      ? const Text(
                                          'Lampiran PDF tersimpan dengan dokumen ini di Supabase.')
                                      : Image.memory(bytes,
                                          fit: BoxFit.contain),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: const Text('Tutup'))
                                  ],
                                ));
                      },
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(d['file_url'].toString().split('/').last,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  )
                else
                  _infoPanel(
                      icon: Icons.upload_file_outlined,
                      text: 'Belum ada lampiran untuk dokumen ini.'),
                if (state == 'draft' && d['file_url'] == null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: actionBusy ? null : _addAttachmentToDraft,
                      icon: const Icon(Icons.add_a_photo_outlined),
                      label: const Text('Tambahkan foto atau file ke draft'),
                    ),
                  ),
                ],
                if (state == 'signed' && d['file_url'] == null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed:
                            actionBusy ? null : _addAttachmentAfterApproval,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('Tambahkan bukti (1 kali)'),
                      )),
                ],
                const SizedBox(height: 18),
                if (state == 'need_revision') ...[
                  _sectionHeading('Tindak lanjut', Icons.build_circle_outlined),
                  _infoPanel(
                      icon: Icons.tips_and_updates_outlined,
                      text: d['bundle_id'] == null
                          ? 'Baca catatan PIC, perbaiki informasi atau lampiran, lalu serahkan kembali perangkat kepada PIC.'
                          : 'Perbaiki dokumen ini. Setelah seluruh bundle siap, PIC dapat menyetujuinya dengan satu tanda tangan.'),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: actionBusy
                          ? null
                          : () async {
                              final result = await Navigator.push<String>(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => CreateDocumentPage(
                                          document: document)));
                              if (result != null && mounted) {
                                await _reload();
                                if (!mounted) return;
                                _showMessage(result == 'signed'
                                    ? 'Perbaikan disimpan dan PIC sudah menandatangani.'
                                    : 'Perubahan tersimpan. Status tetap Perlu revisi sampai PIC menyetujui.');
                              }
                            },
                      icon: const Icon(Icons.edit_note_rounded),
                      label: Text(d['bundle_id'] == null
                          ? 'Perbaiki dokumen'
                          : 'Perbaiki dokumen dalam bundle'),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
                if ((state == 'draft' || state == 'need_revision') &&
                    d['bundle_id'] == null) ...[
                  _sectionHeading('Tinjau dokumen', Icons.fact_check_outlined),
                  _infoPanel(
                      icon: Icons.visibility_outlined,
                      text:
                          'Serahkan perangkat kepada PIC. PIC dapat memeriksa informasi lalu menggambar tanda tangan di layar.'),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: actionBusy ? null : () => _signDialog(id),
                      icon: const Icon(Icons.draw_rounded),
                      label: const Text('PIC setujui & tanda tangani'),
                    ),
                  ),
                  if (state == 'draft') ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed:
                            actionBusy ? null : () => _revisionDialog(id),
                        icon: const Icon(Icons.edit_note_rounded),
                        label: const Text('Tandai perlu revisi'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                ],
                if ((state == 'draft' || state == 'need_revision') &&
                    d['bundle_id'] != null) ...[
                  _infoPanel(
                    icon: Icons.folder_copy_outlined,
                    text:
                        'Dokumen ini berada dalam bundle. PIC menyetujui atau meminta revisi untuk seluruh bundle dengan satu tindakan.',
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: actionBusy
                        ? null
                        : () async {
                            final bundleId = d['bundle_id'].toString();
                            final navigator = Navigator.of(context);
                            final docs =
                                await service.bundleDocuments(bundleId);
                            if (!mounted) return;
                            await navigator.push<void>(
                              MaterialPageRoute(
                                builder: (_) => DocumentBundleDetailPage(
                                  bundleId: bundleId,
                                  initialDocuments: docs,
                                  onUpdated: widget.onUpdated,
                                ),
                              ),
                            );
                            if (mounted) await _reload();
                          },
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('Buka bundle untuk persetujuan'),
                  ),
                  const SizedBox(height: 18),
                ],
                if (state == 'signed') ...[
                  _sectionHeading('Bukti persetujuan', Icons.verified_outlined),
                  _signatureCard(id, p['full_name']?.toString() ?? ''),
                  const SizedBox(height: 16),
                ],
                _sectionHeading('Perjalanan dokumen', Icons.timeline_rounded),
                _historyPanel(historySnapshot),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _sectionHeading(String title, IconData icon) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
          const SizedBox(width: 9),
          Text(title,
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSurface)),
        ]),
      );

  Widget _statusSummary(String state) {
    final color = _statusColor(context, state);
    final explanation = switch (state) {
      'signed' =>
        'Selesai. PIC sudah menyetujui dan menandatangani dokumen ini.',
      'need_revision' =>
        'PIC meminta perbaikan. Baca catatannya, perbaiki data, lalu serahkan kembali ke PIC.',
      'waiting_signature' =>
        'Dokumen masih menunggu tanda tangan PIC di perangkat.',
      'cancelled' => 'Dokumen ini telah dibatalkan.',
      'submitted' => 'Dokumen sudah terkirim dan sedang diproses.',
      _ => 'Dokumen masih tersimpan sebagai draft dan belum dikirim ke PIC.',
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: .24))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
                color: color.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(13)),
            child: Icon(_statusIcon(state), color: color)),
        const SizedBox(width: 13),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_statusTitle(state),
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 5),
          Text(explanation,
              style: TextStyle(
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ])),
      ]),
    );
  }

  Widget _revisionReason(String reason) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: dark ? const Color(0xff3a252b) : const Color(0xfffbe7e2),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: dark ? const Color(0xff70404a) : const Color(0xfff2c4b7))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.chat_bubble_outline_rounded,
              color: dark ? const Color(0xffff9386) : const Color(0xffb03a26),
              size: 18),
          SizedBox(width: 8),
          Text('Alasan revisi dari PIC',
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color:
                      dark ? const Color(0xffffb4a9) : const Color(0xff842d20)))
        ]),
        const SizedBox(height: 8),
        Text(
            reason.replaceFirst(
                RegExp(r'^Alasan revisi:\s*', caseSensitive: false), ''),
            style: TextStyle(
                color: dark ? const Color(0xffffd9d3) : const Color(0xff5f261d),
                height: 1.45)),
      ]),
    );
  }

  Widget _historyPanel(AsyncSnapshot<List<Map<String, dynamic>>> snap) {
    if (snap.connectionState == ConnectionState.waiting) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(16),
              child: Row(children: [
                SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Memuat riwayat dokumen…')
              ])));
    }
    if (snap.hasError) {
      return _infoPanel(
          icon: Icons.sync_problem_outlined,
          text:
              'Riwayat belum dapat dimuat. Tarik layar ke bawah untuk mencoba lagi. Detail: ${snap.error}');
    }
    final events = snap.data ?? [];
    if (events.isEmpty) {
      return _infoPanel(
          icon: Icons.history_rounded,
          text: 'Belum ada aktivitas pada dokumen ini.');
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
            children: events.asMap().entries.map((entry) {
          final index = entry.key;
          final event = entry.value;
          final isLast = index == events.length - 1;
          final action = event['action']?.toString() ?? '';
          final description = event['description']?.toString() ?? '';
          String? detail = action == 'revision_requested'
              ? 'Alasan revisi: ${description.replaceFirst(RegExp(r'^Alasan revisi:\s*', caseSensitive: false), '')}'
              : action == 'signature_requested'
                  ? 'Dokumen diteruskan kepada PIC untuk ditinjau.'
                  : action == 'signed'
                      ? 'PIC menyetujui dan menandatangani dokumen.'
                      : null;
          final created = DateTime.parse(event['created_at']).toLocal();
          if (action == 'attachment_added') {
            final approvals = events
                .where((item) => item['action'] == 'signed')
                .map((item) =>
                    DateTime.tryParse(item['created_at']?.toString() ?? ''))
                .whereType<DateTime>()
                .toList();
            if (approvals.isNotEmpty) {
              final elapsed = created.difference(approvals.last.toLocal());
              detail =
                  'Bukti dilampirkan ${_elapsedLabel(elapsed)} setelah dokumen disetujui.';
            } else {
              detail = 'Bukti dilampirkan setelah dokumen disetujui.';
            }
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 28,
                child: Column(children: [
                  Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10)),
                      child: Icon(_eventIcon(action),
                          size: 16,
                          color: Theme.of(context).colorScheme.primary)),
                  if (!isLast)
                    Container(
                        width: 2,
                        height: detail == null ? 38 : 58,
                        color: Theme.of(context).colorScheme.outlineVariant),
                ])),
            const SizedBox(width: 12),
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_eventTitle(action),
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color:
                                      Theme.of(context).colorScheme.onSurface)),
                          if (detail != null) ...[
                            const SizedBox(height: 4),
                            Text(detail,
                                style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                    height: 1.35))
                          ],
                          const SizedBox(height: 4),
                          Text(
                              DateFormat('dd MMM yyyy · HH:mm', 'id_ID')
                                  .format(created),
                              style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 12)),
                        ]))),
          ]);
        }).toList()),
      ),
    );
  }

  IconData _eventIcon(String action) => switch (action) {
        'signed' => Icons.verified_rounded,
        'attachment_added' => Icons.attach_file_rounded,
        'revision_requested' => Icons.edit_note_rounded,
        'signature_requested' => Icons.outgoing_mail,
        _ => Icons.note_add_outlined,
      };

  String _eventTitle(String action) => switch (action) {
        'created' => 'Draft dokumen dibuat',
        'signature_requested' => 'Dikirim ke PIC untuk persetujuan',
        'signed' => 'Dokumen disetujui',
        'attachment_added' => 'Bukti dilampirkan setelah persetujuan',
        'revision_requested' => 'PIC meminta perbaikan',
        _ => action.replaceAll('_', ' '),
      };

  Widget _infoPanel({required IconData icon, required String text}) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
                child: Text(text,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.4))),
          ]),
        ),
      );

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 112,
              child: Text(k,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
            Expanded(
              child:
                  Text(v, style: const TextStyle(fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      );
  Widget _signatureCard(String id, String picName) => FutureBuilder<Uint8List?>(
        future: service.signature(id),
        builder: (context, snap) => Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('DISETUJUI & DITANDATANGANI',
                  style: TextStyle(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xff63d69a)
                          : const Color(0xff039855),
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 5),
              Text('PIC: ${picName.isEmpty ? 'PIC' : picName}'),
              if (document['signature_time'] != null)
                Text(
                    DateFormat('dd MMM yyyy · HH:mm', 'id_ID').format(
                        DateTime.parse(document['signature_time']).toLocal()),
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              if (snap.data != null)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10)),
                  child: Image.memory(snap.data!,
                      height: 110, fit: BoxFit.contain),
                ),
            ]),
          ),
        ),
      );
  Future<void> _signDialog(String id) async {
    final bytes = await _captureSignature(
        context, document['pic_name']?.toString() ?? 'PIC');
    if (bytes == null) return;
    setState(() => actionBusy = true);
    try {
      await service.sign(id, document['pic_name']?.toString() ?? 'PIC', bytes);
      await _reload();
      if (mounted) {
        _showMessage(
            'Disetujui. Tanda tangan dan status tersimpan di Supabase.');
      }
    } catch (e) {
      if (mounted) {
        _showMessage('Tanda tangan gagal disimpan: $e');
      }
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  Future<void> _revisionDialog(String id) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Minta perbaikan dokumen'),
        content: Form(
          key: formKey,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'Jelaskan bagian yang perlu diperbaiki. Catatan ini akan tampil di detail dokumen.'),
                const SizedBox(height: 14),
                TextFormField(
                  controller: controller,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 500,
                  autofocus: true,
                  decoration: const InputDecoration(
                      labelText: 'Alasan revisi',
                      hintText:
                          'Contoh: Mohon lampirkan invoice yang sudah ditandatangani.'),
                  validator: (value) => value == null || value.trim().length < 5
                      ? 'Tuliskan alasan minimal 5 karakter.'
                      : null,
                ),
              ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() == true) {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            child: const Text('Kirim alasan revisi'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason != null) {
      setState(() => actionBusy = true);
      try {
        await service.requestRevision(id, reason);
        await _reload();
        if (mounted) {
          _showMessage(
              'Catatan revisi tersimpan di Supabase. Perbaiki dokumen sebelum PIC menyetujui.');
        }
      } catch (e) {
        if (mounted) _showMessage('Permintaan revisi gagal dikirim: $e');
      } finally {
        if (mounted) setState(() => actionBusy = false);
      }
    }
  }
}

Future<Uint8List?> _captureSignature(
  BuildContext context,
  String picName, {
  String? documentNumber,
  String? documentName,
  String? amount,
  String signatureRole = 'PIC',
}) async {
  final key = GlobalKey<_SignatureCanvasState>();
  return showDialog<Uint8List?>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Tanda tangan $signatureRole · $picName'),
      content: SizedBox(
        width: (MediaQuery.sizeOf(context).width - 72)
            .clamp(260.0, 520.0)
            .toDouble(),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'Periksa dokumen dan gambar tanda tangan pada area di bawah.',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              if (documentNumber != null || documentName != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (documentNumber != null)
                        Text(documentNumber,
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color:
                                    Theme.of(context).colorScheme.onSurface)),
                      if (documentName != null)
                        Text(documentName,
                            style: TextStyle(
                                color:
                                    Theme.of(context).colorScheme.onSurface)),
                      if (amount != null)
                        Text(amount,
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Container(
                  height: 250,
                  width: double.infinity,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant),
                      borderRadius: BorderRadius.circular(14)),
                  child: _SignatureCanvas(key: key)),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => key.currentState?.clear(),
            child: const Text('Hapus')),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal')),
        FilledButton(
            onPressed: () async {
              final png = await key.currentState!.png();
              if (png == null) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Tanda tangan belum digambar.')));
                }
                return;
              }
              if (context.mounted) Navigator.pop(context, png);
            },
            child: const Text('Konfirmasi tanda tangan')),
      ],
    ),
  );
}

Future<Uint8List?> captureBastSignature(
  BuildContext context,
  String personName, {
  required String role,
  required String letterNumber,
}) =>
    _captureSignature(
      context,
      personName,
      documentNumber: letterNumber,
      documentName: 'Berita Acara Serah Terima Barang',
      signatureRole: role,
    );

class _SignatureCanvas extends StatefulWidget {
  const _SignatureCanvas({super.key});
  @override
  State<_SignatureCanvas> createState() => _SignatureCanvasState();
}

class _SignatureCanvasState extends State<_SignatureCanvas> {
  final boundaryKey = GlobalKey();
  final List<List<Offset>> strokes = [];
  int? activePointer;
  bool get hasInk => strokes.any((stroke) => stroke.isNotEmpty);

  void clear() => setState(() {
        strokes.clear();
        activePointer = null;
      });

  void _pointerDown(PointerDownEvent event) {
    final kind = event.kind;
    final allowed = kind == PointerDeviceKind.mouse ||
        kind == PointerDeviceKind.touch ||
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
    if (!allowed || activePointer != null) return;
    if (kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    activePointer = event.pointer;
    setState(() => strokes.add([event.localPosition]));
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != activePointer || strokes.isEmpty) return;
    setState(() => strokes.last.add(event.localPosition));
  }

  void _pointerEnd(PointerEvent event) {
    if (event.pointer == activePointer) activePointer = null;
  }

  Future<Uint8List?> png() async {
    if (!hasInk) return null;
    final boundary =
        boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        key: boundaryKey,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerEnd,
          onPointerCancel: _pointerEnd,
          child: CustomPaint(
            painter: _SignaturePainter(strokes),
            child: const SizedBox.expand(),
          ),
        ),
      );
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.strokes);
  final List<List<Offset>> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    canvas.drawLine(
      Offset(0, size.height - 16),
      Offset(size.width, size.height - 16),
      Paint()
        ..color = const Color(0xffd0d5dd)
        ..strokeWidth = 1,
    );
    final p = Paint()
      ..color = const Color(0xff14203a)
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        canvas.drawCircle(
            stroke.first, p.strokeWidth / 2, p..style = PaintingStyle.fill);
        p.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (var i = 1; i < stroke.length; i++) {
        final previous = stroke[i - 1];
        final current = stroke[i];
        final midpoint = Offset(
            (previous.dx + current.dx) / 2, (previous.dy + current.dy) / 2);
        path.quadraticBezierTo(
            previous.dx, previous.dy, midpoint.dx, midpoint.dy);
      }
      path.lineTo(stroke.last.dx, stroke.last.dy);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
