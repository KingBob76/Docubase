-- Group multiple documents so one PIC signature approves the whole bundle.
alter table public.documents
  add column if not exists bundle_id text,
  add column if not exists bundle_name text;

create index if not exists documents_bundle_idx
  on public.documents(bundle_id, created_at);

create or replace function public.sign_document_direct(
  p_document_id uuid,
  p_pic_name text,
  p_signature_path text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  doc public.documents%rowtype;
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  select * into doc from public.documents where id = p_document_id for update;
  if not found or doc.created_by <> auth.uid()
     or doc.status not in ('draft', 'need_revision') then
    raise exception 'Document cannot be signed by this device';
  end if;
  if doc.bundle_id is not null then
    raise exception 'Bundle documents must be signed from the bundle';
  end if;
  if nullif(trim(p_pic_name), '') is null then
    raise exception 'PIC name is required';
  end if;
  if p_signature_path not like auth.uid()::text || '/%' then
    raise exception 'Invalid signature storage path';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'signatures' and name = p_signature_path
  ) then
    raise exception 'Signature file was not uploaded';
  end if;

  update public.documents
    set status = 'signed', pic_name = trim(p_pic_name), pic_id = null,
        updated_at = now()
    where id = p_document_id;
  insert into public.signatures(document_id, pic_id, signature_url, status)
  values (p_document_id, auth.uid(), p_signature_path, 'signed')
  on conflict (document_id) do update
    set pic_id = excluded.pic_id, signature_url = excluded.signature_url,
        status = 'signed', signed_at = now();
  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'signed',
          'Disetujui dan ditandatangani langsung oleh ' || trim(p_pic_name) || '.');
end;
$$;

create or replace function public.sign_docubase_bundle_direct(
  p_bundle_id text,
  p_pic_name text,
  p_signature_path text
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  if nullif(trim(p_pic_name), '') is null then
    raise exception 'PIC name is required';
  end if;
  if p_signature_path not like auth.uid()::text || '/%' then
    raise exception 'Invalid signature storage path';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'signatures' and name = p_signature_path
  ) then
    raise exception 'Signature file was not uploaded';
  end if;

  perform 1 from public.documents
    where bundle_id = p_bundle_id order by id for update;
  select count(*) into v_count from public.documents
    where bundle_id = p_bundle_id and created_by = auth.uid()
      and status in ('draft', 'need_revision');
  if v_count = 0 or exists (
    select 1 from public.documents
    where bundle_id = p_bundle_id
      and (created_by <> auth.uid() or status not in ('draft', 'need_revision'))
  ) then
    raise exception 'Bundle is unavailable or contains documents that cannot be signed';
  end if;

  update public.documents
    set status = 'signed', pic_name = trim(p_pic_name), pic_id = null,
        updated_at = now()
    where bundle_id = p_bundle_id;
  insert into public.signatures(document_id, pic_id, signature_url, status)
    select id, auth.uid(), p_signature_path, 'signed'
    from public.documents where bundle_id = p_bundle_id
  on conflict (document_id) do update
    set pic_id = excluded.pic_id, signature_url = excluded.signature_url,
        status = 'signed', signed_at = now();
  insert into public.document_history(document_id, user_id, action, description)
    select id, auth.uid(), 'signed',
           'Bundle disetujui dan ditandatangani satu kali oleh ' || trim(p_pic_name) || '.'
    from public.documents where bundle_id = p_bundle_id;
  return v_count;
end;
$$;
revoke all on function public.sign_docubase_bundle_direct(text, text, text) from public, anon;
grant execute on function public.sign_docubase_bundle_direct(text, text, text) to authenticated;

create or replace function public.request_document_revision(
  p_document_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  doc public.documents%rowtype;
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  select * into doc from public.documents where id = p_document_id for update;
  if not found or doc.created_by <> auth.uid() or doc.status <> 'draft' then
    raise exception 'Document is not available for revision';
  end if;
  if doc.bundle_id is not null then
    raise exception 'Bundle documents must be revised from the bundle';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Revision reason must contain at least 5 characters';
  end if;
  update public.documents set status = 'need_revision', updated_at = now()
    where id = p_document_id;
  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'revision_requested', trim(p_reason));
end;
$$;

create or replace function public.request_docubase_bundle_revision(
  p_bundle_id text,
  p_reason text
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Revision reason must contain at least 5 characters';
  end if;
  perform 1 from public.documents
    where bundle_id = p_bundle_id order by id for update;
  select count(*) into v_count from public.documents
    where bundle_id = p_bundle_id and created_by = auth.uid() and status = 'draft';
  if v_count = 0 or exists (
    select 1 from public.documents
    where bundle_id = p_bundle_id
      and (created_by <> auth.uid() or status <> 'draft')
  ) then
    raise exception 'Bundle is unavailable or not all documents are drafts';
  end if;
  update public.documents set status = 'need_revision', updated_at = now()
    where bundle_id = p_bundle_id;
  insert into public.document_history(document_id, user_id, action, description)
    select id, auth.uid(), 'revision_requested', trim(p_reason)
    from public.documents where bundle_id = p_bundle_id;
  return v_count;
end;
$$;
revoke all on function public.request_docubase_bundle_revision(text, text) from public, anon;
grant execute on function public.request_docubase_bundle_revision(text, text) to authenticated;

notify pgrst, 'reload schema';
