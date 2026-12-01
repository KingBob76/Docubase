import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:device_info_plus/device_info_plus.dart';

class AuthGate {
  static bool get isConfigured =>
      const String.fromEnvironment('SUPABASE_URL').isNotEmpty &&
      const String.fromEnvironment('SUPABASE_ANON_KEY').isNotEmpty;
  static User? get currentUser =>
      isConfigured ? Supabase.instance.client.auth.currentUser : null;
  static SupabaseClient get client => Supabase.instance.client;
}

class DeviceAccess {
  static Future<String> deviceLabel() async {
    final plugin = DeviceInfoPlugin();
    try {
      if (kIsWeb) return 'Docubase · Web browser';
      if (defaultTargetPlatform == TargetPlatform.android) {
        final info = await plugin.androidInfo;
        return 'Docubase · ${info.manufacturer} ${info.model}'.trim();
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final info = await plugin.iosInfo;
        return 'Docubase · ${info.name} (${info.model})';
      }
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final info = await plugin.windowsInfo;
        return 'Docubase · ${info.computerName}';
      }
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        final info = await plugin.macOsInfo;
        return 'Docubase · ${info.computerName}';
      }
    } catch (_) {}
    return 'Docubase · perangkat';
  }

  static Future<bool> initialize() async {
    if (!AuthGate.isConfigured) return false;
    if (AuthGate.client.auth.currentSession == null) {
      await AuthGate.client.auth.signInAnonymously();
    }
    final result = await AuthGate.client.rpc('is_registered_docubase_device');
    if (result == true) {
      await AuthGate.client.rpc('update_docubase_device_label', params: {
        'p_device_label': await deviceLabel(),
      });
    }
    return result == true;
  }

  static Future<void> enroll(String code) async {
    await AuthGate.client.rpc('enroll_docubase_device', params: {
      'p_code': code.trim(),
      'p_device_label': await deviceLabel(),
    });
  }

  /// A device session can outlive its anonymous auth user if someone removes
  /// that user in the Supabase dashboard. Drop the local JWT and create a new
  /// anonymous identity so the activation code can be used on this device.
  static Future<void> renewAnonymousSession() async {
    await AuthGate.client.auth.signOut(scope: SignOutScope.local);
    await AuthGate.client.auth.signInAnonymously();
  }
}

class TrackerService {
  SupabaseClient get db => AuthGate.client;

  Future<Map<String, dynamic>> profile() async => await db
      .from('profiles')
      .select()
      .eq('id', db.auth.currentUser!.id)
      .single();

  Future<List<Map<String, dynamic>>> documents({String? status}) async {
    var query = db
        .from('documents')
        .select('*, profiles!documents_pic_id_fkey(full_name, department)');
    if (status != null) query = query.eq('status', status);
    return List<Map<String, dynamic>>.from(
        await query.order('created_at', ascending: false));
  }

  Future<
      List<
          Map<String,
              dynamic>>> recentDocuments({int limit = 20}) async => List<
      Map<String,
          dynamic>>.from(await db
      .from('documents')
      .select(
          'document_number, document_type, document_name, total_amount, pic_name, notes, submitted_date')
      .order('created_at', ascending: false)
      .limit(limit));

  Future<Map<String, dynamic>> readiness() async => Map<String, dynamic>.from(
      await db.rpc('docubase_readiness_check') as Map);

  Future<List<Map<String, dynamic>>> bastDocuments() async =>
      List<Map<String, dynamic>>.from(await db
          .from('docubase_bast_documents')
          .select()
          .order('created_at', ascending: false));

  Future<Map<String, dynamic>> bastDocument(String id) async =>
      Map<String, dynamic>.from(await db
          .from('docubase_bast_documents')
          .select()
          .eq('id', id)
          .single());

  Future<Map<String, dynamic>> createBastDocument(
          Map<String, dynamic> payload) async =>
      Map<String, dynamic>.from(
          await db.rpc('create_docubase_bast_document', params: {
        'p_payload': payload,
      }) as Map);

  Future<void> updateBastDocument(
      String id, Map<String, dynamic> payload) async {
    await db.rpc('update_docubase_bast_document', params: {
      'p_id': id,
      'p_payload': payload,
    });
  }

