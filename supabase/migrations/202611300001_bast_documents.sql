-- BAST asset handover documents. This migration is additive and preserves existing Docubase records.
create table if not exists public.docubase_bast_counters (
  document_date date primary key,
  last_number integer not null check (last_number > 0)
);

create table if not exists public.docubase_bast_documents (
  id uuid primary key default gen_random_uuid(),
  letter_number text not null unique,
  letter_date date not null,
  unit_name text not null,
  giver_name text not null,
  giver_unit text not null,
  recipient_name text not null,
  recipient_unit text not null,
  items jsonb not null check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) > 0),
  quality_checks jsonb not null check (jsonb_typeof(quality_checks) = 'array' and jsonb_array_length(quality_checks) > 0),
  terms_markdown text not null,
  giver_signature_path text,
  recipient_signature_path text,
  status text not null default 'draft' check (status in ('draft', 'signed')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  signed_at timestamptz
);

create index if not exists docubase_bast_owner_idx
  on public.docubase_bast_documents(created_by, created_at desc);
create index if not exists docubase_bast_status_idx
  on public.docubase_bast_documents(status, created_at desc);

-- Keep the existing in-app readiness panel aware of this additive schema.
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

alter table public.docubase_bast_counters enable row level security;
alter table public.docubase_bast_documents enable row level security;
revoke all on public.docubase_bast_counters from public, anon, authenticated;
revoke all on public.docubase_bast_documents from public, anon, authenticated;
grant select on public.docubase_bast_documents to authenticated;

drop policy if exists "BAST owner and signed records read" on public.docubase_bast_documents;
create policy "BAST owner and signed records read"
on public.docubase_bast_documents for select to authenticated
using (
  public.is_registered_docubase_device()
  and (created_by = auth.uid() or status = 'signed')
);

create or replace function public.create_docubase_bast_document(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_date date := timezone('Asia/Jakarta', now())::date;
  v_number integer;
  v_letter text;
  v_id uuid;
begin
  if auth.uid() is null or not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  if nullif(trim(p_payload->>'unit_name'), '') is null
     or nullif(trim(p_payload->>'giver_name'), '') is null
     or nullif(trim(p_payload->>'giver_unit'), '') is null
     or nullif(trim(p_payload->>'recipient_name'), '') is null
     or nullif(trim(p_payload->>'recipient_unit'), '') is null then
    raise exception 'Complete the unit and both party names and units';
  end if;
  if jsonb_typeof(p_payload->'items') is distinct from 'array'
     or jsonb_array_length(p_payload->'items') < 1 then
    raise exception 'At least one handover item is required';
  end if;
  if jsonb_typeof(p_payload->'quality_checks') is distinct from 'array'
     or jsonb_array_length(p_payload->'quality_checks') < 1 then
    raise exception 'At least one quality check is required';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_payload->'items') item
    where nullif(trim(item->>'item_name'), '') is null
  ) then
    raise exception 'Every item must have an item name';
  end if;

  insert into public.docubase_bast_counters(document_date, last_number)
  values (v_date, 1)
  on conflict (document_date) do update
    set last_number = docubase_bast_counters.last_number + 1
  returning last_number into v_number;

  v_letter := to_char(v_date, 'MM.DD') || '/SDM-U/ND/BAST/'
    || lpad(v_number::text, 3, '0') || '/01.03/' || to_char(v_date, 'YYYY');
  insert into public.docubase_bast_documents(
    letter_number, letter_date, unit_name, giver_name, giver_unit,
    recipient_name, recipient_unit, items, quality_checks, terms_markdown, created_by
  ) values (
    v_letter, v_date, trim(p_payload->>'unit_name'), trim(p_payload->>'giver_name'),
    trim(p_payload->>'giver_unit'), trim(p_payload->>'recipient_name'),
    trim(p_payload->>'recipient_unit'), p_payload->'items', p_payload->'quality_checks',
    coalesce(p_payload->>'terms_markdown', ''), auth.uid()
  ) returning id into v_id;
  return jsonb_build_object('id', v_id, 'letter_number', v_letter, 'letter_date', v_date);
end;
$$;

create or replace function public.update_docubase_bast_document(p_id uuid, p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  if jsonb_typeof(p_payload->'items') is distinct from 'array'
     or jsonb_array_length(p_payload->'items') < 1
     or jsonb_typeof(p_payload->'quality_checks') is distinct from 'array'
     or jsonb_array_length(p_payload->'quality_checks') < 1 then
    raise exception 'At least one item and one quality check are required';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_payload->'items') item
    where nullif(trim(item->>'item_name'), '') is null
  ) then
    raise exception 'Every item must have an item name';
  end if;
  update public.docubase_bast_documents set
    unit_name = trim(p_payload->>'unit_name'),
    giver_name = trim(p_payload->>'giver_name'),
    giver_unit = trim(p_payload->>'giver_unit'),
    recipient_name = trim(p_payload->>'recipient_name'),
    recipient_unit = trim(p_payload->>'recipient_unit'),
    items = p_payload->'items',
    quality_checks = p_payload->'quality_checks',
    terms_markdown = coalesce(p_payload->>'terms_markdown', ''),
    updated_at = now()
  where id = p_id and created_by = auth.uid() and status = 'draft';
  if not found then raise exception 'Draft BAST not found or already signed'; end if;
end;
$$;

create or replace function public.sign_docubase_bast_document(
  p_id uuid, p_giver_signature_path text, p_recipient_signature_path text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_doc public.docubase_bast_documents%rowtype;
begin
  if auth.uid() is null or not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  select * into v_doc from public.docubase_bast_documents where id = p_id for update;
  if not found or v_doc.created_by <> auth.uid() or v_doc.status <> 'draft' then
    raise exception 'BAST cannot be signed by this device';
  end if;
  if p_giver_signature_path not like auth.uid()::text || '/%'
     or p_recipient_signature_path not like auth.uid()::text || '/%' then
    raise exception 'Invalid signature storage path';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'signatures' and name = p_giver_signature_path)
     or not exists (select 1 from storage.objects where bucket_id = 'signatures' and name = p_recipient_signature_path) then
    raise exception 'Both signature images must be uploaded first';
  end if;
  update public.docubase_bast_documents set
    giver_signature_path = p_giver_signature_path,
    recipient_signature_path = p_recipient_signature_path,
    status = 'signed', signed_at = now(), updated_at = now()
  where id = p_id;
end;
$$;

revoke all on function public.create_docubase_bast_document(jsonb) from public, anon;
revoke all on function public.update_docubase_bast_document(uuid, jsonb) from public, anon;
revoke all on function public.sign_docubase_bast_document(uuid, text, text) from public, anon;
grant execute on function public.create_docubase_bast_document(jsonb) to authenticated;
grant execute on function public.update_docubase_bast_document(uuid, jsonb) to authenticated;
grant execute on function public.sign_docubase_bast_document(uuid, text, text) to authenticated;

drop policy if exists "BAST signature read by enrolled devices" on storage.objects;
create policy "BAST signature read by enrolled devices"
on storage.objects for select to authenticated
using (
  bucket_id = 'signatures'
  and public.is_registered_docubase_device()
  and exists (
    select 1 from public.docubase_bast_documents d
    where d.status = 'signed'
      and (d.giver_signature_path = name or d.recipient_signature_path = name)
  )
);

notify pgrst, 'reload schema';
