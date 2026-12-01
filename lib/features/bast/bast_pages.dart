import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/services/supabase_service.dart';
import '../documents/documents_page.dart' show captureBastSignature;

final _bastDate = DateFormat('dd MMMM yyyy', 'id_ID');

class BastDashboardPage extends StatefulWidget {
  const BastDashboardPage({super.key, this.onOpenArchive, this.onAdd});
  final VoidCallback? onOpenArchive;
  final VoidCallback? onAdd;

  @override
  State<BastDashboardPage> createState() => _BastDashboardPageState();
}

class _BastDashboardPageState extends State<BastDashboardPage> {
  late Future<List<Map<String, dynamic>>> future;

  @override
  void initState() {
    super.initState();
    future = TrackerService().bastDocuments();
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<Map<String, dynamic>>>(
        future: future,
        builder: (context, snapshot) {
          final docs = snapshot.data ?? const <Map<String, dynamic>>[];
          final approved =
              docs.where((doc) => doc['status'] == 'signed').length;
          final drafts = docs.length - approved;
          final colors = Theme.of(context).colorScheme;
          return RefreshIndicator(
            onRefresh: () async =>
                setState(() => future = TrackerService().bastDocuments()),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 100),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xff163c70), Color(0xff4287b6)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('BAST · SERAH TERIMA ASET',
                          style: TextStyle(
                              color: Colors.white70,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1)),
                      SizedBox(height: 12),
                      Text('Serah terima perangkat tercatat rapi.',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              fontWeight: FontWeight.w700)),
                      SizedBox(height: 6),
                      Text(
                          'Buat berita acara, catat quality check, dan ekspor PDF dengan tanda tangan kedua pihak.',
                          style: TextStyle(color: Colors.white, height: 1.4)),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Text('Ringkasan BAST',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const LinearProgressIndicator()
                else if (snapshot.hasError)
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                              'Data BAST belum dapat dimuat. Jalankan migration 202611300001_bast_documents.sql dan periksa koneksi.\n${snapshot.error}')))
                else
                  Row(children: [
                    Expanded(
                        child: _BastMetricCard(
                            label: 'Total berita acara',
                            value: '${docs.length}',
                            icon: Icons.description_outlined,
                            color: colors.primary)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: _BastMetricCard(
                            label: 'Selesai ditandatangani',
                            value: '$approved',
                            icon: Icons.verified_outlined,
                            color: const Color(0xff22824b))),
                  ]),
                const SizedBox(height: 10),
                if (snapshot.hasData)
                  _BastMetricCard(
                      label: 'Draft',
                      value: '$drafts',
                      icon: Icons.edit_note_outlined,
                      color: const Color(0xffa36a16)),
                const SizedBox(height: 22),
                Card(
                  child: ListTile(
                    leading:
                        const CircleAvatar(child: Icon(Icons.add_box_outlined)),
                    title: const Text('Buat BAST perangkat'),
                    subtitle: const Text(
                        'Nomor surat dibuat otomatis berdasarkan tanggal.'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: widget.onAdd,
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                        child: Icon(Icons.inventory_2_outlined)),
                    title: const Text('Arsip serah terima'),
                    subtitle: const Text(
                        'Cari draft dan BAST yang sudah ditandatangani.'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: widget.onOpenArchive,
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class _BastMetricCard extends StatelessWidget {
  const _BastMetricCard(
      {required this.label,
      required this.value,
      required this.icon,
      required this.color});
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(children: [
            CircleAvatar(
                backgroundColor: color.withValues(alpha: .12),
                child: Icon(icon, color: color)),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(value,
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  Text(label,
                      maxLines: 2,
                      style: Theme.of(context).textTheme.bodySmall),
                ])),
          ]),
        ),
      );
}

class BastDocumentsPage extends StatefulWidget {
  const BastDocumentsPage({super.key, this.version = 0});
  final int version;

  @override
  State<BastDocumentsPage> createState() => _BastDocumentsPageState();
}