  Future<void> signBastDocument(
      String id, String giverPath, String recipientPath) async {
    await db.rpc('sign_docubase_bast_document', params: {
      'p_id': id,
      'p_giver_signature_path': giverPath,
      'p_recipient_signature_path': recipientPath,
    });
  }

  Future<void> deleteBastWithCode(String code, String id) async {
    final prepared = await db.rpc('prepare_docubase_bast_delete', params: {
      'p_code': code.trim(),
      'p_id': id,
    });
    final authorization = Map<String, dynamic>.from(prepared as Map);
    final batchId = authorization['batch_id'].toString();
    final signatures =
        List<String>.from(authorization['signature_paths'] ?? const []);
    if (signatures.isNotEmpty) {
      await db.storage.from('signatures').remove(signatures.toSet().toList());
    }
    await db.rpc('finalize_docubase_bast_delete', params: {
      'p_batch_id': batchId,
    });
  }

  Future<void> createBundle(
    String bundleId,
    String bundleName,
    List<Map<String, dynamic>> items,
  ) async {
    final userId = db.auth.currentUser!.id;
    await db.from('documents').insert(items
        .map((item) => {
              ...item,
              'bundle_id': bundleId,
              'bundle_name': bundleName,
              'status': 'draft',
              'created_by': userId,
            })
        .toList());
  }

  Future<void> signBundle(
    String bundleId,
    String picName,
    Uint8List png,
  ) async {
    final path = await upload(
      'signatures',
      'bundle-$bundleId-${DateTime.now().millisecondsSinceEpoch}.png',
      png,
      'image/png',
    );
    await db.rpc('sign_docubase_bundle_direct', params: {
      'p_bundle_id': bundleId,
      'p_pic_name': picName,
      'p_signature_path': path,
    });
  }

  Future<void> requestBundleRevision(String bundleId, String reason) async {
    await db.rpc('request_docubase_bundle_revision', params: {
      'p_bundle_id': bundleId,
      'p_reason': reason,
    });
  }

  Future<List<Map<String, dynamic>>> bundleDocuments(String bundleId) async =>
      List<Map<String, dynamic>>.from(await db
          .from('documents')
          .select('*, profiles!documents_pic_id_fkey(full_name, department)')
          .eq('bundle_id', bundleId)
          .order('created_at'));

  Future<Map<String, dynamic>> document(String id) async => await db
      .from('documents')
      .select('*, profiles!documents_pic_id_fkey(full_name, department)')
      .eq('id', id)
      .single();

  /// Suggestions are ranked by frequency of use in approved documents.
  Future<List<Map<String, dynamic>>> pics() async {
    final rows = List<Map<String, dynamic>>.from(await db
        .from('documents')
        .select('pic_name')
        .eq('status', 'signed')
        .not('pic_name', 'is', null));
    final count = <String, int>{};
    for (final row in rows) {
      final name = row['pic_name']?.toString().trim() ?? '';
      if (name.isNotEmpty) count[name] = (count[name] ?? 0) + 1;
    }
    final names = count.keys.toList()
      ..sort((a, b) => count[b]!.compareTo(count[a]!));
    return names
        .map((name) =>
            <String, dynamic>{'full_name': name, 'usage': count[name]})
        .toList();
  }

  Future<List<Map<String, dynamic>>> history(String id) async =>
      List<Map<String, dynamic>>.from(await db
          .from('document_history')
          .select()
          .eq('document_id', id)
          .order('created_at'));

  Future<String> upload(
    String bucket,
    String path,
    Uint8List bytes,
    String contentType,
  ) async {
    final fullPath = '${db.auth.currentUser!.id}/$path';
    await db.storage.from(bucket).uploadBinary(fullPath, bytes,
        fileOptions: FileOptions(contentType: contentType, upsert: true));
    return fullPath;
  }

  Future<Uint8List?> asset(String? path) async {
    if (path == null) return null;
    return db.storage.from('documents').download(path);
  }

  Future<Uint8List?> signatureAsset(String? path) async {
    if (path == null) return null;
    return db.storage.from('signatures').download(path);
  }

