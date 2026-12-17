-- Repair the owner-only Treasury application list RPC.
-- The live definition was read-only inspected and calls
-- pg_catalog.coalesce(t.is_active, FALSE), which PostgreSQL cannot resolve:
-- COALESCE is SQL syntax and must not be schema-qualified.
--
-- This transaction replaces only the existing RPC body. It does not modify
-- tables, policies, grants, application rows, or financial records.

begin;

do $$
declare
    v_function oid;
    v_definition text;
    v_result text;
    v_is_security_definer boolean;
begin
    v_function := pg_catalog.to_regprocedure(
        'public.admin_list_treasury_applications()'
    );

    if v_function is null then
        raise exception
            'Expected public.admin_list_treasury_applications() was not found; stopping.';
    end if;

    select pg_catalog.pg_get_functiondef(p.oid),
           pg_catalog.pg_get_function_result(p.oid),
           p.prosecdef
      into v_definition, v_result, v_is_security_definer
      from pg_catalog.pg_proc as p
     where p.oid = v_function;

    if v_result <> 'TABLE(user_id uuid, display_name text, email text, phone text, requested_role text, assigned_section text, status text, is_active boolean, created_at timestamp with time zone, updated_at timestamp with time zone, reviewed_by uuid, reviewed_at timestamp with time zone, rejection_reason text)' then
        raise exception
            'The existing Treasury application list RPC has an unexpected return shape; inspect before replacing.';
    end if;

    if v_is_security_definer is distinct from true
       or pg_catalog.strpos(
           pg_catalog.lower(v_definition),
           'pg_catalog.coalesce'
       ) = 0
       or pg_catalog.strpos(
           pg_catalog.lower(v_definition),
           'public.is_owner_admin()'
       ) = 0 then
        raise exception
            'The existing RPC does not match the inspected owner-only broken definition; stopping.';
    end if;
end;
$$;

create or replace function public.admin_list_treasury_applications()
returns table (
    user_id uuid,
    display_name text,
    email text,
    phone text,
    requested_role text,
    assigned_section text,
    status text,
    is_active boolean,
    created_at timestamptz,
    updated_at timestamptz,
    reviewed_by uuid,
    reviewed_at timestamptz,
    rejection_reason text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
    if not public.is_owner_admin() then
        raise exception 'Not authorised' using errcode = '42501';
    end if;

    return query
    select
        a.user_id,
        a.display_name,
        a.email,
        a.phone,
        a.requested_role,
        a.assigned_section,
        a.status,
        coalesce(t.is_active, false),
        a.created_at,
        a.updated_at,
        a.reviewed_by,
        a.reviewed_at,
        a.rejection_reason
    from public.treasury_applications as a
    left join public.treasury_accounts as t
      on t.user_id = a.user_id
    order by
        case when a.status = 'pending' then 0 else 1 end,
        a.created_at desc;
end;
$$;

commit;
