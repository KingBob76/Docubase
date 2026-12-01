-- Docubase kiosk workflow: a one-time enrolled device session replaces a login.
-- Ordinary anonymous clients must not be able to read Finance records.
create extension if not exists pgcrypto;

create table if not exists public.docubase_devices (
  user_id uuid primary key references auth.users(id) on delete cascade,
  device_label text not null default 'Docubase Finance device',
  enrolled_at timestamptz not null default now(),
  active boolean not null default true
);

create table if not exists public.docubase_enrollment_codes (
  code_hash text primary key,
  max_uses integer not null default 1 check (max_uses > 0),
  uses integer not null default 0 check (uses >= 0),
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

alter table public.docubase_devices enable row level security;
alter table public.docubase_enrollment_codes enable row level security;

create or replace function public.is_registered_docubase_device()
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.docubase_devices d
    where d.user_id = auth.uid() and d.active
  );
$$;
revoke all on function public.is_registered_docubase_device() from public, anon;
grant execute on function public.is_registered_docubase_device() to authenticated;

create or replace function public.enroll_docubase_device(p_code text, p_device_label text default 'Docubase Finance device')
returns boolean language plpgsql security definer set search_path = public, extensions
as $$
declare
  v_hash text;
begin
  if auth.uid() is null then raise exception 'Device session is missing'; end if;
  if exists (select 1 from public.docubase_devices where user_id = auth.uid() and active) then
    return true;
  end if;
  v_hash := encode(digest(trim(p_code), 'sha256'), 'hex');
  update public.docubase_enrollment_codes
    set uses = uses + 1
    where code_hash = v_hash and uses < max_uses and expires_at > now();
  if not found then raise exception 'Invalid or expired device code'; end if;
  insert into public.docubase_devices(user_id, device_label)
  values (auth.uid(), coalesce(nullif(trim(p_device_label), ''), 'Docubase Finance device'))
  on conflict (user_id) do update set active = true, device_label = excluded.device_label;
  return true;
end;
$$;
revoke all on function public.enroll_docubase_device(text, text) from public, anon;
grant execute on function public.enroll_docubase_device(text, text) to authenticated;

-- Anonymous Supabase accounts have no email. Keep the existing profile trigger
-- compatible while preserving the current profile structure/foreign keys.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles(id, email, full_name)
  values (new.id, coalesce(new.email, new.id::text || '@device.docubase.invalid'),
          coalesce(new.raw_user_meta_data->>'full_name', 'Perangkat Docubase'))
  on conflict (id) do nothing;
  return new;
end;
$$;

-- Approved records are visible across enrolled department devices. Drafts and
-- revision work stay private to the device that created them.
drop policy if exists "documents read approved for enrolled devices" on public.documents;
create policy "documents read approved for enrolled devices" on public.documents
for select to authenticated
using (status = 'signed' and public.is_registered_docubase_device());

drop policy if exists "signatures read approved for enrolled devices" on public.signatures;
create policy "signatures read approved for enrolled devices" on public.signatures
for select to authenticated
using (public.is_registered_docubase_device() and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'signed'
));

drop policy if exists "history read approved for enrolled devices" on public.document_history;
create policy "history read approved for enrolled devices" on public.document_history
for select to authenticated
using (public.is_registered_docubase_device() and exists (
  select 1 from public.documents d where d.id = document_id and d.status = 'signed'
));

drop policy if exists "documents upload by enrolled device" on storage.objects;
create policy "documents upload by enrolled device" on storage.objects
for insert to authenticated
with check (bucket_id = 'documents' and public.is_registered_docubase_device()
  and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "documents read approved attachments by enrolled device" on storage.objects;
create policy "documents read approved attachments by enrolled device" on storage.objects
for select to authenticated
using (bucket_id = 'documents' and public.is_registered_docubase_device() and exists (
  select 1 from public.documents d where d.file_url = name and d.status = 'signed'
));

drop policy if exists "signatures upload by enrolled device" on storage.objects;
create policy "signatures upload by enrolled device" on storage.objects
for insert to authenticated
with check (bucket_id = 'signatures' and public.is_registered_docubase_device()
  and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "signatures read approved by enrolled device" on storage.objects;
create policy "signatures read approved by enrolled device" on storage.objects
for select to authenticated
using (bucket_id = 'signatures' and public.is_registered_docubase_device() and exists (
  select 1 from public.signatures s join public.documents d on d.id = s.document_id
  where s.signature_url = name and d.status = 'signed'
));

create or replace function public.sign_document_direct(p_document_id uuid, p_pic_name text, p_signature_path text)
returns void language plpgsql security definer set search_path = public
as $$
declare
  doc public.documents%rowtype;
begin
  if not public.is_registered_docubase_device() then raise exception 'Device is not enrolled'; end if;
  select * into doc from public.documents where id = p_document_id for update;
  if not found or doc.created_by <> auth.uid() or doc.status not in ('draft', 'need_revision') then
    raise exception 'Document cannot be signed by this device';
  end if;
  if nullif(trim(p_pic_name), '') is null then raise exception 'PIC name is required'; end if;
  if p_signature_path not like auth.uid()::text || '/%' then raise exception 'Invalid signature storage path'; end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'signatures' and o.name = p_signature_path) then
    raise exception 'Signature file was not uploaded';
  end if;
  update public.documents set status = 'signed', pic_name = trim(p_pic_name), pic_id = null, updated_at = now()
    where id = p_document_id;
  insert into public.signatures(document_id, pic_id, signature_url, status)
  values (p_document_id, auth.uid(), p_signature_path, 'signed')
  on conflict (document_id) do update set pic_id = excluded.pic_id,
    signature_url = excluded.signature_url, status = 'signed', signed_at = now();
  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'signed', 'Disetujui dan ditandatangani langsung oleh ' || trim(p_pic_name) || '.');
end;
$$;
revoke all on function public.sign_document_direct(uuid, text, text) from public, anon;
grant execute on function public.sign_document_direct(uuid, text, text) to authenticated;

-- The PIC is physically present; revision feedback is recorded on the same device.
create or replace function public.request_document_revision(p_document_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public
as $$
declare doc public.documents%rowtype;
begin
  if not public.is_registered_docubase_device() then raise exception 'Device is not enrolled'; end if;
  select * into doc from public.documents where id = p_document_id for update;
  if not found or doc.created_by <> auth.uid() or doc.status <> 'draft' then
    raise exception 'Document is not available for revision';
  end if;
  if length(trim(p_reason)) < 5 then raise exception 'Revision reason must contain at least 5 characters'; end if;
  update public.documents set status = 'need_revision', updated_at = now() where id = p_document_id;
  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'revision_requested', trim(p_reason));
end;
$$;
revoke all on function public.request_document_revision(uuid, text) from public, anon;
grant execute on function public.request_document_revision(uuid, text) to authenticated;

-- Add the one-time device key after running this migration. Replace both values.
-- insert into public.docubase_enrollment_codes(code_hash, max_uses, expires_at)
-- values (encode(digest('REPLACE_WITH_A_LONG_RANDOM_CODE', 'sha256'), 'hex'), 1, now() + interval '24 hours');

notify pgrst, 'reload schema';
