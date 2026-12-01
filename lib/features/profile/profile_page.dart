import 'package:flutter/material.dart';
import '../../core/theme/theme_settings.dart';
import '../../core/services/supabase_service.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Future<Map<String, dynamic>>? readinessFuture;

  void _checkReadiness() {
    setState(() => readinessFuture = TrackerService().readiness());
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xff284289), Color(0xff427fbf)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: const Row(children: [
            CircleAvatar(
              radius: 29,
              backgroundColor: Color(0x33ffffff),
              child: Icon(Icons.devices_rounded, color: Colors.white, size: 28),
            ),
            SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('DOCUBASE · PIDC',
                      style: TextStyle(
                          color: Color(0xffdce9fa),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1)),
                  SizedBox(height: 5),
                  Text('Perangkat Finance',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700)),
                  SizedBox(height: 3),
                  Text('Mode langsung · tanpa akun',
                      style: TextStyle(color: Color(0xffedf4ff))),
                ],
              ),
            ),
          ]),
        ),
        const SizedBox(height: 22),
        Text('Cara kerja',
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: colors.onSurface)),
        const SizedBox(height: 10),
        Card(
            child: Column(children: [
          _info(context, Icons.edit_document, 'Catat dokumen',
              'Isi informasi dan nama PIC Finance.'),
          const Divider(height: 1, indent: 58, endIndent: 16),
          _info(context, Icons.draw_rounded, 'Tanda tangan langsung',
              'Serahkan perangkat kepada PIC untuk menandatangani.'),
          const Divider(height: 1, indent: 58, endIndent: 16),
          _info(context, Icons.cloud_done_outlined, 'Tersimpan di Supabase',
              'Dokumen tersimpan bersama tanda tangan agar divisi dapat melihat persetujuan.'),
          const Divider(height: 1, indent: 58, endIndent: 16),
          FutureBuilder<String>(
            future: TrackerService().deviceLabel(),
            builder: (context, snapshot) => _info(
              context,
              Icons.phone_android_rounded,
              'Model perangkat',
              snapshot.data ?? 'Memuat informasi perangkat…',
            ),
          ),
          _info(context, Icons.fingerprint_rounded, 'ID teknis perangkat',
              AuthGate.currentUser?.id ?? 'Belum tersambung'),
        ])),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(
            child: Text('Kesiapan sistem',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface)),
          ),
          TextButton.icon(
            onPressed: _checkReadiness,
            icon: const Icon(Icons.health_and_safety_outlined),
            label: const Text('Periksa'),
          ),
        ]),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: readinessFuture == null
                ? Text(
                    'Periksa koneksi, aktivasi perangkat, dan migrasi bundle sebelum digunakan.',
                    style: TextStyle(color: colors.onSurfaceVariant))
                : FutureBuilder<Map<String, dynamic>>(
                    future: readinessFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const LinearProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Text(
                          'Pemeriksaan belum tersedia. Jalankan migrasi supabase/migrations/202611120001_readiness_check.sql.\n${snapshot.error}',
                          style: TextStyle(color: colors.error),
                        );
                      }
                      final result = snapshot.data ?? {};
                      final checks = <(String, String)>[
                        ('Koneksi Supabase', 'database_connected'),
                        ('Perangkat teraktivasi', 'device_registered'),
                        ('Skema bundle', 'bundle_schema'),
                        ('Tanda tangan bundle', 'bundle_signing'),
                        ('Hapus bundle', 'bundle_deletion'),
                        ('Skema BAST', 'bast_documents'),
                        ('Penghapusan BAST', 'bast_delete'),
                        (
                          'BAST signed tidak dapat diedit',
                          'bast_signed_immutable'
                        ),
                        ('Penyimpanan lampiran', 'document_storage'),
                        ('Penyimpanan tanda tangan', 'signature_storage'),
                      ];
                      final allReady =
                          checks.every((check) => result[check.$2] == true);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              allReady
                                  ? 'Semua komponen siap.'
                                  : 'Ada komponen yang perlu disiapkan.',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: allReady
                                      ? colors.primary
                                      : colors.error)),
                          const SizedBox(height: 8),
                          ...checks.map((check) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: Row(children: [
                                  Icon(
                                    result[check.$2] == true
                                        ? Icons.check_circle_outline
                                        : Icons.error_outline,
                                    size: 18,
                                    color: result[check.$2] == true
                                        ? colors.primary
                                        : colors.error,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(check.$1)),
                                  Text(
                                      result[check.$2] == true
                                          ? 'Siap'
                                          : 'Perlu dicek',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: result[check.$2] == true
                                              ? colors.primary
                                              : colors.error)),
                                ]),
                              )),
                          if (result['bundle_schema'] != true ||
                              result['bundle_signing'] != true)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                'Jalankan migrasi 202611100001_document_bundles.sql di SQL Editor.',
                                style: TextStyle(
                                    color: colors.error, fontSize: 12),
                              ),
                            ),
                          if (result['bundle_deletion'] != true)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Jalankan migrasi 202611100002_bundle_delete.sql di SQL Editor.',
                                style: TextStyle(
                                    color: colors.error, fontSize: 12),
                              ),
                            ),
                          if (result['bast_documents'] != true)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Jalankan migration 202611300001_bast_documents.sql untuk mengaktifkan menu BAST.',
                                style: TextStyle(
                                    color: colors.error, fontSize: 12),
                              ),
                            ),
                          if (result['bast_delete'] != true)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Jalankan migration 202612010001_bast_revision_delete.sql untuk mengaktifkan revisi dan penghapusan BAST.',
                                style: TextStyle(
                                    color: colors.error, fontSize: 12),
                              ),
                            ),
                          if (result['bast_signed_immutable'] != true)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Jalankan migration 202612010002_bast_signed_readonly.sql agar BAST bertanda tangan terkunci dari edit.',
                                style: TextStyle(
                                    color: colors.error, fontSize: 12),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 22),
        Text('Tampilan aplikasi',
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: colors.onSurface)),
        const SizedBox(height: 5),
        Text('Pilih mode terang, gelap, atau ikuti pengaturan perangkat.',
            style: TextStyle(color: colors.onSurfaceVariant)),
        const SizedBox(height: 11),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: AnimatedBuilder(
              animation: ThemeSettings.instance,
              builder: (context, _) => SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.settings_suggest_outlined),
                        label: Text('Sistem')),
                    ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_outlined),
                        label: Text('Terang')),
                    ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_outlined),
                        label: Text('Gelap')),
                  ],
                  selected: {ThemeSettings.instance.mode},
                  onSelectionChanged: (selection) =>
                      ThemeSettings.instance.setMode(selection.first),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Text('Docubase  ·  Portal PIDC',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
        ),
      ],
    );
  }

  Widget _info(
      BuildContext context, IconData icon, String title, String detail) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(children: [
        Icon(icon, color: colors.primary),
        const SizedBox(width: 14),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontWeight: FontWeight.w600, color: colors.onSurface)),
          const SizedBox(height: 3),
          Text(detail,
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
        ])),
      ]),
    );
  }
}