class _BastDocumentsPageState extends State<BastDocumentsPage> {
  late Future<List<Map<String, dynamic>>> future;
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    future = TrackerService().bastDocuments();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
          child: TextField(
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cari nomor surat, barang, atau nama'),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting)
                return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError)
                return Center(
                    child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                            'Arsip BAST belum dapat dimuat. Periksa migration Supabase.\n${snapshot.error}')));
              final docs = (snapshot.data ?? []).where((doc) {
                final values =
                    '${doc['letter_number']} ${doc['unit_name']} ${doc['giver_name']} ${doc['recipient_name']} ${doc['items']}';
                return values
                    .toLowerCase()
                    .contains(search.text.trim().toLowerCase());
              }).toList();
              if (docs.isEmpty)
                return const Center(child: Text('Belum ada BAST yang cocok.'));
              return RefreshIndicator(
                onRefresh: () async =>
                    setState(() => future = TrackerService().bastDocuments()),
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 100),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final signed = doc['status'] == 'signed';
                    final items = (doc['items'] as List? ?? const []);
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                            child: Icon(signed
                                ? Icons.verified_outlined
                                : Icons.edit_note_outlined)),
                        title: Text(doc['letter_number']?.toString() ?? 'BAST'),
                        subtitle: Text(
                            '${doc['recipient_name'] ?? ''} · ${items.length} item · ${signed ? 'Ditandatangani' : 'Draft'}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push<bool>(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => BastDetailPage(
                                        documentId: doc['id'].toString())))
                            .then((changed) {
                          if (changed == true && mounted)
                            setState(() =>
                                future = TrackerService().bastDocuments());
                        }),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ]);
}

class _BastItemFields {
  _BastItemFields(
      {String item = '',
      String hostname = '',
      String serial = '',
      String vendor = '',
      String note = ''})
      : item = TextEditingController(text: item),
        hostname = TextEditingController(text: hostname),
        serial = TextEditingController(text: serial),
        vendor = TextEditingController(text: vendor),
        note = TextEditingController(text: note);
  final TextEditingController item, hostname, serial, vendor, note;
  void dispose() {
    item.dispose();
    hostname.dispose();
    serial.dispose();
    vendor.dispose();
    note.dispose();
  }

  Map<String, dynamic> json() => {
        'item_name': item.text.trim(),
        'hostname': hostname.text.trim(),
        'serial_number': serial.text.trim(),
        'vendor_code': vendor.text.trim(),
        'note': note.text.trim()
      };
}

class _BastQcFields {
  _BastQcFields(
      {String name = 'Monitor',
      String result = 'Belum dicek',
      String note = ''})
      : name = TextEditingController(text: name),
        result = result,
        note = TextEditingController(text: note);
  final TextEditingController name, note;
  String result;
  void dispose() {
    name.dispose();
    note.dispose();
  }

  Map<String, dynamic> json(int index) => {
        'index': index + 1,
        'name': name.text.trim(),
        'result': result,
        'note': note.text.trim()
      };
}

class CreateBastPage extends StatefulWidget {
  const CreateBastPage({super.key, this.document});
  final Map<String, dynamic>? document;

  @override
  State<CreateBastPage> createState() => _CreateBastPageState();
}

class _CreateBastPageState extends State<CreateBastPage> {
  final form = GlobalKey<FormState>();
  final unit = TextEditingController();
  final giver = TextEditingController();
  final giverUnit = TextEditingController();
  final recipient = TextEditingController();
  final recipientUnit = TextEditingController();
  final terms = TextEditingController();
  final items = <_BastItemFields>[];
  final checks = <_BastQcFields>[];
  bool busy = false;
  bool previewTerms = false;
  bool termsLoaded = false;

  @override
  void initState() {
    super.initState();
    final doc = widget.document;
    if (doc == null) {
      items.add(_BastItemFields());
      checks.addAll(
          [_BastQcFields(name: 'Monitor'), _BastQcFields(name: 'Keyboard')]);
      _loadDefaultTerms();
    } else {
      unit.text = doc['unit_name']?.toString() ?? '';
      giver.text = doc['giver_name']?.toString() ?? '';
      giverUnit.text = doc['giver_unit']?.toString() ?? '';
      recipient.text = doc['recipient_name']?.toString() ?? '';
      recipientUnit.text = doc['recipient_unit']?.toString() ?? '';
      terms.text = doc['terms_markdown']?.toString() ?? '';
      for (final raw in (doc['items'] as List? ?? const [])) {
        final row = Map<String, dynamic>.from(raw as Map);
        items.add(_BastItemFields(
            item: row['item_name']?.toString() ?? '',
            hostname: row['hostname']?.toString() ?? '',
            serial: row['serial_number']?.toString() ?? '',
            vendor: row['vendor_code']?.toString() ?? '',
            note: row['note']?.toString() ?? ''));
      }
      for (final raw in (doc['quality_checks'] as List? ?? const [])) {
        final row = Map<String, dynamic>.from(raw as Map);
        checks.add(_BastQcFields(
            name: row['name']?.toString() ?? '',
            result: row['result']?.toString() ?? 'Belum dicek',
            note: row['note']?.toString() ?? ''));
      }
      termsLoaded = true;
    }
    if (items.isEmpty) items.add(_BastItemFields());
    if (checks.isEmpty) checks.add(_BastQcFields());
  }

