import 'package:flutter/material.dart';
import '../../core/services/supabase_service.dart';
import '../../core/utils/format.dart';
import '../documents/documents_page.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() {
    super.initState();
    future = TrackerService().documents();
  }

  Future<void> _refresh() async {
    final next = TrackerService().documents();
    setState(() {
      future = next;
    });
    await next;
  }

  void _onDocumentUpdated() {
    setState(() {
      future = TrackerService().documents();
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xff284289), Color(0xff427fbf)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x20284289),
                      blurRadius: 20,
                      offset: Offset(0, 8)),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('PORTAL PIDC  ·  FINANCE',
                            style: TextStyle(
                                color: Color(0xffdce9fa),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1)),
                        const SizedBox(height: 9),
                        Text('Dokumen tertata,\nproses lebih mudah.',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2)),
                        const SizedBox(height: 7),
                        const Text(
                            'Pantau pengajuan dan persetujuan Finance di satu tempat.',
                            style:
                                TextStyle(color: Colors.white, height: 1.35)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  const SizedBox(width: 12),
                  Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(16)),
                      child: const Icon(Icons.account_balance_wallet_outlined,
                          color: Colors.white, size: 28)),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Ringkasan Dokumen',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text('Pantau dokumen dan persetujuan Finance Anda.'),
            const SizedBox(height: 22),
            FutureBuilder(
              future: future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                if (snap.hasError) return _error(snap.error.toString());
                final docs = snap.data ?? [];
                final waiting =
                    docs.where((d) => d['status'] == 'draft').length;
                final signed =
                    docs.where((d) => d['status'] == 'signed').length;
                final revision =
                    docs.where((d) => d['status'] == 'need_revision').length;
                final total = docs
                    .where((document) => document['status'] == 'signed')
                    .fold<num>(
                      0,
                      (a, d) => a + ((d['total_amount'] as num?) ?? 0),
                    );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 760 ? 4 : 2;
                      return GridView.count(
                        crossAxisCount: columns,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        childAspectRatio: columns == 2 ? 1.6 : 2.0,
                        children: [
                          _stat(
                              'Total dokumen',
                              '${docs.length}',
                              Icons.description_outlined,
                              const Color(0xff284289)),
                          _stat(
                              'Menunggu tanda tangan',
                              '$waiting',
                              Icons.pending_actions_rounded,
                              const Color(0xff8a5a0b)),
                          _stat('Disetujui', '$signed', Icons.verified_rounded,
                              const Color(0xff2f6b28)),
                          _stat('Perlu revisi', '$revision',
                              Icons.edit_note_rounded, const Color(0xffb03a26)),
                        ],
                      );
                    }),
                    const SizedBox(height: 12),
                    _totalValueCard(total),
                    const SizedBox(height: 24),
                    _workflowCard(waiting, revision),
                    const SizedBox(height: 24),
                    Text(
                      'Dokumen Terbaru',
                      style: Theme.of(
                        context,
                      )
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    if (docs.isEmpty) const _Empty(),
                    ...docs.take(5).map((d) => DocumentCard(
                        document: d, onUpdated: _onDocumentUpdated)),
                  ],
                );
              },
            ),
          ],
        ),
      );

  Widget _stat(String title, String value, IconData icon, Color color) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: color, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value,
                        style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSurface),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 3),
                    Text(title,
                        style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _totalValueCard(num total) => Builder(builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(children: [
            Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(14)),
                child: Icon(Icons.account_balance_wallet_outlined,
                    color: colors.primary)),
            const SizedBox(width: 13),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('Total nilai disetujui',
                      style: TextStyle(
                          color: colors.onSurfaceVariant, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(rupiah.format(total),
                      style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 20,
                          fontWeight: FontWeight.w700)),
                ])),
          ]),
        );
      });

  Widget _workflowCard(int waiting, int revision) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Alur dokumen',
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                    color: Theme.of(context).colorScheme.onSurface)),
            const SizedBox(height: 14),
            Row(children: [
              _step(Icons.edit_document, 'Buat', true),
              _stepConnector(),
              _step(Icons.fact_check_outlined, 'Tinjau PIC',
                  waiting > 0 || revision > 0),
              _stepConnector(),
              _step(Icons.verified_outlined, 'Selesai', false),
            ]),
            if (revision > 0) ...[
              const SizedBox(height: 12),
              Text(
                  'Ada dokumen yang perlu dilengkapi sesuai alasan revisi dari PIC.',
                  style: TextStyle(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xffffd166)
                          : const Color(0xff8a5a0b),
                      height: 1.35)),
            ],
          ]),
        ),
      );

  Widget _step(IconData icon, String label, bool active) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
                color: active
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12)),
            child: Icon(icon,
                size: 18,
                color: active
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 6),
        Text(label,
            style: TextStyle(
                fontSize: 11,
                color: active
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
      ]);

  Widget _stepConnector() => Expanded(
      child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Divider(
              color: Theme.of(context).colorScheme.outlineVariant,
              thickness: 1.2)));
  Widget _error(String error) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Data perangkat belum dapat dimuat. Coba muat ulang.\n$error',
          ),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Center(
            child: Column(
              children: [
                const Icon(
                  Icons.inbox_outlined,
                  size: 40,
                  color: Color(0xff98a2b3),
                ),
                const SizedBox(height: 8),
                Text(
                  'Belum ada dokumen',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text('Tambahkan dokumen untuk mulai melacak.'),
              ],
            ),
          ),
        ),
      );
}
