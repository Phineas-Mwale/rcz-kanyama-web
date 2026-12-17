-- Read-only Treasury reporting for System Admin.
-- Assumptions: the deployed Treasury foundation has public.treasury_contributions
-- and public.members with the columns checked below; public.is_owner_admin()
-- is the existing owner authorization function. These RPCs do not change
-- financial records, RLS policies, or existing Treasury functions.

begin;

do $$
begin
    if to_regclass('public.treasury_contributions') is null
       or to_regclass('public.members') is null then
        raise exception
            'The Treasury foundation and public.members must exist before installing Admin finance reports.';
    end if;

    if not exists (
        select 1
        from pg_catalog.pg_proc as p
        where p.oid = to_regprocedure('public.is_owner_admin()')
          and p.prorettype = 'boolean'::regtype
    ) then
        raise exception
            'Expected boolean-returning public.is_owner_admin() was not found; stopping.';
    end if;

    if not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'member_device_id' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'category' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'amount' and data_type = 'numeric'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'currency' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'contribution_date' and data_type = 'date'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'received_at'
          and data_type = 'timestamp with time zone'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'payment_method' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'receipt_number' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'verified_at'
          and data_type = 'timestamp with time zone'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'created_at'
          and data_type = 'timestamp with time zone'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_contributions'
          and column_name = 'id' and data_type = 'uuid'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'members'
          and column_name = 'device_id' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'members'
          and column_name = 'name' and data_type = 'text'
    ) or not exists (
        select 1 from information_schema.columns
        where table_schema = 'public'
          and table_name = 'members'
          and column_name = 'section' and data_type = 'text'
    ) then
        raise exception
            'Treasury reporting requires the inspected contribution and member columns; stopping.';
    end if;

    if to_regprocedure('public.admin_treasury_financial_summary()') is not null
       or to_regprocedure(
           'public.admin_list_treasury_contributions(text,date,date,text,integer,integer)'
       ) is not null then
        raise exception
            'Treasury Admin reporting RPCs already exist; refusing to replace them.';
    end if;
end;
$$;

create function public.admin_treasury_financial_summary()
returns table (
    contribution_count bigint,
    total_amount numeric,
    current_month_amount numeric,
    current_year_amount numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_local_date date := pg_catalog.timezone(
        'Africa/Lusaka',
        pg_catalog.now()
    )::date;
    v_month_start date := pg_catalog.date_trunc(
        'month',
        pg_catalog.timezone('Africa/Lusaka', pg_catalog.now())
    )::date;
    v_year_start date := pg_catalog.date_trunc(
        'year',
        pg_catalog.timezone('Africa/Lusaka', pg_catalog.now())
    )::date;
begin
    if auth.uid() is null or not public.is_owner_admin() then
        raise exception 'Not authorised' using errcode = '42501';
    end if;

    return query
    select
        count(*)::bigint,
        coalesce(sum(c.amount), 0)::numeric,
        coalesce(
            sum(c.amount) filter (
                where c.contribution_date >= v_month_start
                  and c.contribution_date <= v_local_date
            ),
            0
        )::numeric,
        coalesce(
            sum(c.amount) filter (
                where c.contribution_date >= v_year_start
                  and c.contribution_date <= v_local_date
            ),
            0
        )::numeric
    from public.treasury_contributions as c;
end;
$$;

create function public.admin_list_treasury_contributions(
    p_category text default null,
    p_from date default null,
    p_to date default null,
    p_search text default null,
    p_limit integer default 50,
    p_offset integer default 0
)
returns table (
    total_count bigint,
    contribution_id uuid,
    member_name text,
    member_section text,
    category text,
    amount numeric,
    currency text,
    contribution_date date,
    received_at timestamptz,
    payment_method text,
    receipt_number text,
    verified_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
    if auth.uid() is null or not public.is_owner_admin() then
        raise exception 'Not authorised' using errcode = '42501';
    end if;

    if p_category is not null
       and p_category not in (
           'tithe',
           'offering',
           'thanksgiving',
           'special_contribution',
           'other'
       ) then
        raise exception 'Invalid Treasury contribution category';
    end if;

    if p_from is not null and p_to is not null and p_from > p_to then
        raise exception 'The start date must not be after the end date';
    end if;

    if p_limit is null or p_limit < 1 or p_limit > 500
       or p_offset is null or p_offset < 0 then
        raise exception 'Invalid Treasury contribution page range';
    end if;

    return query
    select
        count(*) over (),
        c.id,
        m.name,
        m.section,
        c.category,
        c.amount,
        c.currency,
        c.contribution_date,
        c.received_at,
        c.payment_method,
        c.receipt_number,
        c.verified_at
    from public.treasury_contributions as c
    join public.members as m on m.device_id = c.member_device_id
    where (p_category is null or c.category = p_category)
      and (p_from is null or c.contribution_date >= p_from)
      and (p_to is null or c.contribution_date <= p_to)
      and (
          coalesce(pg_catalog.btrim(p_search), '') = ''
          or m.name ilike '%' || pg_catalog.btrim(p_search) || '%'
          or c.receipt_number ilike '%' || pg_catalog.btrim(p_search) || '%'
      )
    order by c.contribution_date desc, c.created_at desc, c.id
    limit p_limit
    offset p_offset;
end;
$$;

revoke all on function public.admin_treasury_financial_summary()
    from public, anon, authenticated;
revoke all on function public.admin_list_treasury_contributions(
    text, date, date, text, integer, integer
) from public, anon, authenticated;

grant execute on function public.admin_treasury_financial_summary()
    to authenticated;
grant execute on function public.admin_list_treasury_contributions(
    text, date, date, text, integer, integer
) to authenticated;

commit;
