-- RCZ Kanyama Treasury Foundation — Phase 1
-- Target: Supabase PostgreSQL 17
-- RUN THIS SCRIPT ONCE in the Supabase SQL Editor for the RCZ Kanyama project.
-- It creates new Treasury objects only; it does not alter members, Secretariat,
-- media-team, sermons, notices, church history, or Admin Dashboard objects.
--
-- IMPORTANT SCOPE:
--   * Manual cash/bank/other contributions only. Mobile money is not enabled yet.
--   * Corrections/reversals, reconciliation, PDF generation and payment webhooks
--     are later phases. Ledger entries are immutable in this phase.
--   * The first Treasurer is provisioned separately after this script succeeds.
--   * Do not run this a second time: it intentionally fails if Treasury tables
--     already exist, rather than risking a duplicate/partial deployment.

begin;

-- Abort early if the existing member table does not match the schema inspected
-- for this project. This protects the existing application from assumptions.
do $$
begin
    if to_regclass('public.members') is null then
        raise exception 'Expected public.members table was not found; stopping Treasury setup.';
    end if;
    if not exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'members'
          and column_name = 'device_id' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'members'
          and column_name = 'name' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'members'
          and column_name = 'section' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'members'
          and column_name = 'auth_user_id' and data_type = 'uuid'
    ) then
        raise exception 'The public.members columns/types differ from the inspected schema; stop and review before applying.';
    end if;
end;
$$;

-- Keep privileged helper functions outside Supabase's exposed API schemas.
create schema if not exists treasury_private;
revoke all on schema treasury_private from public;
revoke all on schema treasury_private from anon;
grant usage on schema treasury_private to authenticated;

-- ---------------------------------------------------------------------------
-- 1. Officer accounts
-- ---------------------------------------------------------------------------
create table public.treasury_accounts (
    user_id uuid primary key references auth.users(id) on delete restrict,
    role text not null
        check (role in ('treasurer', 'vice_treasurer', 'atumiki')),
    section text null,
    display_name text not null
        check (char_length(btrim(display_name)) between 2 and 120),
    is_active boolean not null default true,
    appointed_by uuid null references auth.users(id) on delete restrict,
    appointed_at timestamptz not null default now(),
    deactivated_at timestamptz null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),

    constraint treasury_accounts_section_check check (
        (role = 'atumiki' and section is not null and section in (
            'A1','A2','A3','B1','B2','B3','C1','C2',
            'D1','D2','D3','E1','E2','F1','F2','F3'
        ))
        or
        (role in ('treasurer','vice_treasurer') and section is null)
    ),
    constraint treasury_accounts_deactivation_check check (
        (is_active = true and deactivated_at is null)
        or
        (is_active = false and deactivated_at is not null)
    )
);

create index treasury_accounts_role_active_idx
    on public.treasury_accounts (role, is_active);
create index treasury_accounts_section_active_idx
    on public.treasury_accounts (section, is_active)
    where role = 'atumiki' and is_active = true;

alter table public.treasury_accounts enable row level security;

-- ---------------------------------------------------------------------------
-- 2. Receipt counter and contribution ledger
-- ---------------------------------------------------------------------------
create table public.treasury_receipt_counters (
    receipt_year integer primary key check (receipt_year between 2000 and 2200),
    last_number bigint not null check (last_number > 0)
);

create table public.treasury_contributions (
    id uuid primary key default gen_random_uuid(),
    member_device_id text not null
        references public.members(device_id) on delete restrict,
    category text not null check (category in (
        'tithe','offering','thanksgiving','special_contribution','other'
    )),
    amount numeric(12,2) not null check (amount > 0),
    currency text not null default 'ZMW' check (currency = 'ZMW'),
    contribution_date date not null default current_date,
    received_at timestamptz not null default now(),
    payment_method text not null check (payment_method in (
        'cash','bank_transfer','other'
    )),
    entry_source text not null default 'manual'
        check (entry_source = 'manual'),
    tithe_year integer null,
    tithe_month integer null check (
        tithe_month is null or tithe_month between 1 and 12
    ),
    receipt_number text not null unique,
    recorded_by uuid not null references auth.users(id) on delete restrict,
    verified_by uuid not null references auth.users(id) on delete restrict,
    verified_at timestamptz not null default now(),
    created_at timestamptz not null default now(),

    constraint treasury_contribution_tithe_period_check check (
        (category = 'tithe' and tithe_year is not null
            and tithe_year between 2000 and 2200
            and tithe_month is not null and tithe_month between 1 and 12)
        or
        (category <> 'tithe' and tithe_year is null and tithe_month is null)
    )
);