  Future<void> createDocument(
    Map<String, dynamic> data, {
    required bool requestSignature,
    Uint8List? signature,
  }) async {
    final result = await db
        .from('documents')
        .insert(
            {...data, 'status': 'draft', 'created_by': db.auth.currentUser!.id})
        .select('id')
        .single();
    if (requestSignature && signature != null) {
      await sign(
          result['id'].toString(), data['pic_name'].toString(), signature);
    }
  }

  Future<void> updateDocument(
    String id,
    Map<String, dynamic> data, {
    required bool requestSignature,
    Uint8List? signature,
  }) async {
    await db.from('documents').update(data).eq('id', id);
    if (requestSignature && signature != null) {
      await sign(id, data['pic_name'].toString(), signature);
    }
  }

  Future<void> sign(String documentId, String picName, Uint8List png) async {
    final path = await upload(
      'signatures',
      '$documentId-${DateTime.now().millisecondsSinceEpoch}.png',
      png,
      'image/png',
    );
    await db.rpc('sign_document_direct', params: {
      'p_document_id': documentId,
      'p_pic_name': picName,
      'p_signature_path': path,
    });
  }

  Future<Uint8List?> signature(String id) async {
    final row = await db
        .from('signatures')
        .select('signature_url')
        .eq('document_id', id)
        .maybeSingle();
    if (row == null) return null;
    return db.storage.from('signatures').download(row['signature_url']);
  }

  Future<void> requestRevision(String documentId, String reason) async {
    await db.rpc('request_document_revision', params: {
      'p_document_id': documentId,
      'p_reason': reason,
    });
  }

  Future<void> addApprovedAttachment(String documentId, String path) async {
    await db.rpc('add_docubase_approved_attachment', params: {
      'p_document_id': documentId,
      'p_file_path': path,
    });
  }

  Future<void> addDraftAttachment(String documentId, String path) async {
    final updated = await db
        .from('documents')
        .update({'file_url': path})
        .eq('id', documentId)
        .eq('status', 'draft')
        .isFilter('file_url', null)
        .select('id');
    if ((updated as List).isEmpty) {
      throw Exception('Dokumen bukan draft atau sudah memiliki lampiran.');
    }
  }

  Future<String> deviceLabel() async =>
      (await db.rpc('get_docubase_device_label') as String?) ??
      'Perangkat Docubase';

  /// Uses a separate one-time destructive-action code, removes Storage objects,
  /// then deletes the database rows and their cascaded history/signatures.
  Future<int> deleteDocumentsWithCode(String code, {String? documentId}) async {
    final prepared = await db.rpc('prepare_docubase_delete', params: {
      'p_code': code.trim(),
      'p_document_id': documentId,
    });
    final authorization = Map<String, dynamic>.from(prepared as Map);
    final batchId = authorization['batch_id'].toString();
    final files = List<String>.from(authorization['file_paths'] ?? const []);
    final signatures =
        List<String>.from(authorization['signature_paths'] ?? const []);

    if (files.isNotEmpty) {
      await db.storage.from('documents').remove(files.toSet().toList());
    }
    if (signatures.isNotEmpty) {
      await db.storage.from('signatures').remove(signatures.toSet().toList());
    }
    final result = await db.rpc('finalize_docubase_delete', params: {
      'p_batch_id': batchId,
    });
    return (result as num).toInt();
  }

  Future<int> deleteBundleWithCode(String code, String bundleId) async {
    final prepared = await db.rpc('prepare_docubase_bundle_delete', params: {
      'p_code': code.trim(),
      'p_bundle_id': bundleId,
    });
    final authorization = Map<String, dynamic>.from(prepared as Map);
    final batchId = authorization['batch_id'].toString();
    final files = List<String>.from(authorization['file_paths'] ?? const []);
    final signatures =
        List<String>.from(authorization['signature_paths'] ?? const []);

    if (files.isNotEmpty) {
      await db.storage.from('documents').remove(files.toSet().toList());
    }
    if (signatures.isNotEmpty) {
      await db.storage.from('signatures').remove(signatures.toSet().toList());
    }
    final result = await db.rpc('finalize_docubase_delete', params: {
      'p_batch_id': batchId,
    });
    return (result as num).toInt();
  }
}
