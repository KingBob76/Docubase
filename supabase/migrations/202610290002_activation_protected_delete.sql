-- Separate one-time authorization for destructive document deletion.
create table if not exists public.docubase_delete_codes (
  code_hash text primary key,
  max_uses integer not null default 1 check (max_uses > 0),
  uses integer not null default 0 check (uses >= 0),
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

create table if not exists public.docubase_delete_batches (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '5 minutes'
);

create table if not exists public.docubase_delete_grants (
  batch_id uuid not null references public.docubase_delete_batches(id) on delete cascade,
  document_id uuid not null references public.documents(id) on delete cascade,
  primary key (batch_id, document_id)
);

alter table public.docubase_delete_codes enable row level security;
alter table public.docubase_delete_batches enable row level security;
alter table public.docubase_delete_grants enable row level security;
revoke all on public.docubase_delete_codes, public.docubase_delete_batches,
  public.docubase_delete_grants from anon, authenticated;
grant select on public.docubase_delete_batches, public.docubase_delete_grants to authenticated;

create policy "read own temporary delete authorization" on public.docubase_delete_batches
  for select to authenticated using (user_id = auth.uid() and expires_at > now());
create policy "read own temporary delete grants" on public.docubase_delete_grants
  for select to authenticated using (exists (
    select 1 from public.docubase_delete_batches b
    where b.id = batch_id and b.user_id = auth.uid() and b.expires_at > now()
  ));

create or replace function public.prepare_docubase_delete(p_code text, p_document_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions
as $$
declare
  v_batch uuid;
  v_count integer;
  v_files jsonb;
  v_signatures jsonb;
begin
  if not public.is_registered_docubase_device() then raise exception 'Device is not enrolled'; end if;
  update public.docubase_delete_codes
    set uses = uses + 1
    where code_hash = encode(digest(trim(p_code), 'sha256'), 'hex')
      and uses < max_uses and expires_at > now();
  if not found then raise exception 'Invalid, expired, or already used deletion code'; end if;

  insert into public.docubase_delete_batches(user_id) values (auth.uid()) returning id into v_batch;
  if p_document_id is null then
    insert into public.docubase_delete_grants(batch_id, document_id)
      select v_batch, id from public.documents;
  else
    insert into public.docubase_delete_grants(batch_id, document_id)
      select v_batch, id from public.documents where id = p_document_id;
    if not found then raise exception 'Document not found'; end if;
  end if;

  select count(*)::integer,
         coalesce(jsonb_agg(d.file_url) filter (where d.file_url is not null), '[]'::jsonb)
    into v_count, v_files
    from public.docubase_delete_grants g join public.documents d on d.id = g.document_id
    where g.batch_id = v_batch;
  select coalesce(jsonb_agg(s.signature_url), '[]'::jsonb)
    into v_signatures
    from public.docubase_delete_grants g
    join public.signatures s on s.document_id = g.document_id
    where g.batch_id = v_batch;

  return jsonb_build_object('batch_id', v_batch, 'document_count', v_count,
    'file_paths', v_files, 'signature_paths', v_signatures);
end;
$$;
revoke all on function public.prepare_docubase_delete(text, uuid) from public, anon;
grant execute on function public.prepare_docubase_delete(text, uuid) to authenticated;

create or replace function public.finalize_docubase_delete(p_batch_id uuid)
returns integer language plpgsql security definer set search_path = public
as $$
declare v_count integer;
begin
  if not exists (select 1 from public.docubase_delete_batches
    where id = p_batch_id and user_id = auth.uid() and expires_at > now()) then
    raise exception 'Delete authorization expired';
  end if;
  if exists (
    select 1 from public.docubase_delete_grants g
    join public.documents d on d.id = g.document_id
    join storage.objects o on o.name = d.file_url and o.bucket_id = 'documents'
    where g.batch_id = p_batch_id
  ) or exists (
    select 1 from public.docubase_delete_grants g
    join public.signatures s on s.document_id = g.document_id
    join storage.objects o on o.name = s.signature_url and o.bucket_id = 'signatures'
    where g.batch_id = p_batch_id
  ) then raise exception 'Document files must be removed before finalizing deletion'; end if;

  delete from public.documents where id in (
    select document_id from public.docubase_delete_grants where batch_id = p_batch_id
  );
  get diagnostics v_count = row_count;
  delete from public.docubase_delete_batches where id = p_batch_id;
  return v_count;
end;
$$;
revoke all on function public.finalize_docubase_delete(uuid) from public, anon;
grant execute on function public.finalize_docubase_delete(uuid) to authenticated;

drop policy if exists "remove authorized document attachments" on storage.objects;
create policy "remove authorized document attachments" on storage.objects
  for delete to authenticated using (
    bucket_id = 'documents' and exists (
      select 1 from public.docubase_delete_grants g
      join public.docubase_delete_batches b on b.id = g.batch_id
      join public.documents d on d.id = g.document_id
      where b.user_id = auth.uid() and b.expires_at > now() and d.file_url = name
    )
  );
drop policy if exists "remove authorized document signatures" on storage.objects;
create policy "remove authorized document signatures" on storage.objects
  for delete to authenticated using (
    bucket_id = 'signatures' and exists (
      select 1 from public.docubase_delete_grants g
      join public.docubase_delete_batches b on b.id = g.batch_id
      join public.signatures s on s.document_id = g.document_id
      where b.user_id = auth.uid() and b.expires_at > now() and s.signature_url = name
    )
  );

notify pgrst, 'reload schema';
