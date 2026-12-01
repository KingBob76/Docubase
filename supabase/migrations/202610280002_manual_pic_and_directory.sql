-- Allow manually named PICs for drafts, while signature requests still require
-- an active PIC account. Expose only the fields needed by the PIC picker.
alter table public.documents alter column pic_id drop not null;
alter table public.documents add column if not exists pic_name text;
alter table public.documents add column if not exists pic_department text;

drop policy if exists "documents insert owner" on public.documents;
create policy "documents insert owner" on public.documents for insert to authenticated
with check (
  created_by = auth.uid()
  and status = 'draft'
  and (
    public.is_admin()
    or (pic_id is not null and exists(
      select 1 from profiles p where p.id = pic_id and p.role = 'pic' and p.active
    ))
    or (pic_id is null and nullif(trim(pic_name), '') is not null)
  )
);

drop policy if exists "documents update owner before signed" on public.documents;
create policy "documents update owner before signed" on public.documents for update to authenticated
using ((created_by = auth.uid() and status in ('draft','need_revision')) or public.is_admin())
with check (
  (created_by = auth.uid() and status in ('draft','need_revision') and (
    (pic_id is not null and exists(select 1 from profiles p where p.id=pic_id and p.role='pic' and p.active))
    or (pic_id is null and nullif(trim(pic_name), '') is not null)
  )) or public.is_admin()
);

create or replace view public.pic_directory
with (security_invoker = false)
as select id, full_name, department
from public.profiles
where role = 'pic' and active = true;
grant select on public.pic_directory to authenticated;

-- Make the new view immediately visible to the Supabase REST API schema cache.
notify pgrst, 'reload schema';
