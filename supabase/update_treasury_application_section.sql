-- Extend the existing Auth registration trigger to retain an Atumiki
-- applicant's requested section in treasury_applications.assigned_section.
-- Run in Supabase Dashboard > SQL Editor after verifying the preflight checks.
-- This replaces the existing trigger function; it creates no new trigger,
-- column, table, or approval RPC.
--
-- Assumptions: public.treasury_applications already has the columns written
-- below, assigned_section is text with the deployed 16-section check, and
-- user_id is unique for the ON CONFLICT clause. The existing AFTER INSERT
-- row trigger on auth.users is attached to public.register_treasury_application()
-- with the no-argument trigger-function signature. CREATE OR REPLACE preserves
-- that trigger binding and the function owner/ACL, but replaces the function
-- body. This migration does not backfill existing applications.

begin;

do $$
begin
    if not exists (
        select 1
        from information_schema.columns
        where table_schema = 'public'
          and table_name = 'treasury_applications'
          and column_name = 'assigned_section'
          and data_type = 'text'
    ) then
        raise exception
            'treasury_applications.assigned_section text was not found; stopping.';
    end if;

    if exists (
        select required.column_name
        from (values
            ('user_id'),
            ('display_name'),
            ('email'),
            ('phone'),
            ('requested_role'),
            ('status')
        ) as required(column_name)
        where not exists (
            select 1
            from information_schema.columns
            where table_schema = 'public'
              and table_name = 'treasury_applications'
              and column_name = required.column_name
        )
    ) then
        raise exception
            'treasury_applications is missing a column used by the registration trigger; stopping.';
    end if;

    if not exists (
        select 1
        from pg_catalog.pg_index as i
        where i.indrelid = 'public.treasury_applications'::regclass
          and i.indisunique
          and i.indisvalid
          and i.indisready
          and i.indpred is null
          and i.indexprs is null
          and i.indnkeyatts = 1
          and i.indkey[0] = (
              select a.attnum
              from pg_catalog.pg_attribute as a
              where a.attrelid = i.indrelid
                and a.attname = 'user_id'
                and not a.attisdropped
          )
          and not exists (
              select 1
              from pg_catalog.pg_constraint as c
              where c.conindid = i.indexrelid
                and c.contype in ('p', 'u')
                and c.condeferrable
          )
    ) then
        raise exception
            'treasury_applications.user_id must have a non-deferrable UNIQUE constraint or unique index for ON CONFLICT (user_id); no constraint or index was added.';
    end if;

    if not exists (
        select 1
        from pg_catalog.pg_trigger as t
        join pg_catalog.pg_class as c
          on c.oid = t.tgrelid
        join pg_catalog.pg_namespace as n
          on n.oid = c.relnamespace
        where n.nspname = 'auth'
          and c.relname = 'users'
          and t.tgname = 'on_auth_user_created_treasury'
          and not t.tgisinternal
          and t.tgfoid = pg_catalog.to_regprocedure(
              'public.register_treasury_application()'
          )
          and (t.tgtype & 1) = 1
          and (t.tgtype & 2) = 0
          and (t.tgtype & 4) = 4
    ) then
        raise exception
            'Expected AFTER INSERT row trigger is not attached to public.register_treasury_application(); stopping.';
    end if;

    if exists (
        select 1
        from public.treasury_applications
        where assigned_section is not null
          and assigned_section not in (
              'A1','A2','A3','B1','B2','B3','C1','C2',
              'D1','D2','D3','E1','E2','F1','F2','F3'
          )
    ) then
        raise exception
            'Found Treasury applications with invalid assigned sections; review before applying.';
    end if;
end;
$$;

create or replace function public.register_treasury_application()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_role text;
    v_name text;
    v_section text;
begin
    v_role := pg_catalog.lower(
        coalesce(
            new.raw_user_meta_data ->> 'requested_treasury_role',
            ''
        )
    );

    if v_role in ('treasurer', 'vice_treasurer', 'atumiki') then
        v_name := coalesce(
            nullif(pg_catalog.btrim(
                new.raw_user_meta_data ->> 'full_name'
            ), ''),
            nullif(pg_catalog.split_part(
                coalesce(new.email, ''),
                '@',
                1
            ), ''),
            'Treasury Applicant'
        );

        if v_role = 'atumiki' then
            v_section := pg_catalog.upper(pg_catalog.btrim(
                coalesce(
                    new.raw_user_meta_data ->> 'requested_treasury_section',
                    ''
                )
            ));

            if v_section not in (
                'A1','A2','A3','B1','B2','B3','C1','C2',
                'D1','D2','D3','E1','E2','F1','F2','F3'
            ) then
                raise exception
                    'A valid requested section is required for Atumiki';
            end if;
        else
            v_section := null;
        end if;

        insert into public.treasury_applications (
            user_id,
            display_name,
            email,
            phone,
            requested_role,
            assigned_section,
            status
        )
        values (
            new.id,
            v_name,
            new.email,
            new.raw_user_meta_data ->> 'contact_phone',
            v_role,
            v_section,
            'pending'
        )
        on conflict (user_id) do nothing;
    end if;

    return new;
end;
$$;

commit;
