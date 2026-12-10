-- Keep guest identities separate from congregation member records.
create table if not exists public.guest_sessions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  converted_at timestamptz
);

alter table public.guest_sessions enable row level security;

drop policy if exists "Guests may read their own session" on public.guest_sessions;
create policy "Guests may read their own session"
on public.guest_sessions
for select
to authenticated
using (user_id = auth.uid());

drop policy if exists "Guests may create their own session" on public.guest_sessions;
create policy "Guests may create their own session"
on public.guest_sessions
for insert
to authenticated
with check (user_id = auth.uid());

drop policy if exists "Guests may update their own session" on public.guest_sessions;
create policy "Guests may update their own session"
on public.guest_sessions
for update
to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

revoke all on public.guest_sessions from public, anon;
grant select, insert, update on public.guest_sessions to authenticated;

-- Retain all section codes already supported by either the app or prior schema.
alter table public.members
  drop constraint if exists members_section_check;

alter table public.members
  add constraint members_section_check
  check (section in (
    'A1','A2','A3','B1','B2','B3','C1','C2','C3',
    'D1','D2','D3','E1','E2','F1','F2','F3'
  )) not valid;

notify pgrst, 'reload schema';
