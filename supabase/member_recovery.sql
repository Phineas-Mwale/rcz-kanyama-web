-- Securely reconnect existing members without changing their registration rows.
begin;

create table if not exists public.member_recovery_requests (
  id uuid primary key default gen_random_uuid(),
  requester_user_id uuid not null references auth.users(id) on delete cascade,
  request_device_id text not null,
  submitted_name text not null,
  submitted_phone text not null,
  submitted_section text not null,
  reason text not null check (
    reason in (
      'phone_verification',
      'same_name_section',
      'member_profile_change'
    )
  ),
  status text not null default 'pending' check (
    status in ('pending', 'approved', 'rejected')
  ),
  outcome text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id) on delete set null,
  -- The Auth account that owned the member record immediately before a
  -- controlled reconnection transfer. Kept for audit; never exposed to clients.
  previous_auth_user_id uuid references auth.users(id) on delete set null
);

alter table public.member_recovery_requests
  add column if not exists previous_auth_user_id uuid
    references auth.users(id) on delete set null;

create unique index if not exists member_recovery_one_pending_per_user
  on public.member_recovery_requests (requester_user_id)
  where status = 'pending';

alter table public.member_recovery_requests enable row level security;
revoke all on public.member_recovery_requests from public, anon, authenticated;

create unique index if not exists members_auth_user_id_unique
  on public.members (auth_user_id)
  where auth_user_id is not null;

revoke insert, update, delete on public.members from public, anon, authenticated;

drop function if exists public.register_member(text, text, text, text, text);
drop function if exists public.register_member(text, text, text, text, text, boolean);

