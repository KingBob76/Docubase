import 'package:flutter/material.dart';
import 'theme/theme_settings.dart';
import '../features/shell/app_shell.dart';
import 'services/supabase_service.dart';

class FinanceTrackerApp extends StatelessWidget {
  const FinanceTrackerApp({super.key});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: ThemeSettings.instance,
        builder: (context, _) => MaterialApp(
          title: 'Docubase',
          debugShowCheckedModeBanner: false,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          themeMode: ThemeSettings.instance.mode,
          home: const _DeviceGate(),
        ),
      );
}

class _DeviceGate extends StatefulWidget {
  const _DeviceGate();
  @override
  State<_DeviceGate> createState() => _DeviceGateState();
}

class _DeviceGateState extends State<_DeviceGate> {
  late Future<bool> access;
  @override
  void initState() {
    super.initState();
    access = DeviceAccess.initialize();
  }

  void retry() {
    setState(() {
      access = DeviceAccess.initialize();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: access,
        builder: (context, snapshot) {
          if (!AuthGate.isConfigured) {
            return const _DeviceSetupPage(
              onEnroll: _notConfigured,
              onRetry: _noop,
              canActivate: false,
              error:
                  'Supabase belum dikonfigurasi. Jalankan aplikasi dengan SUPABASE_URL dan SUPABASE_ANON_KEY.',
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          if (snapshot.data == true) return const AppShell();
          final errorText = snapshot.error?.toString() ?? '';
          return _DeviceSetupPage(
            error: snapshot.hasError ? _describeDeviceError(errorText) : null,
            onRetry: retry,
            onEnroll: (code) async {
              await DeviceAccess.enroll(code);
              if (mounted) retry();
            },
          );
        },
      );
}

class _DeviceSetupPage extends StatefulWidget {
  const _DeviceSetupPage(
      {required this.onEnroll,
      required this.onRetry,
      this.error,
      this.canActivate = true});
  final Future<void> Function(String) onEnroll;
  final VoidCallback onRetry;
  final String? error;
  final bool canActivate;
  @override
  State<_DeviceSetupPage> createState() => _DeviceSetupPageState();
}

class _DeviceSetupPageState extends State<_DeviceSetupPage> {
  final code = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _activateDevice() async {
    if (code.text.trim().isEmpty) {
      setState(() => error = 'Masukkan kode aktivasi perangkat.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onEnroll(code.text);
    } catch (exception) {
      if (_isDeletedDeviceSession(exception.toString())) {
        try {
          await DeviceAccess.renewAnonymousSession();
          if (mounted) {
            setState(() {
              code.clear();
              error = 'Sesi perangkat lama sudah dihapus dari Supabase. '
                  'Minta admin membuat kode aktivasi perangkat yang baru; '
                  'kode lama tidak digunakan ulang.';
            });
          }
        } catch (resetException) {
          if (mounted) {
            setState(() => error =
                'Sesi lama sudah tidak valid. Gagal membuat sesi perangkat baru. '
                    '${_describeDeviceError(resetException.toString())}');
          }
        }
      } else if (mounted) {
        setState(() => error = _describeDeviceError(exception.toString()));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.phonelink_lock_rounded,
                        size: 44, color: colors.primary),
                    const SizedBox(height: 14),
                    Text('Aktivasi perangkat',
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(
                      widget.error ??
                          'Masukkan kode aktivasi dari admin satu kali. Setelah itu, perangkat langsung membuka Docubase tanpa login.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: widget.error == null
                              ? colors.onSurfaceVariant
                              : colors.error,
                          height: 1.45),
                    ),
                    const SizedBox(height: 20),
                    if (widget.canActivate)
                      TextField(
                          controller: code,
                          obscureText: true,
                          decoration: const InputDecoration(
                              labelText: 'Kode aktivasi perangkat',
                              hintText: 'Tempel atau ketik kode dari admin')),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(error!, style: TextStyle(color: colors.error)),
                    ],
                    const SizedBox(height: 14),
                    if (widget.canActivate)
                      FilledButton(
                          onPressed: busy ? null : _activateDevice,
                          child: Text(
                              busy ? 'Mengaktifkan…' : 'Aktifkan perangkat')),
                    if (widget.error != null)
                      TextButton(
                          onPressed: busy ? null : widget.onRetry,
                          child: const Text('Coba sambungkan lagi')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _describeDeviceError(String details) {
  final error = details.toLowerCase();
  if (error.contains('anonymous_provider_disabled')) {
    return 'Anonymous Sign-Ins belum aktif. Admin perlu mengaktifkannya di Supabase → Authentication → Sign In / Providers → Anonymous Sign-Ins.';
  }
  if (error.contains('pgrst202') ||
      error.contains('42883') ||
      error.contains('could not find the function') ||
      error.contains('schema cache') ||
      (error.contains('function public.') &&
          error.contains('does not exist'))) {
    return 'Fungsi aktivasi belum tersedia di Supabase. Jalankan migrasi 202610290001_registered_device_direct_signing.sql di SQL Editor.';
  }
  if (error.contains('failed host lookup') ||
      error.contains('socketexception') ||
      error.contains('failed to fetch') ||
      error.contains('clientexception')) {
    return 'HP belum dapat mengakses server Supabase. Periksa koneksi internet, DNS/VPN, lalu coba lagi.';
  }
  if (error.contains('invalid or expired device code') ||
      error.contains('device code was not found') ||
      error.contains('invalid device code')) {
    return 'Kode aktivasi salah, kedaluwarsa, atau sudah dipakai. Minta admin membuat kode perangkat baru.';
  }
  final concise =
      details.length > 220 ? '${details.substring(0, 220)}…' : details;
  return 'Permintaan aktivasi ditolak Supabase. Detail teknis: $concise';
}

bool _isDeletedDeviceSession(String details) {
  final error = details.toLowerCase();
  return error.contains('23503') ||
      error.contains('docubase_devices_user_id_fkey') ||
      (error.contains('key (user_id)=') && error.contains('not present'));
}

Future<void> _notConfigured(String _) async {}
void _noop() {}

ThemeData _buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final canvas = dark ? const Color(0xff0b1322) : const Color(0xfff1f5fb);
  final surface = dark ? const Color(0xff121c31) : Colors.white;
  final outline = dark ? const Color(0xff33466f) : const Color(0xffdae3f0);
  final ink = dark ? const Color(0xffe6ecf7) : const Color(0xff14203a);
  final primary = dark ? const Color(0xff8ab4f8) : const Color(0xff284289);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
      surface: surface,
    ),
    scaffoldBackgroundColor: canvas,
    textTheme: ThemeData(brightness: brightness).textTheme.apply(
          bodyColor: ink,
          displayColor: ink,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? surface : const Color(0xff284289),
      foregroundColor: dark ? ink : Colors.white,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: dark ? const Color(0xff1a2b52) : const Color(0xffe3eaf7),
      height: 72,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
            fontSize: 12,
            color: states.contains(WidgetState.selected) ? primary : null,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
          )),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: primary,
      foregroundColor: dark ? const Color(0xff0b1322) : Colors.white,
      elevation: 3,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      labelStyle: TextStyle(
          color: dark ? const Color(0xffaab8d0) : const Color(0xff56647f)),
      hintStyle: TextStyle(
          color: dark ? const Color(0xff8c9ab5) : const Color(0xff75829a)),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: outline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: dark ? const Color(0xff315fc3) : primary,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: outline),
      ),
    ),
    dividerTheme: DividerThemeData(color: outline),
    dialogTheme: DialogThemeData(
        backgroundColor: surface, surfaceTintColor: Colors.transparent),
  );
}
