alter table public.members
  add column if not exists auth_user_id uuid
  references auth.users(id) on delete set null;

revoke insert, update on public.members from public, anon, authenticated;

create or replace function public.register_member(
  p_device_id text,
  p_name text,
  p_phone text,
  p_section text,
  p_app_version text default '1.0.0'
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  normalized_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  normalized_name text := regexp_replace(lower(btrim(coalesce(p_name, ''))), '\s+', ' ', 'g');
begin
  if auth.uid() is null then
    raise exception 'A signed-in app session is required to register a member.';
  end if;

  if p_device_id is null or btrim(p_device_id) = '' then
    raise exception 'A device identifier is required to register a member.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(normalized_phone, 0));

  if exists (
    select 1
    from public.members
    where device_id = p_device_id
      and auth_user_id is not null
      and auth_user_id <> auth.uid()
  ) then
    raise exception 'This device is already associated with another app session.';
  end if;

  if exists (
    select 1
    from public.members
    where device_id <> p_device_id
      and regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g') = normalized_phone
      and regexp_replace(lower(btrim(name)), '\s+', ' ', 'g') = normalized_name
      and section = p_section
  ) then
    raise exception 'POSSIBLE_EXISTING_MEMBER: Contact the Secretariat to verify your existing membership before registering on this device.';
  end if;

  insert into public.members as member_record (
    device_id,
    name,
    phone,
    section,
    app_version,
    auth_user_id
  )
  values (
    p_device_id,
    btrim(p_name),
    normalized_phone,
    p_section,
    coalesce(p_app_version, '1.0.0'),
    auth.uid()
  )
  on conflict (device_id) do update set
    name = excluded.name,
    phone = excluded.phone,
    section = excluded.section,
    app_version = excluded.app_version,
    auth_user_id = coalesce(member_record.auth_user_id, excluded.auth_user_id);
end;
$$;

revoke all on function public.register_member(text, text, text, text, text)
from public, anon, authenticated;
grant execute on function public.register_member(text, text, text, text, text)
to authenticated;

notify pgrst, 'reload schema';