create index treasury_contributions_member_date_idx
    on public.treasury_contributions (member_device_id, contribution_date desc);
create index treasury_contributions_tithe_period_idx
    on public.treasury_contributions
       (member_device_id, tithe_year, tithe_month)
    where category = 'tithe';
create index treasury_contributions_received_at_idx
    on public.treasury_contributions (received_at desc);

alter table public.treasury_receipt_counters enable row level security;
alter table public.treasury_contributions enable row level security;

-- ---------------------------------------------------------------------------
-- 3. Append-only audit log
-- ---------------------------------------------------------------------------
create table public.treasury_audit_logs (
    id bigint generated always as identity primary key,
    actor_id uuid null references auth.users(id) on delete set null,
    event_type text not null,
    target_type text not null,
    target_id text null,
    reason text null,
    details jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create index treasury_audit_logs_created_at_idx
    on public.treasury_audit_logs (created_at desc);
create index treasury_audit_logs_target_idx
    on public.treasury_audit_logs (target_type, target_id, created_at desc);

alter table public.treasury_audit_logs enable row level security;

-- Financial ledger and audit history are immutable from every application role.
-- A future correction workflow will add compensating entries, not edit history.
create or replace function treasury_private.reject_financial_history_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    raise exception 'Treasury financial history is immutable; use the approved correction workflow.'
        using errcode = '55000';
end;
$$;

revoke all on function treasury_private.reject_financial_history_mutation() from public, anon, authenticated;

create trigger treasury_contributions_immutable
before update or delete on public.treasury_contributions
for each row execute function treasury_private.reject_financial_history_mutation();

create trigger treasury_audit_logs_immutable
before update or delete on public.treasury_audit_logs
for each row execute function treasury_private.reject_financial_history_mutation();

-- ---------------------------------------------------------------------------
-- 4. Private authorization helpers
-- ---------------------------------------------------------------------------
create or replace function treasury_private.current_treasury_role()
returns text
language sql
stable
security definer
set search_path = ''
as $$
    select ta.role
    from public.treasury_accounts as ta
    where ta.user_id = (select auth.uid())
      and ta.is_active = true
    limit 1;
$$;

create or replace function treasury_private.can_access_member(p_device_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.members as m
        join public.treasury_accounts as ta
          on ta.user_id = (select auth.uid())
         and ta.is_active = true
        where m.device_id = p_device_id
          and (
              ta.role in ('treasurer','vice_treasurer')
              or (ta.role = 'atumiki' and ta.section = m.section)
          )
    );
$$;

create or replace function treasury_private.is_own_member(p_device_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.members as m
        where m.device_id = p_device_id
          and m.auth_user_id = (select auth.uid())
    );
$$;

revoke all on function treasury_private.current_treasury_role() from public, anon;
revoke all on function treasury_private.can_access_member(text) from public, anon;
revoke all on function treasury_private.is_own_member(text) from public, anon;
grant execute on function treasury_private.current_treasury_role() to authenticated;
grant execute on function treasury_private.can_access_member(text) to authenticated;
grant execute on function treasury_private.is_own_member(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. RLS policies
-- ---------------------------------------------------------------------------
create policy treasury_accounts_read_self_or_treasurer
on public.treasury_accounts
for select
to authenticated
using (
    user_id = (select auth.uid())
    or (select treasury_private.current_treasury_role()) = 'treasurer'
);

create policy treasury_contributions_read_authorized
on public.treasury_contributions
for select
to authenticated
using (
    (select treasury_private.can_access_member(member_device_id))
    or
    (select treasury_private.is_own_member(member_device_id))
);

create policy treasury_audit_logs_read_treasurer
on public.treasury_audit_logs
for select
to authenticated
using (
    (select treasury_private.current_treasury_role()) = 'treasurer'
);

-- No direct client-side writes to financial or authorisation tables.
revoke all on public.treasury_accounts from anon, authenticated;
revoke all on public.treasury_receipt_counters from anon, authenticated;
revoke all on public.treasury_contributions from anon, authenticated;
revoke all on public.treasury_audit_logs from anon, authenticated;

-- SELECT is granted explicitly; RLS still determines which rows are visible.
grant select on public.treasury_accounts to authenticated;
grant select on public.treasury_contributions to authenticated;
grant select on public.treasury_audit_logs to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Treasurer-only appointment/deactivation RPC
--    Vice Treasurer and Atumiki appointment authority is intentionally not
--    granted in this first draft; only the Treasurer manages assignments.
--    The first Treasurer must be provisioned out-of-band by a trusted admin.
-- ---------------------------------------------------------------------------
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

    if p_display_name is null or char_length(btrim(p_display_name)) not between 2 and 120 then
        raise exception 'Display name must contain between 2 and 120 characters';
    end if;

    if p_role is null or p_role not in ('vice_treasurer','atumiki') then
        raise exception 'Only Vice Treasurer and Atumiki accounts may be assigned here';
    end if;

    if exists (
        select 1 from public.treasury_accounts ta
        where ta.user_id = p_user_id and ta.role = 'treasurer'
    ) then
        raise exception 'The Treasurer account cannot be reassigned through this function';
    end if;

    if p_role = 'atumiki'
       and p_section not in (
            'A1','A2','A3','B1','B2','B3','C1','C2',
            'D1','D2','D3','E1','E2','F1','F2','F3'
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

create or replace function public.treasury_deactivate_officer(
    p_user_id uuid,
    p_reason text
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

    if p_user_id = v_actor then
        raise exception 'The active Treasurer cannot deactivate their own account';
    end if;

    select to_jsonb(ta) into v_old
    from public.treasury_accounts as ta
    where ta.user_id = p_user_id
      and ta.is_active = true
    for update;

    if v_old is null then
        raise exception 'Active Treasury account not found';
    end if;

    if (v_old ->> 'role') = 'treasurer' then
        raise exception 'The Treasurer account cannot be deactivated through this function';
    end if;

    update public.treasury_accounts
       set is_active = false,
           deactivated_at = now(),
           updated_at = now()
     where user_id = p_user_id;

    insert into public.treasury_audit_logs (
        actor_id, event_type, target_type, target_id, reason, details
    )
    values (
        v_actor, 'officer_deactivated', 'treasury_account', p_user_id::text,
        nullif(btrim(p_reason), ''),
        jsonb_build_object('before', v_old, 'after', jsonb_build_object('is_active', false))
    );
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Safe section member lookup: returns only the fields Atumiki need.
--    Does not grant Atumiki broad SELECT access to public.members.
-- ---------------------------------------------------------------------------
create or replace function public.treasury_list_section_members()
returns table (
    device_id text,
    member_name text,
    section text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_role text := treasury_private.current_treasury_role();
    v_section text;
begin
    if v_role is null then
        raise exception 'Active Treasury account required' using errcode = '42501';
    end if;

    if v_role = 'atumiki' then
        select ta.section into v_section
        from public.treasury_accounts as ta
        where ta.user_id = auth.uid() and ta.is_active = true;

        return query
        select m.device_id, m.name, m.section
        from public.members as m
        where m.section = v_section
        order by m.name;
    else
        return query
        select m.device_id, m.name, m.section
        from public.members as m
        order by m.section, m.name;
    end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. Manual contribution entry: verification and receipt happen atomically.
--    This RPC is for cash/bank/other contributions already physically received.
--    Mobile money is deliberately excluded until a provider's server-side
--    verification/webhook contract is selected and implemented.
-- ---------------------------------------------------------------------------
create or replace function public.treasury_record_manual_contribution(
    p_member_device_id text,
    p_category text,
    p_amount numeric,
    p_payment_method text,
    p_contribution_date date default current_date,
    p_tithe_year integer default null,
    p_tithe_month integer default null
)
returns table (
    contribution_id uuid,
    receipt_number text,
    verified_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor uuid := auth.uid();
    v_role text := treasury_private.current_treasury_role();
    v_receipt_year integer := extract(year from (now() at time zone 'Africa/Lusaka'))::integer;
    v_next_number bigint;
    v_receipt text;
    v_contribution_id uuid;
    v_verified_at timestamptz := now();
    v_member_section text;
begin
    if v_actor is null or v_role is null then
        raise exception 'Active Treasury account required' using errcode = '42501';
    end if;

    if p_category not in (
        'tithe','offering','thanksgiving','special_contribution','other'
    ) then
        raise exception 'Invalid contribution category';
    end if;

    if p_payment_method not in ('cash','bank_transfer','other') then
        raise exception 'This function only records confirmed manual contributions';
    end if;

    if p_amount is null or p_amount <= 0 then
        raise exception 'Contribution amount must be greater than zero';
    end if;

    select m.section into v_member_section
    from public.members as m
    where m.device_id = p_member_device_id;

    if v_member_section is null then
        raise exception 'Member not found';
    end if;

    if v_role = 'atumiki' then
        if not exists (
            select 1 from public.treasury_accounts as ta
            where ta.user_id = v_actor
              and ta.is_active = true
              and ta.role = 'atumiki'
              and ta.section = v_member_section
        ) then
            raise exception 'Atumiki may only record contributions for their assigned section'
                using errcode = '42501';
        end if;
    elsif v_role not in ('treasurer','vice_treasurer') then
        raise exception 'Treasury permission required' using errcode = '42501';
    end if;

    if p_category = 'tithe' then
        if p_tithe_year is null or p_tithe_year not between 2000 and 2200
           or p_tithe_month is null or p_tithe_month not between 1 and 12 then
            raise exception 'A valid tithe year and month are required';
        end if;
    elsif p_tithe_year is not null or p_tithe_month is not null then
        raise exception 'Tithe period can only be supplied for tithe contributions';
    end if;

    insert into public.treasury_receipt_counters (receipt_year, last_number)
    values (v_receipt_year, 1)
    on conflict (receipt_year) do update
       set last_number = public.treasury_receipt_counters.last_number + 1
    returning last_number into v_next_number;

    v_receipt := 'RCZK-' || v_receipt_year::text || '-' ||
                 lpad(v_next_number::text, 6, '0');

    insert into public.treasury_contributions (
        member_device_id, category, amount, currency,
        contribution_date, received_at, payment_method, entry_source,
        tithe_year, tithe_month, receipt_number,
        recorded_by, verified_by, verified_at
    )
    values (
        p_member_device_id, p_category, p_amount, 'ZMW',
        coalesce(p_contribution_date, current_date), v_verified_at,
        p_payment_method, 'manual',
        case when p_category = 'tithe' then p_tithe_year else null end,
        case when p_category = 'tithe' then p_tithe_month else null end,
        v_receipt, v_actor, v_actor, v_verified_at
    )
    returning id into v_contribution_id;

    insert into public.treasury_audit_logs (
        actor_id, event_type, target_type, target_id, details
    )
    values (
        v_actor, 'manual_contribution_verified', 'treasury_contribution',
        v_contribution_id::text,
        jsonb_build_object(
            'member_device_id', p_member_device_id,
            'category', p_category,
            'amount', p_amount,
            'currency', 'ZMW',
            'payment_method', p_payment_method,
            'contribution_date', coalesce(p_contribution_date, current_date),
            'tithe_year', case when p_category = 'tithe' then p_tithe_year else null end,
            'tithe_month', case when p_category = 'tithe' then p_tithe_month else null end,
            'receipt_number', v_receipt
        )
    );

    return query select v_contribution_id, v_receipt, v_verified_at;
end;
$$;

-- ---------------------------------------------------------------------------
-- 9. Derived digital tithe card: twelve months, no minimum amount.
--    A month is verified if at least one verified tithe contribution exists.
--    Every contribution remains a separate ledger row and receipt.
-- ---------------------------------------------------------------------------
create or replace function public.treasury_get_tithe_card(
    p_member_device_id text,
    p_year integer
)
returns table (
    month_number integer,
    is_verified boolean,
    verified_contribution_count bigint,
    verified_total numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
    if auth.uid() is null then
        raise exception 'Authentication required' using errcode = '42501';
    end if;

    if p_year not between 2000 and 2200 then
        raise exception 'Invalid year';
    end if;

    if not treasury_private.can_access_member(p_member_device_id)
       and not treasury_private.is_own_member(p_member_device_id) then
        raise exception 'You are not authorised to view this tithe card'
            using errcode = '42501';
    end if;

    return query
    select
        months.month_number,
        (count(c.id) > 0) as is_verified,
        count(c.id) as verified_contribution_count,
        coalesce(sum(c.amount), 0)::numeric as verified_total
    from generate_series(1, 12) as months(month_number)
    left join public.treasury_contributions as c
      on c.member_device_id = p_member_device_id
     and c.category = 'tithe'
     and c.tithe_year = p_year
     and c.tithe_month = months.month_number
    group by months.month_number
    order by months.month_number;
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. Receipt detail lookup. Only the member or authorised Treasury officer
--     for that member's section can retrieve the canonical receipt data.
-- ---------------------------------------------------------------------------
create or replace function public.treasury_get_receipt(p_contribution_id uuid)
returns table (
    receipt_number text,
    member_name text,
    member_section text,
    category text,
    amount numeric,
    currency text,
    contribution_date date,
    received_at timestamptz,
    payment_method text,
    verified_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_member_device_id text;
begin
    select c.member_device_id into v_member_device_id
    from public.treasury_contributions as c
    where c.id = p_contribution_id;

    if v_member_device_id is null then
        raise exception 'Receipt not found';
    end if;

    if not treasury_private.can_access_member(v_member_device_id)
       and not treasury_private.is_own_member(v_member_device_id) then
        raise exception 'You are not authorised to view this receipt'
            using errcode = '42501';
    end if;

    return query
    select
        c.receipt_number, m.name, m.section, c.category, c.amount,
        c.currency, c.contribution_date, c.received_at,
        c.payment_method, c.verified_at
    from public.treasury_contributions as c
    join public.members as m on m.device_id = c.member_device_id
    where c.id = p_contribution_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. RPC permissions
-- ---------------------------------------------------------------------------
revoke all on function public.treasury_assign_officer(uuid,text,text,text) from public, anon;
revoke all on function public.treasury_deactivate_officer(uuid,text) from public, anon;
revoke all on function public.treasury_list_section_members() from public, anon;
revoke all on function public.treasury_record_manual_contribution(text,text,numeric,text,date,integer,integer) from public, anon;
revoke all on function public.treasury_get_tithe_card(text,integer) from public, anon;
revoke all on function public.treasury_get_receipt(uuid) from public, anon;

grant execute on function public.treasury_assign_officer(uuid,text,text,text) to authenticated;
grant execute on function public.treasury_deactivate_officer(uuid,text) to authenticated;
grant execute on function public.treasury_list_section_members() to authenticated;
grant execute on function public.treasury_record_manual_contribution(text,text,numeric,text,date,integer,integer) to authenticated;
grant execute on function public.treasury_get_tithe_card(text,integer) to authenticated;
grant execute on function public.treasury_get_receipt(uuid) to authenticated;

commit;

-- ---------------------------------------------------------------------------
-- FIRST TREASURER BOOTSTRAP — RUN SEPARATELY AFTER THE SCRIPT SUCCEEDS
-- ---------------------------------------------------------------------------
-- 1. Find the intended Treasurer's Auth UUID (use their exact login email):
--    select id, email from auth.users where lower(email) = lower('TREASURER_EMAIL');
-- 2. Then run this INSERT, replacing the placeholders with the verified values:
--
--    insert into public.treasury_accounts
--        (user_id, role, section, display_name, is_active, appointed_by)
--    values
--        ('AUTH_USER_UUID', 'treasurer', null, 'TREASURER_DISPLAY_NAME', true, null);
--
--    The first Treasurer is the trusted initial appointment, so appointed_by is NULL.
--    Never use a user-supplied profile/metadata role to bootstrap Treasury access.
--    Do not share the Auth UUID or run this for an unverified account.

-- ---------------------------------------------------------------------------
-- POST-DEPLOYMENT CHECKS — run after bootstrap, using real test Auth users/JWTs.
-- 1. Confirm exactly the 16 allowed congregation sections.
-- 2. Confirm no existing members, Secretariat, media-team, or Admin Dashboard
--    tables, functions or policies were altered.
-- 3. Anonymous users cannot read Treasury tables or execute Treasury RPCs.
-- 4. A member can read only their own contributions, tithe card and receipts.
-- 5. Atumiki can list/read/record only members in their assigned section.
-- 6. Changing member_device_id to a different section is rejected server-side.
-- 7. Treasurer and Vice Treasurer can operate across all sections.
-- 8. Only Treasurer can appoint/deactivate Vice Treasurer and Atumiki.
-- 9. Two concurrent manual records receive distinct receipt numbers.
-- 10. Multiple tithes in one month create multiple ledger rows but one marked month.
-- 11. Any positive amount is accepted; no minimum tithe threshold exists.
-- 12. Application clients cannot update/delete contributions or audit rows.
-- 13. Deactivated officers lose access while financial history remains intact.
-- 14. Test backup export and restore before any real financial data is entered.
-- 15. Mobile money is not active in this phase; do not accept it through this RPC.
