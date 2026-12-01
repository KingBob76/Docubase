-- Make revision requests actionable in both the timeline and notifications.
create or replace function public.request_document_revision(
  p_document_id uuid,
  p_reason text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  doc public.documents%rowtype;
  clean_reason text := trim(coalesce(p_reason, ''));
begin
  select * into doc
  from public.documents
  where id = p_document_id
  for update;

  if not found or auth.uid() is null or doc.pic_id <> auth.uid() or doc.status <> 'waiting_signature' then
    raise exception 'Not authorized to request revision';
  end if;
  if length(clean_reason) < 5 then
    raise exception 'Revision reason must contain at least 5 characters';
  end if;

  update public.documents
  set status = 'need_revision', updated_at = now()
  where id = p_document_id;

  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'revision_requested', 'Alasan revisi: ' || clean_reason);

  insert into public.notifications(user_id, document_id, title, body)
  values (
    doc.created_by,
    p_document_id,
    'Dokumen perlu diperbaiki',
    'Dokumen ' || doc.document_number || ' perlu diperbaiki. Alasan dari PIC: ' || clean_reason
  );
end;
$$;

revoke all on function public.request_document_revision(uuid, text) from public;
grant execute on function public.request_document_revision(uuid, text) to authenticated;

-- Keep notification language consistent with the app UI.
create or replace function public.sign_document(p_document_id uuid, p_signature_path text) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  doc public.documents%rowtype;
begin
  select * into doc
  from public.documents
  where id = p_document_id
  for update;

  if not found or auth.uid() is null or doc.pic_id <> auth.uid() or doc.status <> 'waiting_signature' then
    raise exception 'Not authorized to sign this document';
  end if;
  if p_signature_path not like auth.uid()::text || '/%' then
    raise exception 'Invalid signature storage path';
  end if;
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'signatures'
      and o.name = p_signature_path
      and o.owner_id = auth.uid()::text
  ) then
    raise exception 'Signature file not uploaded by the assigned PIC';
  end if;

  insert into public.signatures(document_id, pic_id, signature_url, status)
  values (p_document_id, auth.uid(), p_signature_path, 'signed');

  update public.documents
  set status = 'signed', updated_at = now()
  where id = p_document_id;

  insert into public.document_history(document_id, user_id, action, description)
  values (p_document_id, auth.uid(), 'signed', 'Dokumen disetujui dan ditandatangani PIC.');

  insert into public.notifications(user_id, document_id, title, body)
  values (
    doc.created_by,
    p_document_id,
    'Dokumen disetujui',
    'Dokumen ' || doc.document_number || ' telah disetujui dan ditandatangani PIC.'
  );
end;
$$;

revoke all on function public.sign_document(uuid, text) from public;
grant execute on function public.sign_document(uuid, text) to authenticated;
