-- Finance Document Tracker: Supabase Free-compatible PostgreSQL schema.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null default '',
  role text not null default 'user' check (role in ('user','pic','admin')),
  department text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,
  document_type text not null,
  document_name text not null,
  total_amount numeric(18,2) not null check (total_amount >= 0),
  pic_id uuid not null references public.profiles(id),
  submitted_date date not null default current_date,
  status text not null default 'draft' check (status in ('draft','submitted','waiting_signature','signed','need_revision','cancelled')),
  file_url text,
  notes text,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.signatures (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id) on delete cascade,
  pic_id uuid not null references public.profiles(id),
  signature_url text not null,
  signed_at timestamptz not null default now(),
  status text not null check (status in ('signed','rejected')),
  created_at timestamptz not null default now(),
  unique(document_id)
);

create table if not exists public.document_history (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id) on delete cascade,
  user_id uuid references public.profiles(id),
  action text not null,
  description text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  document_id uuid references public.documents(id) on delete cascade,
  title text not null,
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists documents_created_by_idx on public.documents(created_by, created_at desc);
create index if not exists documents_pic_status_idx on public.documents(pic_id, status, created_at desc);
create index if not exists history_document_idx on public.document_history(document_id, created_at);
create index if not exists notifications_user_idx on public.notifications(user_id, created_at desc);

create or replace function public.is_admin() returns boolean language sql stable security definer set search_path = public
as $$ select exists(select 1 from profiles where id = auth.uid() and role = 'admin' and active) $$;
create or replace function public.is_active_pic(p_profile_id uuid) returns boolean language sql stable security definer set search_path = public
as $$ select exists(select 1 from profiles where id = p_profile_id and role = 'pic' and active) $$;
create or replace function public.can_view_document(doc_id uuid) returns boolean language sql stable security definer set search_path = public
as $$ select exists(select 1 from documents d where d.id = doc_id and (d.created_by = auth.uid() or d.pic_id = auth.uid() or public.is_admin())) $$;
revoke all on function public.is_admin() from public;
revoke all on function public.is_active_pic(uuid) from public;
revoke all on function public.can_view_document(uuid) from public;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_active_pic(uuid) to authenticated;
grant execute on function public.can_view_document(uuid) to authenticated;

create or replace function public.protect_profile_role() returns trigger language plpgsql security definer set search_path = public
as $$ begin
  if auth.uid() is not null and not public.is_admin() and (new.role is distinct from old.role or new.active is distinct from old.active) then
    raise exception 'Only an admin can change role or active state';
  end if;
  return new;
end $$;
drop trigger if exists protect_profile_role_trigger on public.profiles;
create trigger protect_profile_role_trigger before update on public.profiles
for each row execute procedure public.protect_profile_role();

