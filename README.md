# Docubase

Flutter app with two workflows: Docubase Finance document tracking and BAST asset handover. There is no login screen; the registered device is used for drafting and in-person signatures.

## Access and data

- Supabase Anonymous Auth silently creates a device session. The first use asks for a one-time device enrollment code; later launches go straight into Docubase.
- PostgreSQL stores documents, PIC names, approval status, signature metadata, and history. Private Supabase Storage holds attachments and signature PNGs.
- Bundles group multiple documents with separate numbers, types, names, and amounts. The PIC signs the complete bundle once; attachments remain attached to individual documents.
- BAST records asset handovers with a Jakarta-date daily letter counter, editable item and quality-check rows, editable Markdown terms, two signatures, and PDF export.
- Signed BAST documents are immutable. If a signed record is wrong, delete it with the existing one-time deletion code and create a new BAST.
- RLS keeps drafts/revision work private to the enrolled device. Enrolled devices can read approved (`signed`) records so the division can review them.
- The PIC name is typed on the device. Suggestions are ranked by frequency in approved documents.
- No service-role key is shipped in the app. Do not add broad `anon` read/write policies for Finance tables or storage.

## Supabase setup

1. In Supabase **Authentication → Providers → Anonymous Sign-ins**, enable anonymous sign-ins.
2. Run these SQL files in order in **SQL Editor**:
   - `supabase/migrations/202610280001_initial_schema.sql`
   - `supabase/migrations/202610280002_manual_pic_and_directory.sql`
   - `supabase/migrations/202610280003_fix_document_pic_rls.sql`
   - `supabase/migrations/202610280004_clear_revision_feedback.sql`
   - `supabase/migrations/202610290001_registered_device_direct_signing.sql`
   - `supabase/migrations/202610290002_activation_protected_delete.sql`
   - `supabase/migrations/202610300001_attachment_camera_device_model.sql`
   - `supabase/migrations/202611100001_document_bundles.sql`
   - `supabase/migrations/202611100002_bundle_delete.sql`
   - `supabase/migrations/202611120001_readiness_check.sql`
   - `supabase/migrations/202611300001_bast_documents.sql`
   - `supabase/migrations/202612010001_bast_revision_delete.sql`
   - `supabase/migrations/202612010002_bast_signed_readonly.sql`
3. Create a strong one-time activation code for the company device. Replace the sample string with the same long random value that will be entered once in Docubase, then run:

   Generate a random code in PowerShell (keep the printed value private):

   ```powershell
   $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
   $bytes = New-Object byte[] 32
   $rng.GetBytes($bytes)
   $code = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
   $code
   ```

   ```sql
   insert into public.docubase_enrollment_codes(code_hash, max_uses, expires_at)
   values (
     encode(digest('REPLACE_WITH_A_LONG_RANDOM_CODE', 'sha256'), 'hex'),
     1,
     now() + interval '24 hours'
   );
   ```

   Give that code only to the person activating the Finance device. It can be used once and expires after 24 hours. If the app is reinstalled, create a new code for its new device session. View enrolled device IDs with `select user_id, device_label, enrolled_at, active from public.docubase_devices;`, then disable an old device from SQL Editor with `update public.docubase_devices set active = false where user_id = 'DEVICE_USER_UUID';`.

4. Create a **separate** one-time code for each delete action. Never reuse the device enrollment code. Run the PowerShell generator above again to create a different code, then insert its hash into the dedicated table:

   ```sql
   insert into public.docubase_delete_codes(code_hash, max_uses, expires_at)
   values (
     encode(digest('REPLACE_WITH_A_DIFFERENT_RANDOM_CODE', 'sha256'), 'hex'),
     1,
     now() + interval '24 hours'
   );
   ```

   Each code authorizes one destructive operation: one document deletion or one delete-all operation. Create a fresh code for every later deletion. Delete all also requires typing `HAPUS SEMUA` in the app. The app removes associated attachments and signature files from Supabase Storage before deleting document records, signatures, and history.

5. Configure the app with the Supabase **Project URL** and **publishable key** (or legacy anon key). Never use the secret/service-role key in Flutter.

## Run in PowerShell

```powershell
cd "D:\PIDC\Docubase App"
flutter run -d chrome --web-port=3004 --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

For Android, connect a device with USB debugging enabled and run:

```powershell
flutter run -d android --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

On the first run, enter the one-time activation code. Supabase must be reachable to create and save documents. The theme preference is saved on the device.

## Flutter structure

```text
lib/core/                     Theme, device enrollment, Supabase service
lib/features/dashboard/       Finance overview and approved-value total
lib/features/documents/       Form, PIC suggestions, details, signature canvas
lib/features/profile/         Theme and device/data information
lib/features/shell/           Main navigation
supabase/migrations/          Database schema, RLS and direct-signing workflow
```