  Future<void> _loadDefaultTerms() async {
    try {
      terms.text = await rootBundle.loadString('assets/bast/default_terms.md');
    } finally {
      if (mounted) setState(() => termsLoaded = true);
    }
  }

  @override
  void dispose() {
    unit.dispose();
    giver.dispose();
    giverUnit.dispose();
    recipient.dispose();
    recipientUnit.dispose();
    terms.dispose();
    for (final row in items) {
      row.dispose();
    }
    for (final row in checks) {
      row.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _payload() => {
        'unit_name': unit.text.trim(),
        'giver_name': giver.text.trim(),
        'giver_unit': giverUnit.text.trim(),
        'recipient_name': recipient.text.trim(),
        'recipient_unit': recipientUnit.text.trim(),
        'items': items.map((row) => row.json()).toList(),
        'quality_checks': checks
            .asMap()
            .entries
            .map((entry) => entry.value.json(entry.key))
            .toList(),
        'terms_markdown': terms.text,
      };

  Future<void> _save() async {
    if (!form.currentState!.validate()) return;
    if (items.any((row) => row.item.text.trim().isEmpty)) {
      _message('Nama item barang wajib diisi untuk setiap baris.');
      return;
    }
    if (checks.any((row) => row.name.text.trim().isEmpty)) {
      _message('Isi nama setiap quality check.');
      return;
    }
    setState(() => busy = true);
    try {
      final service = TrackerService();
      if (widget.document == null) {
        final result = await service.createBastDocument(_payload());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Draft ${result['letter_number']} tersimpan.')));
      } else {
        await service.updateBastDocument(
            widget.document!['id'].toString(), _payload());
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _message(
          'Draft BAST gagal disimpan. Jalankan migration BAST dan periksa koneksi. $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _message(String value) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(value)));

  InputDecoration _decoration(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint);
  Widget _section(String title, String subtitle, IconData icon) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall)
              ])),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final editing = widget.document != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit draft BAST' : 'Tambah BAST')),
      body: Form(
        key: form,
        child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
            children: [
              if (!editing)
                Card(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    child: const Padding(
                        padding: EdgeInsets.all(14),
                        child: Text(
                            'Nomor surat akan dibuat otomatis berdasarkan tanggal Jakarta saat draft disimpan.'))),
              if (editing)
                Card(
                    child: ListTile(
                        leading: const Icon(Icons.confirmation_number_outlined),
                        title: const Text('Nomor surat'),
                        subtitle: Text(
                            widget.document!['letter_number']?.toString() ??
                                ''))),
              _section(
                  'Informasi unit',
                  'Unit kerja yang melakukan serah terima.',
                  Icons.business_outlined),
              TextFormField(
                  controller: unit,
                  decoration: _decoration('Nama Unit'),
                  validator: _required),
              _section(
                  'Pemberi barang',
                  'Data pihak yang menyerahkan perangkat.',
                  Icons.outbox_outlined),
              TextFormField(
                  controller: giver,
                  decoration: _decoration('Nama Pemberi'),
                  validator: _required),
              const SizedBox(height: 10),
              TextFormField(
                  controller: giverUnit,
                  decoration: _decoration('Divisi / Unit Kerja Pemberi'),
                  validator: _required),
              _section('Penerima barang', 'Data pihak yang menerima perangkat.',
                  Icons.move_to_inbox_outlined),
              TextFormField(
                  controller: recipient,
                  decoration: _decoration('Nama Penerima'),
                  validator: _required),
              const SizedBox(height: 10),
              TextFormField(
                  controller: recipientUnit,
                  decoration: _decoration('Divisi / Unit Kerja Penerima'),
                  validator: _required),
              _section(
                  'Rincian barang',
                  'Item wajib diisi. Kolom lain boleh dikosongkan; baris minimal satu.',
                  Icons.devices_other_outlined),
              Row(children: [
                Expanded(
                    child: Text('Barang (${items.length})',
                        style: Theme.of(context).textTheme.titleMedium)),
                IconButton.filledTonal(
                    onPressed: busy
                        ? null
                        : () => setState(() => items.add(_BastItemFields())),
                    icon: const Icon(Icons.add),
                    tooltip: 'Tambah item')
              ]),
              ...items
                  .asMap()
                  .entries
                  .map((entry) => _itemEditor(entry.key, entry.value)),
              _section(
                  'Hasil quality check',
                  'Tambahkan atau kurangi pemeriksaan; minimal satu baris.',
                  Icons.fact_check_outlined),
              Row(children: [
                Expanded(
                    child: Text('Pemeriksaan (${checks.length})',
                        style: Theme.of(context).textTheme.titleMedium)),
                IconButton.filledTonal(
                    onPressed: busy
                        ? null
                        : () =>
                            setState(() => checks.add(_BastQcFields(name: ''))),
                    icon: const Icon(Icons.add),
                    tooltip: 'Tambah pemeriksaan')
              ]),
              ...checks
                  .asMap()
                  .entries
                  .map((entry) => _qcEditor(entry.key, entry.value)),
              _section(
                  'Syarat dan ketentuan',
                  'Edit langsung memakai Markdown. Tanda tangan hanya ada di halaman terakhir PDF.',
                  Icons.gavel_outlined),
              if (!termsLoaded)
                const LinearProgressIndicator()
              else ...[
                Align(
                    alignment: Alignment.centerRight,
                    child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: false, label: Text('Edit')),
                          ButtonSegment(value: true, label: Text('Pratinjau'))
                        ],
                        selected: {previewTerms},
                        onSelectionChanged: (value) =>
                            setState(() => previewTerms = value.first))),
                const SizedBox(height: 8),
                if (!previewTerms)
                  TextField(
                      controller: terms,
                      minLines: 14,
                      maxLines: null,
                      decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          hintText: '# Judul\n\n- Ketentuan pertama'))
                else
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: MarkdownBody(
                              data: terms.text.isEmpty
                                  ? '_Belum ada syarat dan ketentuan._'
                                  : terms.text))),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                  onPressed: busy ? null : _save,
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined),
                  label: Text(busy ? 'Menyimpan…' : 'Simpan draft BAST')),
            ]),
      ),
    );
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Bagian ini wajib diisi.' : null;

  Widget _itemEditor(int index, _BastItemFields row) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text('Item ${index + 1}',
                        style: const TextStyle(fontWeight: FontWeight.bold))),
                if (items.length > 1)
                  IconButton(
                      tooltip: 'Hapus item',
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                items.removeAt(index).dispose();
                              }),
                      icon: const Icon(Icons.delete_outline))
              ]),
              TextFormField(
                  controller: row.item,
                  decoration: _decoration('Item Barang'),
                  validator: _required),
              TextFormField(
                  controller: row.hostname,
                  decoration: _decoration('Hostname (opsional)')),
              TextFormField(
                  controller: row.serial,
                  decoration: _decoration('Serial Number (opsional)')),
              TextFormField(
                  controller: row.vendor,
                  decoration: _decoration('Kode Vendor (opsional)')),
              TextFormField(
                  controller: row.note,
                  decoration: _decoration('Keterangan (opsional)'),
                  minLines: 1,
                  maxLines: 3),
            ])),
      );

  Widget _qcEditor(int index, _BastQcFields row) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text('Pemeriksaan ${index + 1}',
                        style: const TextStyle(fontWeight: FontWeight.bold))),
                if (checks.length > 1)
                  IconButton(
                      tooltip: 'Hapus pemeriksaan',
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                checks.removeAt(index).dispose();
                              }),
                      icon: const Icon(Icons.delete_outline))
              ]),
              TextFormField(
                  controller: row.name,
                  decoration:
                      _decoration('Pemeriksaan, contoh: Monitor atau Keyboard'),
                  validator: _required),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                  initialValue: row.result,
                  decoration: _decoration('Hasil Quality Check'),
                  items: const ['Belum dicek', 'Baik', 'Gagal', 'Tidak ada']
                      .map((value) =>
                          DropdownMenuItem(value: value, child: Text(value)))
                      .toList(),
                  onChanged: busy
                      ? null
                      : (value) =>
                          setState(() => row.result = value ?? row.result)),
              TextFormField(
                  controller: row.note,
                  decoration: _decoration('Keterangan (opsional)')),
            ])),
      );
}

