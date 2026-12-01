-- Allow an enrolled device to authorize deleting every document in one bundle
-- with the existing one-time document deletion code workflow.
create or replace function public.prepare_docubase_bundle_delete(
  p_code text,
  p_bundle_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_batch uuid;
  v_count integer;
  v_files jsonb;
  v_signatures jsonb;
begin
  if not public.is_registered_docubase_device() then
    raise exception 'Device is not enrolled';
  end if;

  update public.docubase_delete_codes
    set uses = uses + 1
    where code_hash = encode(digest(trim(p_code), 'sha256'), 'hex')
      and uses < max_uses and expires_at > now();
  if not found then
    raise exception 'Invalid, expired, or already used deletion code';
  end if;

  insert into public.docubase_delete_batches(user_id)
    values (auth.uid()) returning id into v_batch;
  insert into public.docubase_delete_grants(batch_id, document_id)
    select v_batch, id
    from public.documents
    where bundle_id = p_bundle_id;
  if not found then
    raise exception 'Bundle not found or already deleted';
  end if;

  select count(*)::integer,
         coalesce(jsonb_agg(d.file_url) filter (where d.file_url is not null), '[]'::jsonb)
    into v_count, v_files
    from public.docubase_delete_grants g
    join public.documents d on d.id = g.document_id
    where g.batch_id = v_batch;
  select coalesce(jsonb_agg(s.signature_url), '[]'::jsonb)
    into v_signatures
    from public.docubase_delete_grants g
    join public.signatures s on s.document_id = g.document_id
    where g.batch_id = v_batch;

  return jsonb_build_object(
    'batch_id', v_batch,
    'document_count', v_count,
    'file_paths', v_files,
    'signature_paths', v_signatures
  );
end;
$$;
revoke all on function public.prepare_docubase_bundle_delete(text, text) from public, anon;
grant execute on function public.prepare_docubase_bundle_delete(text, text) to authenticated;

notify pgrst, 'reload schema';