-- Registers or reconnects the member record for the current Supabase Auth
-- identity.
--
-- New members are never routed into Secretariat review. The function only
-- reports an existing member when name AND phone match a stored record; the
-- app then offers an explicit choice between account recovery and confirming a
-- genuinely new registration. Name+section matches and device-id reuse are no
-- longer treated as proof of an existing member.
create function public.register_member(
  p_device_id text,
  p_name text,
  p_phone text,
  p_section text,
  p_app_version text default '1.0.0',
  p_confirm_new_member boolean default false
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
  v_current_count integer;
  v_current_member public.members%rowtype;
  v_device_member public.members%rowtype;
  v_exact_count integer;
  v_candidate public.members%rowtype;
begin
  if v_user_id is null then
    raise exception 'A signed-in app session is required to register a member.';
  end if;

  if p_device_id is null or btrim(p_device_id) = '' then
    raise exception 'A device identifier is required to register a member.';
  end if;

  if length(v_name) < 2 then
    raise exception 'A full name is required to register a member.';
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
    hashtextextended(v_normalized_name || '|' || p_section, 0)
  );

  -- An app identity may only own one member record. More than one is a data
  -- integrity problem for the Secretariat to resolve, never a reason to block
  -- an ordinary new registration.
  select count(*)
  into v_current_count
  from public.members
  where auth_user_id = v_user_id;

  if v_current_count > 1 then
    raise exception 'MEMBER_SECRETARIAT_REVIEW';
  end if;

  select *
  into v_current_member
  from public.members
  where auth_user_id = v_user_id
  limit 1
  for update;

  if found then
    -- The same Auth identity is already linked: keep the existing member
    -- record (and its giving history) and update the supplied profile details.
    update public.members
    set
      name = v_name,
      phone = v_phone,
      section = p_section,
      app_version = coalesce(p_app_version, '1.0.0')
    where device_id = v_current_member.device_id;

    update public.member_recovery_requests
    set
      status = 'approved',
      outcome = 'reconnected',
      reviewed_at = now()
    where requester_user_id = v_user_id
      and status = 'pending';

    update public.guest_sessions
    set converted_at = coalesce(converted_at, now())
    where user_id = v_user_id;

    return jsonb_build_object(
      'status', 'member_registered',
      'device_id', v_current_member.device_id
    );
  end if;

  -- A device id can only ever point at one member row. A row created before
  -- Auth linking (auth_user_id is null) is safely claimed by the current app
  -- identity; a row owned by another identity is never hijacked.
  select *
  into v_device_member
  from public.members
  where device_id = p_device_id
  for update;

  if found then
    if v_device_member.auth_user_id is null then
      update public.members
      set
        name = v_name,
        phone = v_phone,
        section = p_section,
        app_version = coalesce(p_app_version, '1.0.0'),
        auth_user_id = v_user_id
      where device_id = p_device_id;

      update public.guest_sessions
      set converted_at = coalesce(converted_at, now())
      where user_id = v_user_id;

      return jsonb_build_object(
        'status', 'member_registered',
        'device_id', p_device_id
      );
    end if;

    if v_device_member.auth_user_id = v_user_id then
      return jsonb_build_object(
        'status', 'member_registered',
        'device_id', v_device_member.device_id
      );
    end if;

    -- The client regenerates its local device id and retries once.
    return jsonb_build_object('status', 'device_in_use');
  end if;

  -- Reliable existing-member detection: name AND phone must both match. Section
  -- is deliberately excluded so a member who moved section is still recognised.
  select count(*)
  into v_exact_count
  from public.members as member
  where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
      = v_normalized_name
    and right(
      regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
      9
    ) = right(v_phone, 9);

  if v_exact_count > 0 and not coalesce(p_confirm_new_member, false) then
    select *
    into v_candidate
    from public.members as member
    where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
        = v_normalized_name
      and right(
        regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
        9
      ) = right(v_phone, 9)
    order by member.registered_at nulls last, member.device_id
    limit 1;

    -- Existing-member recovery stays a separate, explicit flow. Report the
    -- match without creating or changing any member record.
    return jsonb_build_object(
      'status', 'existing_member_found',
      'match_count', v_exact_count,
      'member_name', v_candidate.name,
      'member_section', v_candidate.section
    );
  end if;

  insert into public.members (
    device_id,
    name,
    phone,
    section,
    app_version,
    auth_user_id
  )
  values (
    p_device_id,
    v_name,
    v_phone,
    p_section,
    coalesce(p_app_version, '1.0.0'),
    v_user_id
  );

  update public.guest_sessions
  set converted_at = coalesce(converted_at, now())
  where user_id = v_user_id;

  update public.member_recovery_requests
  set
    status = 'approved',
    outcome = 'registered_new',
    reviewed_at = now()
  where requester_user_id = v_user_id
    and status = 'pending';

  return jsonb_build_object(
    'status', 'member_registered',
    'device_id', p_device_id
  );
end;
$$;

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
declare
  v_user_id uuid := auth.uid();
  v_phone_digits text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_phone text;
  v_name text := btrim(coalesce(p_name, ''));
  v_normalized_name text;
  v_reason text;
  v_request_id uuid;