class BastDetailPage extends StatefulWidget {
  const BastDetailPage({super.key, required this.documentId});
  final String documentId;

  @override
  State<BastDetailPage> createState() => _BastDetailPageState();
}

class _BastDetailPageState extends State<BastDetailPage> {
  final service = TrackerService();
  late Future<Map<String, dynamic>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = service.bastDocument(widget.documentId);
  }

  void _reload() =>
      setState(() => future = service.bastDocument(widget.documentId));

  Future<void> _edit() async {
    final doc = await service.bastDocument(widget.documentId);
    if (!mounted) return;
    final changed = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => CreateBastPage(document: doc)));
    if (changed == true && mounted) _reload();
  }

  Future<String?> _askDeleteCode(Map<String, dynamic> doc) async {
    final code = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus BAST?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              'BAST ${doc['letter_number']} akan dihapus permanen beserta tanda tangan dan riwayat revisinya. Masukkan activation code penghapusan.'),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Kode aktivasi penghapusan',
              helperText: 'Gunakan kode sekali pakai untuk penghapusan.',
            ),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Batal')),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () {
              if (code.text.trim().isNotEmpty) {
                Navigator.pop(context, code.text.trim());
              }
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('Hapus permanen'),
          ),
        ],
      ),
    );
    code.dispose();
    return result;
  }

  Future<void> _delete(Map<String, dynamic> doc) async {
    final code = await _askDeleteCode(doc);
    if (code == null || !mounted) return;
    setState(() => busy = true);
    try {
      await service.deleteBastWithCode(code, widget.documentId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('BAST beserta tanda tangannya dihapus.')));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Penghapusan BAST gagal: $e')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _sign(Map<String, dynamic> doc) async {
    final giver = await captureBastSignature(
        context, doc['giver_name'].toString(),
        role: 'Pemberi', letterNumber: doc['letter_number'].toString());
    if (giver == null || !mounted) return;
    final recipient = await captureBastSignature(
        context, doc['recipient_name'].toString(),
        role: 'Penerima', letterNumber: doc['letter_number'].toString());
    if (recipient == null || !mounted) return;
    setState(() => busy = true);
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final giverPath = await service.upload('signatures',
          'bast-${doc['id']}-giver-$timestamp.png', giver, 'image/png');
      final recipientPath = await service.upload('signatures',
          'bast-${doc['id']}-recipient-$timestamp.png', recipient, 'image/png');
      await service.signBastDocument(
          widget.documentId, giverPath, recipientPath);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('BAST ditandatangani oleh kedua pihak.')));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Tanda tangan BAST gagal: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _export(Map<String, dynamic> doc) async {
    setState(() => busy = true);
    try {
      final giver =
          await service.signatureAsset(doc['giver_signature_path']?.toString());
      final recipient = await service
          .signatureAsset(doc['recipient_signature_path']?.toString());
      final bytes = await BastPdfExporter.generate(doc, giver, recipient);
      final safeNumber = doc['letter_number']
          .toString()
          .replaceAll(RegExp(r'[^A-Za-z0-9.-]'), '_');
      final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Simpan PDF BAST',
          fileName: '$safeNumber.pdf',
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: bytes);
      if (path != null && mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('PDF BAST berhasil disimpan.')));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF BAST gagal dibuat: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Detail BAST')),
        body: FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting)
              return const Center(child: CircularProgressIndicator());
            if (snapshot.hasError)
              return Center(
                  child: Text('BAST gagal dimuat: ${snapshot.error}'));
            final doc = snapshot.data!;
            final signed = doc['status'] == 'signed';
            final items = (doc['items'] as List? ?? const []).cast<Map>();
            final checks =
                (doc['quality_checks'] as List? ?? const []).cast<Map>();
            final termsPreview = (doc['terms_markdown'] as String? ?? '')
                .split('\n')
                .where((line) => line.trim().isNotEmpty)
                .take(3)
                .join('\n');
            return ListView(padding: const EdgeInsets.all(18), children: [
              Text(doc['letter_number']?.toString() ?? '',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Card(
                  child: ListTile(
                      leading: Icon(signed ? Icons.verified : Icons.edit_note),
                      title: Text(signed
                          ? 'Ditandatangani kedua pihak'
                          : 'Draft menunggu tanda tangan'),
                      subtitle: Text(
                          'Tanggal: ${_bastDate.format(DateTime.parse(doc['letter_date'].toString()))}'))),
              _detailSection('Unit dan para pihak', [
                doc['unit_name'],
                'Pemberi: ${doc['giver_name']} · ${doc['giver_unit']}',
                'Penerima: ${doc['recipient_name']} · ${doc['recipient_unit']}'
              ]),
              _detailSection(
                  'Daftar barang',
                  items
                      .map((item) =>
                          '${item['item_name']} · ${item['hostname'] ?? ''} · SN ${item['serial_number'] ?? ''}')
                      .toList()),
              _detailSection(
                  'Quality check',
                  checks
                      .map((row) => '${row['name']}: ${row['result']}')
                      .toList()),
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text('Syarat dan ketentuan:\n$termsPreview'))),
              if (!signed) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                    onPressed: busy ? null : _edit,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit draft')),
                FilledButton.icon(
                    onPressed: busy ? null : () => _sign(doc),
                    icon: const Icon(Icons.draw_outlined),
                    label: Text(busy
                        ? 'Memproses…'
                        : 'Tanda tangan pemberi & penerima')),
              ] else ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                    onPressed: busy ? null : () => _export(doc),
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.picture_as_pdf_outlined),
                    label: Text(busy ? 'Menyiapkan PDF…' : 'Ekspor PDF')),
                const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                        'BAST yang sudah ditandatangani tidak dapat diedit. Jika ada kesalahan, hapus dengan activation code lalu buat BAST baru.')),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: busy ? null : () => _delete(doc),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Hapus BAST dengan activation code'),
              ),
            ]);
          },
        ),
      );

  Widget _detailSection(String title, List<String> lines) => Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...lines.map((line) => Padding(
                padding: const EdgeInsets.only(bottom: 4), child: Text(line)))
          ])));
}

