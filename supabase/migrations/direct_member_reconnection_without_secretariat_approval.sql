-- Mirrors the live migration `direct_member_reconnection_without_secretariat_approval`
-- that has already been applied to the Supabase project.
--
-- This file is kept for local schema synchronisation only. Do not reapply it to
-- the live database; the functions use `create or replace` so they stay
-- idempotent if this file is ever run against a fresh environment.

begin;

-- Immediately reconnects an existing member when full name, phone number and
-- section all match one member record.
--
-- `members.device_id` is never changed: only `auth_user_id` is reassigned to
-- the current app session, which preserves every Treasury contribution and
-- tithing record linked to the original device id.
create or replace function public.reconnect_member_direct(
  p_device_id text,
  p_name text,
  p_phone text,
  p_section text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_phone_digits text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_phone text;
  v_name text := btrim(coalesce(p_name, ''));
  v_normalized_name text;
  v_match_count integer;
  v_candidate public.members%rowtype;
  v_previous_auth_user_id uuid;
  v_history_id uuid;
begin
  if v_user_id is null then
    raise exception 'A signed-in app session is required to reconnect a member.';
  end if;

  if p_device_id is null or btrim(p_device_id) = '' then
    raise exception 'A device identifier is required to reconnect a member.';
  end if;

  if length(v_name) < 2 then
    raise exception 'A full name is required to reconnect a member.';
  end if;

  v_phone := case
    when left(v_phone_digits, 3) = '260' then '0' || substr(v_phone_digits, 4)
    when length(v_phone_digits) = 9 then '0' || v_phone_digits
    else v_phone_digits
  end;
  v_normalized_name := regexp_replace(lower(v_name), '\s+', ' ', 'g');

  if v_phone !~ '^0[0-9]{9}$' then
    raise exception 'Enter a valid 10-digit Zambian phone number.';
  end if;

  if p_section is null or p_section not in (
    'A1','A2','A3','B1','B2','B3','C1','C2',
    'D1','D2','D3','E1','E2','F1','F2','F3'
  ) then
    raise exception 'Select a valid section.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      v_normalized_name || '|' || right(v_phone, 9) || '|' || p_section,
      0
    )
  );

  select count(*)
  into v_match_count
  from public.members as member
  where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
      = v_normalized_name
    and right(
      regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
      9
    ) = right(v_phone, 9)
    and member.section = p_section;

  if v_match_count = 0 then
    raise exception 'No member record matches the provided name, phone number and section.';
  end if;

  if v_match_count > 1 then
    raise exception 'More than one member record matches these details.';
  end if;

  select *
  into v_candidate
  from public.members as member
  where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
      = v_normalized_name
    and right(
      regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
      9
    ) = right(v_phone, 9)
    and member.section = p_section
  for update;

  if not found then
    raise exception 'No member record matches the provided name, phone number and section.';
  end if;

  -- An app identity can only own one member record. Refuse to silently replace
  -- a different member record already linked to this app session.
  if exists (
    select 1
    from public.members as member
    where member.auth_user_id = v_user_id
      and member.device_id <> v_candidate.device_id
  ) then
    raise exception 'This app account is already linked to another member record.';
  end if;

  v_previous_auth_user_id := v_candidate.auth_user_id;

  if v_candidate.auth_user_id is distinct from v_user_id then
    -- Reconnect in place without replacing members.device_id.
    update public.members
    set auth_user_id = v_user_id
    where device_id = v_candidate.device_id;
  end if;

  -- Record the successful reconnection in the existing recovery history,
  -- replacing a previous pending request row when one exists.
  update public.member_recovery_requests
  set
    status = 'approved',
    outcome = 'reconnected',
    reviewed_at = now(),
    previous_auth_user_id = coalesce(
      previous_auth_user_id,
      v_previous_auth_user_id
    )
  where requester_user_id = v_user_id
    and status = 'pending'
  returning id into v_history_id;

  if v_history_id is null then
    insert into public.member_recovery_requests (
      requester_user_id,
      request_device_id,
      submitted_name,
      submitted_phone,
      submitted_section,
      reason,
      status,
      outcome,
      reviewed_at,
      previous_auth_user_id
    )
    values (
      v_user_id,
      p_device_id,
      v_name,
      v_phone,
      p_section,
      'phone_verification',
      'approved',
      'reconnected',
      now(),
      v_previous_auth_user_id
    );
  end if;

  update public.guest_sessions
  set converted_at = coalesce(converted_at, now())
  where user_id = v_user_id;

  return jsonb_build_object(
    'status', 'reconnected',
    'device_id', v_candidate.device_id,
    'name', v_candidate.name,
    'phone', v_candidate.phone,
    'section', v_candidate.section
  );
end;
$$;

-- Compatibility wrapper for older clients that still call the previous RPC
-- name. It performs the same immediate reconnection.
create or replace function public.request_member_recovery(
  p_device_id text,
  p_name text,
  p_phone text,
  p_section text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  return public.reconnect_member_direct(p_device_id, p_name, p_phone, p_section);
end;
$$;

revoke all on function public.reconnect_member_direct(text, text, text, text)
  from public, anon, authenticated;
revoke all on function public.request_member_recovery(text, text, text, text)
  from public, anon, authenticated;

grant execute on function public.reconnect_member_direct(text, text, text, text)
  to authenticated;
grant execute on function public.request_member_recovery(text, text, text, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;