begin
  if v_user_id is null then
    raise exception 'A signed-in app session is required to request recovery.';
  end if;

  if p_device_id is null or btrim(p_device_id) = ''
    or length(v_name) < 2
    or p_section is null then
    raise exception 'Complete the member details before requesting recovery.';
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

  if p_section not in (
    'A1','A2','A3','B1','B2','B3','C1','C2',
    'D1','D2','D3','E1','E2','F1','F2','F3'
  ) then
    raise exception 'Select a valid section.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_normalized_name || '|' || p_section, 0)
  );

  -- A request may target:
  --   1. a record already owned by this Auth account;
  --   2. an unlinked record created for this device;
  --   3. a record whose name and phone both match the submitted details; or
  --   4. an unlinked record whose name and section match (the member may have
  --      changed phone number).
  --
  -- A record linked to another Auth account is only eligible through the
  -- strong name+phone match, so a matching name alone can never place another
  -- account's record into a transferable recovery queue.
  if not exists (
    select 1
    from public.members as member
    where member.auth_user_id = v_user_id
      or (
        member.device_id = p_device_id
        and (member.auth_user_id is null or member.auth_user_id = v_user_id)
      )
      or (
        regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
          = v_normalized_name
        and (
          right(
            regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
            9
          ) = right(v_phone, 9)
          or (member.auth_user_id is null and member.section = p_section)
        )
      )
  ) then
    raise exception 'No possible existing member was found for Secretariat review.';
  end if;

  if exists (
    select 1
    from public.members
    where auth_user_id = v_user_id
  ) then
    v_reason := 'member_profile_change';
  elsif exists (
    select 1
    from public.members as member
    where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
        = v_normalized_name
      and right(
        regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
        9
      ) = right(v_phone, 9)
  ) then
    v_reason := 'phone_verification';
  else
    v_reason := 'same_name_section';
  end if;

  insert into public.member_recovery_requests (
    requester_user_id,
    request_device_id,
    submitted_name,
    submitted_phone,
    submitted_section,
    reason
  )
  values (
    v_user_id,
    p_device_id,
    v_name,
    v_phone,
    p_section,
    v_reason
  )
  on conflict (requester_user_id) where status = 'pending'
  do update set
    request_device_id = excluded.request_device_id,
    submitted_name = excluded.submitted_name,
    submitted_phone = excluded.submitted_phone,
    submitted_section = excluded.submitted_section,
    reason = excluded.reason,
    created_at = now()
  returning id into v_request_id;

  return jsonb_build_object('status', 'pending', 'request_id', v_request_id);
end;
$$;

create or replace function public.list_member_recovery_requests()
returns table (
  request_id uuid,
  submitted_name text,
  submitted_phone text,
  submitted_section text,
  reason text,
  created_at timestamptz,
  candidates jsonb
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.secretariat_accounts
    where user_id = auth.uid()
      and is_active = true
      and role in ('SEC', 'VSEC')
  ) then
    raise exception 'Active Secretariat access is required.';
  end if;

  return query
  select
    request.id,
    request.submitted_name,
    request.submitted_phone,
    request.submitted_section,
    request.reason,
    request.created_at,
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'device_id', member.device_id,
            'name', member.name,
            'phone', member.phone,
            'section', member.section,
            'registered_at', member.registered_at,
            -- Boolean only; the Auth UUID is never exposed to the client.
            'linked_to_another_account', (
              member.auth_user_id is not null
              and member.auth_user_id <> request.requester_user_id
            )
          )
          order by member.registered_at nulls last, member.device_id
        )
        from public.members as member
        where member.auth_user_id = request.requester_user_id
          or (
            member.device_id = request.request_device_id
            and (
              member.auth_user_id is null
              or member.auth_user_id = request.requester_user_id
            )
          )
          or (
            regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
              = regexp_replace(
                lower(btrim(request.submitted_name)),
                '\s+',
                ' ',
                'g'
              )
            and (
              right(
                regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
                9
              ) = right(
                regexp_replace(
                  coalesce(request.submitted_phone, ''),
                  '[^0-9]',
                  '',
                  'g'
                ),
                9
              )
              or (
                member.auth_user_id is null
                and member.section = request.submitted_section
              )
            )
          )
      ),
      '[]'::jsonb
    )
  from public.member_recovery_requests as request
  where request.status = 'pending'
  order by request.created_at;
end;
$$;