class BastPdfExporter {
  static Future<Uint8List> generate(Map<String, dynamic> doc,
      Uint8List? giverSignature, Uint8List? recipientSignature) async {
    final regular =
        pw.Font.ttf(await rootBundle.load('assets/bast/fonts/arial.ttf'));
    final bold =
        pw.Font.ttf(await rootBundle.load('assets/bast/fonts/arialbd.ttf'));
    final header = pw.MemoryImage(
        (await rootBundle.load('assets/bast/header.png')).buffer.asUint8List());
    final footer = pw.MemoryImage(
        (await rootBundle.load('assets/bast/footer.jpg')).buffer.asUint8List());
    final giverImage =
        giverSignature == null ? null : pw.MemoryImage(giverSignature);
    final recipientImage =
        recipientSignature == null ? null : pw.MemoryImage(recipientSignature);
    final date = DateTime.parse(doc['letter_date'].toString());
    final items = (doc['items'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final checks = (doc['quality_checks'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final pdf =
        pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold));
    final margin = const pw.EdgeInsets.fromLTRB(48, 44, 46, 74);
    final border = pw.TableBorder.all(color: PdfColors.black, width: .55);
    pw.Widget sectionTitle(String value) => pw.Center(
        child: pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 13),
            child: pw.Text(value,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                    fontSize: 12, fontWeight: pw.FontWeight.bold))));
    pw.Widget cell(String value,
            {bool boldText = false,
            double size = 8.5,
            pw.Alignment alignment = pw.Alignment.centerLeft}) =>
        pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            alignment: alignment,
            child: pw.Text(value,
                style: pw.TextStyle(
                    fontSize: size,
                    fontWeight:
                        boldText ? pw.FontWeight.bold : pw.FontWeight.normal),
                textAlign: alignment == pw.Alignment.center
                    ? pw.TextAlign.center
                    : pw.TextAlign.left));
    final parsedMarkdown =
        _pdfMarkdown((doc['terms_markdown'] as String?) ?? '');
    final reportDate = DateFormat('dd-MM-yyyy').format(date);
    final wordDate =
        'Pada hari ${_cap(DateFormat('EEEE', 'id_ID').format(date))} tanggal ${_cap(_idNumber(date.day))} bulan ${_cap(DateFormat('MMMM', 'id_ID').format(date))} tahun ${_cap(_idNumber(date.year))} ($reportDate), kami yang bertanda tangan di bawah ini:';

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: margin,
      maxPages: 80,
      header: (context) => context.pageNumber == 1
          ? pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Image(header, height: 56, fit: pw.BoxFit.contain))
          : pw.SizedBox(height: 0),
      footer: (context) =>
          pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
        pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Center(
                child: pw.Text('${context.pageNumber}',
                    style: const pw.TextStyle(fontSize: 8)))),
        pw.Image(footer, height: 43, fit: pw.BoxFit.contain),
      ]),
      build: (context) => [
        pw.Center(
            child: pw.Text('BERITA ACARA SERAH TERIMA BARANG',
                style: pw.TextStyle(
                    fontSize: 12, fontWeight: pw.FontWeight.bold))),
        pw.Center(
            child: pw.Padding(
                padding: const pw.EdgeInsets.only(top: 2, bottom: 14),
                child: pw.Text('No : ${doc['letter_number']}',
                    style: const pw.TextStyle(fontSize: 10)))),
        pw.Text(wordDate,
            style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 2)),
        pw.SizedBox(height: 12),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(
              width: 18,
              child: pw.Text('1.', style: const pw.TextStyle(fontSize: 9.5))),
          pw.Expanded(
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                pw.Text('Data Pemberi Barang',
                    style: const pw.TextStyle(fontSize: 9.5)),
                pw.Text('Nama                 : ${doc['giver_name']}',
                    style: const pw.TextStyle(fontSize: 9.5)),
                pw.Text('Divisi/Unit Kerja : ${doc['giver_unit']}',
                    style: const pw.TextStyle(fontSize: 9.5))
              ])),
        ]),
        pw.SizedBox(height: 10),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(
              width: 18,
              child: pw.Text('2.', style: const pw.TextStyle(fontSize: 9.5))),
          pw.Expanded(
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                pw.Text('Data Penerima Barang',
                    style: const pw.TextStyle(fontSize: 9.5)),
                pw.Text('Nama                 : ${doc['recipient_name']}',
                    style: const pw.TextStyle(fontSize: 9.5)),
                pw.Text('Divisi/Unit Kerja : ${doc['recipient_unit']}',
                    style: const pw.TextStyle(fontSize: 9.5))
              ])),
        ]),
        pw.SizedBox(height: 18),
        pw.Text('Telah menyerahkan barang dengan rincian sebagai berikut:',
            style: const pw.TextStyle(fontSize: 9.5)),
        pw.SizedBox(height: 8),
        pw.Table(border: border, columnWidths: {
          0: const pw.FixedColumnWidth(24),
          1: const pw.FlexColumnWidth(1.5),
          2: const pw.FlexColumnWidth(1.35),
          3: const pw.FlexColumnWidth(1.25),
          4: const pw.FlexColumnWidth(1.05),
          5: const pw.FlexColumnWidth(1.75)
        }, children: [
          pw.TableRow(
              children: [
            'No',
            'Item Barang',
            'Hostname',
            'Serial Number',
            'Kode Vendor',
            'Keterangan'
          ]
                  .map((text) => cell(text,
                      boldText: true, alignment: pw.Alignment.center))
                  .toList()),
          ...items.asMap().entries.map((entry) => pw.TableRow(children: [
                cell('${entry.key + 1}', alignment: pw.Alignment.center),
                cell(entry.value['item_name']?.toString() ?? ''),
                cell(_dash(entry.value['hostname'])),
                cell(_dash(entry.value['serial_number'])),
                cell(_dash(entry.value['vendor_code'])),
                cell(_dash(entry.value['note'])),
              ])),
        ]),
        pw.SizedBox(height: 16),
        pw.Text(
            'Demikian Berita Acara Serah Terima Barang ini dibuat oleh kedua belah pihak. Dengan menyetujui dokumen ini, kedua belah pihak menyetujui Syarat dan Ketentuan Serah Terima Barang yang terlampir.',
            style: const pw.TextStyle(fontSize: 9, lineSpacing: 2)),
        pw.NewPage(),
        sectionTitle('HASIL QUALITY CHECK'),
        pw.Table(border: border, columnWidths: {
          0: const pw.FixedColumnWidth(28),
          1: const pw.FlexColumnWidth(1.1),
          2: const pw.FlexColumnWidth(1.3),
          3: const pw.FlexColumnWidth(2.2)
        }, children: [
          pw.TableRow(
              children: ['No', 'Hal', 'Hasil Quality Check', 'Keterangan']
                  .map((text) => cell(text, alignment: pw.Alignment.center))
                  .toList()),
          ...checks.asMap().entries.map((entry) => pw.TableRow(children: [
                cell('${entry.key + 1}', alignment: pw.Alignment.center),
                cell(entry.value['name']?.toString() ?? ''),
                cell(entry.value['result']?.toString() ?? '',
                    alignment: pw.Alignment.center),
                cell(_dash(entry.value['note'])),
              ])),
        ]),
        pw.SizedBox(height: 12),
        pw.Text(
            '*Hasil pemeriksaan dan keterangan mengikuti kondisi barang saat serah terima.',
            style: const pw.TextStyle(fontSize: 8.5)),
        pw.NewPage(),
        sectionTitle('SYARAT DAN KETENTUAN SERAH TERIMA BARANG'),
        ...parsedMarkdown,
        pw.SizedBox(height: 16),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
              child: _pdfSignature('Yang Menerima',
                  doc['recipient_name']?.toString() ?? '', recipientImage)),
          pw.SizedBox(width: 20),
          pw.Expanded(
              child: _pdfSignature('Yang Menyerahkan',
                  doc['giver_name']?.toString() ?? '', giverImage)),
        ]),
      ],
    ));
    return pdf.save();
  }

  static pw.Widget _pdfSignature(
          String label, String name, pw.MemoryImage? image) =>
      pw.Column(children: [
        pw.Text(label, style: const pw.TextStyle(fontSize: 9.5)),
        pw.SizedBox(height: 5),
        if (image != null)
          pw.Image(image, height: 45, fit: pw.BoxFit.contain)
        else
          pw.SizedBox(height: 45),
        pw.SizedBox(height: 5),
        pw.Text('( ${name.toUpperCase()} )',
            textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 8.5)),
      ]);

  static List<pw.Widget> _pdfMarkdown(String value) {
    final widgets = <pw.Widget>[];
    for (final raw in value.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) {
        widgets.add(pw.SizedBox(height: 4));
        continue;
      }
      final heading = RegExp(r'^#{1,3}\s+(.+)$').firstMatch(line);
      if (heading != null) {
        widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4, bottom: 2),
            child: pw.Text(heading.group(1)!,
                style: pw.TextStyle(
                    fontSize: 9.5, fontWeight: pw.FontWeight.bold))));
      } else if (line.startsWith('- ') || line.startsWith('* ')) {
        widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(left: 12, bottom: 2),
            child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('•  ', style: const pw.TextStyle(fontSize: 9)),
                  pw.Expanded(
                      child: pw.Text(line.substring(2),
                          style: const pw.TextStyle(
                              fontSize: 9, lineSpacing: 1.5)))
                ])));
      } else {
        widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 2),
            child: pw.Text(line.replaceAll(RegExp(r'\*\*|__|`'), ''),
                style: const pw.TextStyle(fontSize: 9, lineSpacing: 1.5))));
      }
    }
    return widgets;
  }
}

