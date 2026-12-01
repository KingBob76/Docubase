import 'package:flutter/material.dart';

import '../bast/bast_pages.dart';
import '../dashboard/dashboard_page.dart';
import '../documents/documents_page.dart';
import '../profile/profile_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int selected = 0;
  int selectedModule = 0;
  int documentsVersion = 0;
  int dashboardVersion = 0;
  int bastVersion = 0;

  @override
  Widget build(BuildContext context) {
    final pages = selectedModule == 0
        ? [
            DashboardPage(key: ValueKey(dashboardVersion)),
            DocumentsPage(key: ValueKey(documentsVersion)),
            const ProfilePage(),
          ]
        : [
            BastDashboardPage(
              key: ValueKey('bast-home-$bastVersion'),
              onOpenArchive: () => setState(() => selected = 1),
              onAdd: _addBast,
            ),
            BastDocumentsPage(key: ValueKey('bast-archive-$bastVersion')),
            const ProfilePage(),
          ];
    return Scaffold(
      appBar: AppBar(
        title: Text(selected == 2
            ? 'Profil'
            : selectedModule == 0
                ? 'Docubase'
                : 'BAST · Serah Terima'),
        actions: [
          PopupMenuButton<int>(
            tooltip: 'Pilih menu aplikasi',
            initialValue: selectedModule,
            onSelected: (value) => setState(() {
              selectedModule = value;
              selected = 0;
            }),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 0,
                child: ListTile(
                  leading: Icon(Icons.folder_outlined),
                  title: Text('Docubase'),
                  subtitle: Text('Dokumen Finance'),
                ),
              ),
              PopupMenuItem(
                value: 1,
                child: ListTile(
                  leading: Icon(Icons.devices_other_outlined),
                  title: Text('BAST · Serah Terima Aset'),
                  subtitle: Text('Berita acara dan quality check'),
                ),
              ),
            ],
            icon: const Icon(Icons.apps_rounded),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 16),
            child: Tooltip(
              message: 'Sinkronisasi Supabase',
              child: Icon(Icons.cloud_done_outlined, size: 20),
            ),
          ),
        ],
      ),
      body: SafeArea(child: pages[selected]),
      floatingActionButton: selected < 2 && selectedModule == 0
          ? FloatingActionButton.extended(
              onPressed: _chooseDocumentEntry,
              icon: const Icon(Icons.add),
              label: const Text('Tambah Dokumen'),
              extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
              extendedIconLabelSpacing: 8,
            )
          : selected < 2
              ? FloatingActionButton.extended(
                  onPressed: _addBast,
                  icon: const Icon(Icons.add),
                  label: const Text('Tambah BAST'),
                  extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
                )
              : null,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: (i) => setState(() => selected = i),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.dashboard_outlined),
                  label: selectedModule == 0 ? 'Beranda' : 'Ringkasan',
                ),
                NavigationDestination(
                  icon: Icon(selectedModule == 0
                      ? Icons.folder_outlined
                      : Icons.assignment_outlined),
                  label: selectedModule == 0 ? 'Dokumen' : 'Arsip BAST',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.person_outline),
                  label: 'Profil',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _chooseDocumentEntry() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Satu dokumen'),
            onTap: () => Navigator.pop(context, 'single'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_copy_outlined),
            title: const Text('Bundle beberapa dokumen'),
            subtitle: const Text(
                'Kelompokkan dokumen dan minta satu tanda tangan PIC.'),
            onTap: () => Navigator.pop(context, 'bundle'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => choice == 'bundle'
            ? const CreateBundlePage()
            : const CreateDocumentPage(),
      ),
    );
    if (created == true && mounted) {
      setState(() {
        documentsVersion++;
        dashboardVersion++;
      });
    }
  }

  Future<void> _addBast() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateBastPage()),
    );
    if (created == true && mounted) {
      setState(() {
        bastVersion++;
        selected = 1;
      });
    }
  }
}
