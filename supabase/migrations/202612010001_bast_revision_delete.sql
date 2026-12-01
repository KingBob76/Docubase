-- Add draft editing, signed-record revision, and activation-code deletion for BAST.
-- This migration is additive; existing BAST rows and Docubase data are preserved.
create table if not exists public.docubase_bast_delete_batches (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  bast_document_id uuid not null,
  signature_paths jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '5 minutes'
);

create table if not exists public.docubase_bast_revision_history (
  id uuid primary key default gen_random_uuid(),
  bast_document_id uuid not null references public.docubase_bast_documents(id) on delete cascade,
  snapshot jsonb not null,
  changed_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists docubase_bast_revision_doc_idx
  on public.docubase_bast_revision_history(bast_document_id, created_at desc);

alter table public.docubase_bast_delete_batches enable row level security;
alter table public.docubase_bast_revision_history enable row level security;
revoke all on public.docubase_bast_delete_batches from public, anon, authenticated;
revoke all on public.docubase_bast_revision_history from public, anon, authenticated;
grant select on public.docubase_bast_delete_batches to authenticated;
grant select on public.docubase_bast_revision_history to authenticated;

drop policy if exists "BAST delete batch owner read" on public.docubase_bast_delete_batches;
create policy "BAST delete batch owner read"
on public.docubase_bast_delete_batches for select to authenticated
using (user_id = auth.uid() and expires_at > now());

drop policy if exists "BAST revision history owner read" on public.docubase_bast_revision_history;
create policy "BAST revision history owner read"
on public.docubase_bast_revision_history for select to authenticated
using (exists (
  select 1 from public.docubase_bast_documents d
  where d.id = bast_document_id and d.created_by = auth.uid()
));

create or replace function public.reopen_docubase_bast_for_revision(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_doc public.docubase_bast_documents%rowtype;
begin
  if auth.uid() is null or not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  select * into v_doc
  from public.docubase_bast_documents
  where id = p_id
  for update;
  if not found or v_doc.created_by <> auth.uid() or v_doc.status <> 'signed' then
    raise exception 'Only this device owner can reopen a signed BAST';
  end if;
  insert into public.docubase_bast_revision_history(
    bast_document_id, snapshot, changed_by
  ) values (
    p_id,
    jsonb_build_object(
      'letter_number', v_doc.letter_number,
      'letter_date', v_doc.letter_date,
      'unit_name', v_doc.unit_name,
      'giver_name', v_doc.giver_name,
      'giver_unit', v_doc.giver_unit,
      'recipient_name', v_doc.recipient_name,
      'recipient_unit', v_doc.recipient_unit,
      'items', v_doc.items,
      'quality_checks', v_doc.quality_checks,
      'terms_markdown', v_doc.terms_markdown,
      'signature_paths', jsonb_strip_nulls(jsonb_build_array(
        v_doc.giver_signature_path, v_doc.recipient_signature_path
      )),
      'signed_at', v_doc.signed_at
    ),
    auth.uid()
  );
  update public.docubase_bast_documents
    set status = 'draft',
        giver_signature_path = null,
        recipient_signature_path = null,
        signed_at = null,
        updated_at = now()
    where id = p_id;
  return jsonb_build_object(
    'signature_paths', jsonb_strip_nulls(jsonb_build_array(
      v_doc.giver_signature_path, v_doc.recipient_signature_path
    ))
  );
end;
$$;

create or replace function public.prepare_docubase_bast_delete(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_doc public.docubase_bast_documents%rowtype;
  v_batch uuid;
  v_paths jsonb;
begin
  if auth.uid() is null or not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  update public.docubase_delete_codes
    set uses = uses + 1
    where code_hash = encode(digest(trim(p_code), 'sha256'), 'hex')
      and uses < max_uses and expires_at > now();
  if not found then
    raise exception 'Invalid, expired, or already used deletion code';
  end if;
  select * into v_doc
    from public.docubase_bast_documents
    where id = p_id
    for update;
  if not found then raise exception 'BAST not found on this device'; end if;

  select coalesce(jsonb_agg(distinct paths.path), '[]'::jsonb)
    into v_paths
    from (
      select v_doc.giver_signature_path as path
      union all select v_doc.recipient_signature_path
      union all
      select jsonb_array_elements_text(r.snapshot->'signature_paths')
      from public.docubase_bast_revision_history r
      where r.bast_document_id = p_id
    ) paths
    where paths.path is not null;
  insert into public.docubase_bast_delete_batches(
    user_id, bast_document_id, signature_paths
  ) values (auth.uid(), p_id, v_paths)
  returning id into v_batch;
  return jsonb_build_object(
    'batch_id', v_batch,
    'signature_paths', v_paths
  );
end;
$$;

create or replace function public.finalize_docubase_bast_delete(p_batch_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_batch public.docubase_bast_delete_batches%rowtype;
begin
  select * into v_batch
  from public.docubase_bast_delete_batches
  where id = p_batch_id and user_id = auth.uid() and expires_at > now()
  for update;
  if not found then raise exception 'BAST delete authorization expired'; end if;
  if exists (
    select 1 from storage.objects o
    join lateral jsonb_array_elements_text(v_batch.signature_paths) p(path) on true
    where o.bucket_id = 'signatures' and o.name = p.path
  ) then
    raise exception 'BAST signatures must be removed before finalizing deletion';
  end if;
  delete from public.docubase_bast_documents
  where id = v_batch.bast_document_id;
  if not found then raise exception 'BAST record could not be deleted'; end if;
  delete from public.docubase_bast_delete_batches where id = p_batch_id;
  return true;
end;
$$;

revoke all on function public.reopen_docubase_bast_for_revision(uuid) from public, anon;
revoke all on function public.prepare_docubase_bast_delete(text, uuid) from public, anon;
revoke all on function public.finalize_docubase_bast_delete(uuid) from public, anon;
grant execute on function public.reopen_docubase_bast_for_revision(uuid) to authenticated;
grant execute on function public.prepare_docubase_bast_delete(text, uuid) to authenticated;
grant execute on function public.finalize_docubase_bast_delete(uuid) to authenticated;

drop policy if exists "remove authorized BAST signatures" on storage.objects;
create policy "remove authorized BAST signatures"
on storage.objects for delete to authenticated
using (
  bucket_id = 'signatures'
  and exists (
    select 1 from public.docubase_bast_delete_batches b
    where b.user_id = auth.uid()
      and b.expires_at > now()
      and b.signature_paths ? name
  )
);

drop policy if exists "BAST signatures visible to enrolled devices" on storage.objects;
create policy "BAST signatures visible to enrolled devices"
on storage.objects for select to authenticated
using (
  bucket_id = 'signatures'
  and public.is_registered_docubase_device()
  and (
    exists (
      select 1 from public.docubase_bast_documents d
      where d.status = 'signed'
        and (d.giver_signature_path = name or d.recipient_signature_path = name)
    )
    or exists (
      select 1 from public.docubase_bast_revision_history r
      join public.docubase_bast_documents d on d.id = r.bast_document_id
      where d.created_by = auth.uid()
        and r.snapshot->'signature_paths' ? name
    )
  )
);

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
    'bundle_signing', to_regprocedure('public.sign_docubase_bundle_direct(text,text,text)') is not null,
    'bundle_deletion', to_regprocedure('public.prepare_docubase_bundle_delete(text,text)') is not null,
    'bast_documents', to_regclass('public.docubase_bast_documents') is not null,
    'bast_delete', to_regprocedure('public.prepare_docubase_bast_delete(text,uuid)') is not null,
    'document_storage', exists (select 1 from storage.buckets where id = 'documents'),
    'signature_storage', exists (select 1 from storage.buckets where id = 'signatures')
  );
$$;
revoke all on function public.docubase_readiness_check() from public, anon;
grant execute on function public.docubase_readiness_check() to authenticated;

notify pgrst, 'reload schema';
