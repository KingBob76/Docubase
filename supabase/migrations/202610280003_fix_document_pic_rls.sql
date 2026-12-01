-- RLS on profiles intentionally hides other users' profile rows. Check the
-- assigned PIC through this boolean-only SECURITY DEFINER helper instead.
create or replace function public.is_active_pic(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = p_profile_id
      and p.role = 'pic'
      and p.active = true
  );
$$;

revoke all on function public.is_active_pic(uuid) from public;
grant execute on function public.is_active_pic(uuid) to authenticated;

drop policy if exists "documents insert owner" on public.documents;
create policy "documents insert owner" on public.documents
for insert to authenticated
with check (
  created_by = auth.uid()
  and status = 'draft'
  and (
    public.is_admin()
    or (pic_id is not null and public.is_active_pic(pic_id))
    or (pic_id is null and nullif(trim(pic_name), '') is not null)
  )
);

drop policy if exists "documents update owner before signed" on public.documents;
create policy "documents update owner before signed" on public.documents
for update to authenticated
using ((created_by = auth.uid() and status in ('draft','need_revision')) or public.is_admin())
with check (
  (created_by = auth.uid() and status in ('draft','need_revision') and (
    (pic_id is not null and public.is_active_pic(pic_id))
    or (pic_id is null and nullif(trim(pic_name), '') is not null)
  )) or public.is_admin()
);
