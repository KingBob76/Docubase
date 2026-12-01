-- Read-only diagnostics for the in-app Supabase readiness panel.
create or replace function public.docubase_readiness_check()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'database_connected', true,
    'device_registered', public.is_registered_docubase_device(),
    'bundle_schema', exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'documents'
        and column_name = 'bundle_id'
    ) and exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'documents'
        and column_name = 'bundle_name'
    ),
    'bundle_signing', to_regprocedure(
      'public.sign_docubase_bundle_direct(text,text,text)'
    ) is not null,
    'bundle_deletion', to_regprocedure(
      'public.prepare_docubase_bundle_delete(text,text)'
    ) is not null,
    'bast_documents', to_regclass('public.docubase_bast_documents') is not null,
    'document_storage', exists (
      select 1 from storage.buckets where id = 'documents'
    ),
    'signature_storage', exists (
      select 1 from storage.buckets where id = 'signatures'
    )
  );
$$;
revoke all on function public.docubase_readiness_check() from public, anon;
grant execute on function public.docubase_readiness_check() to authenticated;
notify pgrst, 'reload schema';