create or replace function public.review_member_recovery_request(
  p_request_id uuid,
  p_action text,
  p_candidate_device_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.member_recovery_requests%rowtype;
  v_candidate public.members%rowtype;
  v_phone_digits text;
  v_phone text;
  v_normalized_name text;
  v_previous_auth_user_id uuid;
  v_duplicate_count integer;
begin
  if not exists (
    select 1
    from public.secretariat_accounts
    where user_id = v_user_id
      and is_active = true
      and role in ('SEC', 'VSEC')
  ) then
    raise exception 'Active Secretariat access is required.';
  end if;

  select *
  into v_request
  from public.member_recovery_requests
  where id = p_request_id
    and status = 'pending'
  for update;

  if not found then
    raise exception 'This recovery request is no longer pending.';
  end if;

  if p_action = 'reject' then
    update public.member_recovery_requests
    set
      status = 'rejected',
      outcome = 'rejected',
      reviewed_at = now(),
      reviewed_by = v_user_id
    where id = v_request.id;

    return jsonb_build_object('status', 'rejected');
  end if;

  v_phone_digits := regexp_replace(v_request.submitted_phone, '[^0-9]', '', 'g');
  v_phone := case
    when left(v_phone_digits, 3) = '260' then '0' || substr(v_phone_digits, 4)
    when length(v_phone_digits) = 9 then '0' || v_phone_digits
    else v_phone_digits
  end;
  v_normalized_name := regexp_replace(
    lower(btrim(v_request.submitted_name)),
    '\s+',
    ' ',
    'g'
  );

  if p_action = 'register_new' then
    perform pg_advisory_xact_lock(
      hashtextextended(v_normalized_name || '|' || v_request.submitted_section, 0)
    );

    -- An existing name+phone record blocks creating a duplicate even if the
    -- person's section has changed; the Secretariat should reconnect instead.
    if exists (
      select 1
      from public.members as member
      where regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
          = v_normalized_name
        and right(
          regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
          9
        ) = right(v_phone, 9)
    ) then
      raise exception 'An exact member record already exists. Reconnect that record instead.';
    end if;

    if exists (
      select 1
      from public.members
      where auth_user_id = v_request.requester_user_id
    ) then
      raise exception 'This app account is already connected to a member record.';
    end if;

    insert into public.members (
      device_id,
      name,
      phone,
      section,
      app_version,
      auth_user_id
    )
    values (
      v_request.request_device_id,
      v_request.submitted_name,
      v_phone,
      v_request.submitted_section,
      '1.0.0',
      v_request.requester_user_id
    );

    update public.member_recovery_requests
    set
      status = 'approved',
      outcome = 'registered_new',
      reviewed_at = now(),
      reviewed_by = v_user_id
    where id = v_request.id;

    update public.guest_sessions
    set converted_at = coalesce(converted_at, now())
    where user_id = v_request.requester_user_id;

    return jsonb_build_object('status', 'registered_new');
  end if;

  if p_action <> 'reconnect' or p_candidate_device_id is null then
    raise exception 'Choose a valid recovery review action.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_normalized_name || '|' || v_request.submitted_section, 0)
  );

  select *
  into v_candidate
  from public.members as member
  where member.device_id = p_candidate_device_id
  for update;

  if not found then
    raise exception 'The selected member record is not a valid match for this request.';
  end if;

  -- Eligibility. A different Auth ownership must not automatically disqualify
  -- a legitimate reconnection, but it must also never be enough on its own.
  if not (
    v_candidate.auth_user_id = v_request.requester_user_id
    or (
      v_candidate.device_id = v_request.request_device_id
      and (
        v_candidate.auth_user_id is null
        or v_candidate.auth_user_id = v_request.requester_user_id
      )
    )
    or (
      regexp_replace(lower(btrim(v_candidate.name)), '\s+', ' ', 'g')
        = v_normalized_name
      and (
        right(
          regexp_replace(coalesce(v_candidate.phone, ''), '[^0-9]', '', 'g'),
          9
        ) = right(v_phone, 9)
        or (
          v_candidate.auth_user_id is null
          and v_candidate.section = v_request.submitted_section
        )
      )
    )
  ) then
    raise exception 'The selected member record is not a valid match for this request.';
  end if;

  -- One app account may only ever own one member record.
  if exists (
    select 1
    from public.members
    where auth_user_id = v_request.requester_user_id
      and device_id <> v_candidate.device_id
  ) then
    raise exception 'This app account is already connected to another member record.';
  end if;

  -- Moving a record away from another Auth account is a controlled transfer:
  -- it requires a strong name+phone match and an unambiguous identity. A
  -- name-only or name+section match can never take over a linked record.
  if v_candidate.auth_user_id is not null
    and v_candidate.auth_user_id <> v_request.requester_user_id then
    if not (
      regexp_replace(lower(btrim(v_candidate.name)), '\s+', ' ', 'g')
        = v_normalized_name
      and right(
        regexp_replace(coalesce(v_candidate.phone, ''), '[^0-9]', '', 'g'),
        9
      ) = right(v_phone, 9)
    ) then
      raise exception 'The selected member record is not a valid match for this request.';
    end if;

    select count(*)
    into v_duplicate_count
    from public.members as member
    where member.device_id <> v_candidate.device_id
      and regexp_replace(lower(btrim(member.name)), '\s+', ' ', 'g')
        = v_normalized_name
      and right(
        regexp_replace(coalesce(member.phone, ''), '[^0-9]', '', 'g'),
        9
      ) = right(v_phone, 9);

    if v_duplicate_count > 0 then
      raise exception 'More than one member record matches these details. Resolve the duplicate records before reconnecting.';
    end if;
  end if;

  v_previous_auth_user_id := v_candidate.auth_user_id;

  -- The member row itself is never deleted or recreated. Only the ownership
  -- link changes, so members.device_id and every row that references it
  -- (Treasury contributions, receipts and other history) stay intact.
  begin
    update public.members as member
    set
      auth_user_id = v_request.requester_user_id,
      phone = coalesce(member.phone, v_phone)
    where member.device_id = v_candidate.device_id;
  exception
    when unique_violation then
      raise exception 'This app account is already connected to another member record.';
  end;

  update public.member_recovery_requests
  set
    status = 'approved',
    outcome = 'reconnected',
    reviewed_at = now(),
    reviewed_by = v_user_id,
    previous_auth_user_id = v_previous_auth_user_id
  where id = v_request.id;

  -- The previous account must not keep a competing recovery request that
  -- could immediately take the record back without fresh Secretariat review.
  if v_previous_auth_user_id is not null
    and v_previous_auth_user_id <> v_request.requester_user_id then
    update public.member_recovery_requests
    set
      status = 'rejected',
      outcome = 'superseded',
      reviewed_at = now(),
      reviewed_by = v_user_id
    where requester_user_id = v_previous_auth_user_id
      and status = 'pending'
      and id <> v_request.id;
  end if;

  update public.guest_sessions
  set converted_at = coalesce(converted_at, now())
  where user_id = v_request.requester_user_id;

  return jsonb_build_object(
    'status', 'reconnected',
    'device_id', v_candidate.device_id
  );