-- Create the user profile on signup; role remains 'user' until an admin promotes a PIC.
create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path = public
as $$ begin
  insert into public.profiles(id,email,full_name) values(new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name',''));
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.documents enable row level security;
alter table public.signatures enable row level security;
alter table public.document_history enable row level security;
alter table public.notifications enable row level security;

create policy "profiles read self assigned and admin" on public.profiles for select to authenticated
using (id = auth.uid() or public.is_admin() or exists(select 1 from documents d where d.pic_id = profiles.id and d.created_by = auth.uid()));
create policy "profile update self or admin" on public.profiles for update to authenticated
using (id = auth.uid() or public.is_admin()) with check (id = auth.uid() or public.is_admin());

create policy "documents read owner pic admin" on public.documents for select to authenticated
using (created_by = auth.uid() or pic_id = auth.uid() or public.is_admin());
create policy "documents insert owner" on public.documents for insert to authenticated
with check (created_by = auth.uid() and status = 'draft' and (public.is_admin() or public.is_active_pic(pic_id)));
create policy "documents update owner before signed" on public.documents for update to authenticated
using ((created_by = auth.uid() and status in ('draft','need_revision')) or public.is_admin())
with check ((created_by = auth.uid() and status in ('draft','need_revision') and public.is_active_pic(pic_id)) or public.is_admin());
create policy "documents delete owner draft or admin" on public.documents for delete to authenticated
using ((created_by = auth.uid() and status = 'draft') or public.is_admin());

create policy "signatures read related" on public.signatures for select to authenticated
using (pic_id = auth.uid() or public.is_admin() or exists(select 1 from documents d where d.id = document_id and d.created_by = auth.uid()));
create policy "history read related" on public.document_history for select to authenticated
using (public.can_view_document(document_id));
create policy "notifications recipient read" on public.notifications for select to authenticated using (user_id = auth.uid() or public.is_admin());
create policy "notifications recipient update" on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "notifications create to assigned pic" on public.notifications for insert to authenticated
with check (exists(select 1 from documents d where d.id = document_id and d.created_by = auth.uid() and d.pic_id = user_id));

-- The RPCs perform status transitions and audit writes atomically after verifying the assigned PIC.
create or replace function public.sign_document(p_document_id uuid, p_signature_path text) returns void
language plpgsql security definer set search_path = public
as $$ begin
  if auth.uid() is null or not exists(select 1 from documents where id=p_document_id and pic_id=auth.uid() and status='waiting_signature') then
    raise exception 'Not authorized to sign this document';
  end if;
  if p_signature_path not like auth.uid()::text || '/%' then raise exception 'Invalid signature storage path'; end if;
  if not exists(select 1 from storage.objects o where o.bucket_id='signatures' and o.name=p_signature_path and o.owner_id=auth.uid()::text) then
    raise exception 'Signature file not uploaded by the assigned PIC';
  end if;
  insert into signatures(document_id,pic_id,signature_url,status) values(p_document_id,auth.uid(),p_signature_path,'signed');
  update documents set status='signed',updated_at=now() where id=p_document_id;
  insert into document_history(document_id,user_id,action,description) values(p_document_id,auth.uid(),'signed','Document signed by PIC');
  insert into notifications(user_id,document_id,title,body)
    select created_by,p_document_id,'Document signed','Dokumen '||document_number||' telah ditandatangani.' from documents where id=p_document_id;
end $$;

create or replace function public.request_document_revision(p_document_id uuid,p_reason text) returns void
language plpgsql security definer set search_path = public
as $$ begin
  if auth.uid() is null or not exists(select 1 from documents where id=p_document_id and pic_id=auth.uid() and status='waiting_signature') then
    raise exception 'Not authorized to request revision';
  end if;
  if length(trim(coalesce(p_reason,''))) = 0 then raise exception 'Revision reason is required'; end if;
  update documents set status='need_revision',updated_at=now() where id=p_document_id;
  insert into document_history(document_id,user_id,action,description) values(p_document_id,auth.uid(),'revision_requested',p_reason);
end $$;

create or replace function public.log_document_creation() returns trigger
language plpgsql security definer set search_path = public
as $$ begin
  insert into document_history(document_id,user_id,action,description)
  values(new.id,new.created_by,'created','Draft created');
  return new;
end $$;
drop trigger if exists document_created_history on public.documents;
create trigger document_created_history after insert on public.documents
for each row execute procedure public.log_document_creation();

create or replace function public.request_document_signature(p_document_id uuid) returns void
language plpgsql security definer set search_path = public
as $$ declare doc documents%rowtype; begin
  select * into doc from documents where id=p_document_id for update;
  if not found or doc.created_by <> auth.uid() or doc.status not in ('draft','need_revision') then
    raise exception 'Not authorized to request signature for this document';
  end if;
  if doc.file_url is null then raise exception 'A document file is required'; end if;
  if not exists(select 1 from profiles p where p.id=doc.pic_id and p.role='pic' and p.active) then
    raise exception 'Assigned PIC is not active';
  end if;
  update documents set status='waiting_signature',updated_at=now() where id=p_document_id;
  insert into document_history(document_id,user_id,action,description)
  values(p_document_id,auth.uid(),'signature_requested','Signature requested');
  insert into notifications(user_id,document_id,title,body)
  values(doc.pic_id,p_document_id,'New signature request',doc.document_number||' membutuhkan tanda tangan Anda.');
end $$;

revoke all on function public.sign_document(uuid,text) from public;
revoke all on function public.request_document_revision(uuid,text) from public;
revoke all on function public.request_document_signature(uuid) from public;
grant execute on function public.sign_document(uuid,text) to authenticated;
grant execute on function public.request_document_revision(uuid,text) to authenticated;
grant execute on function public.request_document_signature(uuid) to authenticated;

-- Create both buckets as private in Supabase Storage before using the app.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('documents','documents',false,20971520,array['application/pdf','image/jpeg','image/png']),
       ('signatures','signatures',false,2097152,array['image/png'])
on conflict (id) do nothing;
create policy "documents upload own folder" on storage.objects for insert to authenticated
with check (bucket_id='documents' and (storage.foldername(name))[1]=auth.uid()::text);
create policy "documents view related" on storage.objects for select to authenticated
using (bucket_id='documents' and (public.is_admin() or (storage.foldername(name))[1]=auth.uid()::text or exists(select 1 from public.documents d where d.file_url=name and (d.pic_id=auth.uid() or d.created_by=auth.uid()))));
create policy "signatures upload own folder" on storage.objects for insert to authenticated
with check (bucket_id='signatures' and (storage.foldername(name))[1]=auth.uid()::text);
create policy "signatures view related" on storage.objects for select to authenticated
using (bucket_id='signatures' and (public.is_admin() or (storage.foldername(name))[1]=auth.uid()::text or exists(select 1 from public.signatures s join public.documents d on d.id=s.document_id where s.signature_url=name and d.created_by=auth.uid())));
