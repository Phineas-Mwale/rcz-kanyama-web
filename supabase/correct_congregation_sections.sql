-- Align the live member and Treasury section constraints with the 16
-- congregation sections used by the application.
--
-- Run in Supabase Dashboard > SQL Editor after confirming the preflight
-- checks pass. This does not reassign or delete member or Treasury records.
--
-- Assumptions: the Treasury foundation is already installed; members.section
-- is text NOT NULL; treasury_accounts.role is text NOT NULL and
-- treasury_accounts.section is text; the legacy checks to replace are named
-- members_section_check and treasury_accounts_section_check. Any differently
-- named section constraints are not removed and must be reviewed separately.
-- The deployed officer RPC is public.treasury_assign_officer(uuid,text,text,text)
-- RETURNS void SECURITY DEFINER. Its body below is intentionally replaced;
-- compare the complete live definition first if it may contain local changes.

begin;

do $$
begin
  if pg_catalog.to_regclass('public.members') is null
     or pg_catalog.to_regclass('public.treasury_accounts') is null then
    raise exception
      'Expected members and Treasury foundation tables were not found; install/verify the foundation first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'members'
      and column_name = 'section'
      and data_type = 'text'
      and is_nullable = 'NO'
  ) then
    raise exception
      'Expected public.members.section text NOT NULL was not found; stopping.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'treasury_accounts'
      and column_name = 'role'
      and data_type = 'text'
      and is_nullable = 'NO'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'treasury_accounts'
      and column_name = 'section'
      and data_type = 'text'
  ) then
    raise exception
      'Expected public.treasury_accounts role/section text columns were not found; stopping.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.members'::regclass
      and conname = 'members_section_check'
      and contype = 'c'
  ) or not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.treasury_accounts'::regclass
      and conname = 'treasury_accounts_section_check'
      and contype = 'c'
  ) then
    raise exception
      'Expected named section CHECK constraints were not found; inspect the live constraints before proceeding.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_proc as p
    where p.oid = pg_catalog.to_regprocedure(
      'public.treasury_assign_officer(uuid,text,text,text)'
    )
      and p.prorettype = 'pg_catalog.void'::pg_catalog.regtype
      and p.prosecdef
      and p.proargnames = array[
        'p_user_id',
        'p_role',
        'p_display_name',
        'p_section'
      ]::text[]
  ) then
    raise exception
      'Expected SECURITY DEFINER public.treasury_assign_officer(uuid,text,text,text) RETURNS void with the documented argument names was not found; inspect the deployed RPC before proceeding.';
  end if;

  if exists (
    select 1
    from public.members
    where section is null
       or section not in (
      'A1','A2','A3','B1','B2','B3','C1','C2',
      'D1','D2','D3','E1','E2','F1','F2','F3'
    )
  ) then
    raise exception
      'Found member rows outside the approved congregation sections; review before applying.';
  end if;

  if exists (
    select 1
    from public.treasury_accounts
    where (role = 'atumiki' and (
      section is null
      or section not in (
      'A1','A2','A3','B1','B2','B3','C1','C2',
      'D1','D2','D3','E1','E2','F1','F2','F3'
      )
    ))
      or (role in ('treasurer', 'vice_treasurer') and section is not null)
  ) then
    raise exception
      'Found Treasury accounts with invalid section assignments; review before applying.';
  end if;
end;
$$;

alter table public.members
  drop constraint if exists members_section_check;

alter table public.members
  add constraint members_section_check
  check (section in (
    'A1','A2','A3','B1','B2','B3','C1','C2',
    'D1','D2','D3','E1','E2','F1','F2','F3'
  ));

alter table public.treasury_accounts
  drop constraint if exists treasury_accounts_section_check;

alter table public.treasury_accounts
  add constraint treasury_accounts_section_check
  check (
    (role = 'atumiki' and section is not null and section in (
      'A1','A2','A3','B1','B2','B3','C1','C2',
      'D1','D2','D3','E1','E2','F1','F2','F3'
    ))
    or (role in ('treasurer', 'vice_treasurer') and section is null)
  );

-- Replace the existing Treasurer-only assignment RPC as well as the table
-- constraint; its deployed version still accepts retired section codes.
create or replace function public.treasury_assign_officer(
    p_user_id uuid,
    p_role text,
    p_display_name text,
    p_section text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor uuid := auth.uid();
    v_old jsonb;
begin
    if v_actor is null
       or treasury_private.current_treasury_role() is distinct from 'treasurer' then
        raise exception 'Treasurer permission required' using errcode = '42501';
    end if;

    if p_user_id is null or p_user_id = v_actor then
        raise exception 'A valid different Auth user must be selected for appointment';
    end if;

    if p_display_name is null
       or char_length(btrim(p_display_name)) not between 2 and 120 then
        raise exception 'Display name must contain between 2 and 120 characters';
    end if;

    if p_role is null or p_role not in ('vice_treasurer','atumiki') then
        raise exception 'Only Vice Treasurer and Atumiki accounts may be assigned here';
    end if;

    if exists (
        select 1
        from public.treasury_accounts ta
        where ta.user_id = p_user_id and ta.role = 'treasurer'
    ) then
        raise exception 'The Treasurer account cannot be reassigned through this function';
    end if;

    if p_role = 'atumiki'
       and (
           p_section is null
           or p_section not in (
            'A1','A2','A3','B1','B2','B3','C1','C2',
            'D1','D2','D3','E1','E2','F1','F2','F3'
           )
       ) then
        raise exception 'Invalid congregation section';
    end if;

    if p_role = 'vice_treasurer' and p_section is not null then
        raise exception 'Vice Treasurer must not have a section assignment';
    end if;

    select to_jsonb(ta) into v_old
    from public.treasury_accounts as ta
    where ta.user_id = p_user_id;

    insert into public.treasury_accounts (
        user_id, role, section, display_name, is_active,
        appointed_by, appointed_at, deactivated_at, updated_at
    )
    values (
        p_user_id, p_role, p_section, btrim(p_display_name), true,
        v_actor, now(), null, now()
    )
    on conflict (user_id) do update
       set role = excluded.role,
           section = excluded.section,
           display_name = excluded.display_name,
           is_active = true,
           appointed_by = v_actor,
           appointed_at = now(),
           deactivated_at = null,
           updated_at = now();

    insert into public.treasury_audit_logs (
        actor_id, event_type, target_type, target_id, details
    )
    values (
        v_actor, 'officer_assigned', 'treasury_account', p_user_id::text,
        jsonb_build_object(
            'before', v_old,
            'after', jsonb_build_object(
                'user_id', p_user_id,
                'role', p_role,
                'section', p_section,
                'display_name', btrim(p_display_name),
                'is_active', true
            )
        )
    );
end;
$$;

notify pgrst, 'reload schema';

commit;