end;
$$;

create or replace function public.get_member_recovery_status()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_member public.members%rowtype;
  v_request public.member_recovery_requests%rowtype;
begin
  if v_user_id is null then
    raise exception 'A signed-in app session is required.';
  end if;

  select *
  into v_member
  from public.members
  where auth_user_id = v_user_id
  limit 1;

  if found then
    return jsonb_build_object(
      'status', 'approved',
      'device_id', v_member.device_id,
      'name', v_member.name,
      'phone', v_member.phone,
      'section', v_member.section
    );
  end if;

  select *
  into v_request
  from public.member_recovery_requests
  where requester_user_id = v_user_id
  order by created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'status', v_request.status,
      'request_id', v_request.id
    );
  end if;

  return jsonb_build_object('status', 'guest');
end;
$$;

revoke all on function public.register_member(text, text, text, text, text, boolean)
  from public, anon, authenticated;
revoke all on function public.request_member_recovery(text, text, text, text)
  from public, anon, authenticated;
revoke all on function public.list_member_recovery_requests()
  from public, anon, authenticated;
revoke all on function public.review_member_recovery_request(uuid, text, text)
  from public, anon, authenticated;
revoke all on function public.get_member_recovery_status()
  from public, anon, authenticated;

grant execute on function public.register_member(text, text, text, text, text, boolean)
  to authenticated;
grant execute on function public.request_member_recovery(text, text, text, text)
  to authenticated;
grant execute on function public.list_member_recovery_requests()
  to authenticated;
grant execute on function public.review_member_recovery_request(uuid, text, text)
  to authenticated;
grant execute on function public.get_member_recovery_status()
  to authenticated;

notify pgrst, 'reload schema';

commit;
