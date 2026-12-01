-- Extend Docubase's direct-signing flow with camera attachments, post-approval
-- attachment recovery, and a readable device model label.

create or replace function public.update_docubase_device_label(p_device_label text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;
  update public.docubase_devices
    set device_label = left(coalesce(nullif(trim(p_device_label), ''), 'Docubase · perangkat'), 120)
    where user_id = auth.uid() and active;
end;
$$;
revoke all on function public.update_docubase_device_label(text) from public, anon;
grant execute on function public.update_docubase_device_label(text) to authenticated;

create or replace function public.get_docubase_device_label()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select device_label from public.docubase_devices
  where user_id = auth.uid() and active;
$$;
revoke all on function public.get_docubase_device_label() from public, anon;
grant execute on function public.get_docubase_device_label() to authenticated;

create or replace function public.add_docubase_approved_attachment(
  p_document_id uuid,
  p_file_path text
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
  if p_file_path not like auth.uid()::text || '/%' then
    raise exception 'Invalid attachment storage path';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'documents' and name = p_file_path
  ) then
    raise exception 'Attachment file was not uploaded';
  end if;

  select * into doc from public.documents
    where id = p_document_id for update;
  if not found or doc.status <> 'signed' then
    raise exception 'Only approved documents can receive a late attachment';
  end if;
  if doc.file_url is not null then
    raise exception 'This document already has an attachment';
  end if;

  update public.documents set file_url = p_file_path, updated_at = now()
    where id = p_document_id;
  insert into public.document_history(document_id, user_id, action, description)
    values (p_document_id, auth.uid(), 'attachment_added',
      'Lampiran ditambahkan setelah dokumen disetujui.');
end;
$$;
revoke all on function public.add_docubase_approved_attachment(uuid, text) from public, anon;
grant execute on function public.add_docubase_approved_attachment(uuid, text) to authenticated;

notify pgrst, 'reload schema';