String _dash(Object? value) => value == null || value.toString().trim().isEmpty
    ? '-'
    : value.toString().trim();
String _cap(String value) =>
    value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

String _idNumber(int n) {
  const words = [
    '',
    'satu',
    'dua',
    'tiga',
    'empat',
    'lima',
    'enam',
    'tujuh',
    'delapan',
    'sembilan',
    'sepuluh',
    'sebelas'
  ];
  if (n < 0) return 'minus ${_idNumber(-n)}';
  if (n < 12) return words[n];
  if (n < 20) return '${_idNumber(n - 10)} belas';
  if (n < 100)
    return '${_idNumber(n ~/ 10)} puluh${n % 10 == 0 ? '' : ' ${_idNumber(n % 10)}'}';
  if (n < 200) return 'seratus${n == 100 ? '' : ' ${_idNumber(n - 100)}'}';
  if (n < 1000)
    return '${_idNumber(n ~/ 100)} ratus${n % 100 == 0 ? '' : ' ${_idNumber(n % 100)}'}';
  if (n < 2000) return 'seribu${n == 1000 ? '' : ' ${_idNumber(n - 1000)}'}';
  if (n < 1000000)
    return '${_idNumber(n ~/ 1000)} ribu${n % 1000 == 0 ? '' : ' ${_idNumber(n % 1000)}'}';
  return n.toString();
}
