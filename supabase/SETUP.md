# RCZ - KANYAMA Supabase setup

## Create the project

1. Open [supabase.com](https://supabase.com) and create an account or sign in.
2. Select **New project**.
3. Name it `rcz-kanyama`.
4. Choose a strong database password and keep it somewhere safe.
5. Select the nearest region and create the project.
6. Wait until the project is ready.

## Run the database scripts

For a brand-new project:

1. Open the project dashboard.
2. Select **SQL Editor**.
3. Choose **New query**.
4. Copy everything from [`schema.sql`](./schema.sql) into the editor.
5. Select **Run**.
6. Run [`add_media_history_notice_reads.sql`](./add_media_history_notice_reads.sql)
   the same way.
7. Run [`add_guest_sessions.sql`](./add_guest_sessions.sql) the same way.
8. Run [`protect_member_registration.sql`](./protect_member_registration.sql)
   the same way.
9. Run [`member_recovery.sql`](./member_recovery.sql) the same way.

For the existing live project, run these scripts in order:

1. [`add_media_history_notice_reads.sql`](./add_media_history_notice_reads.sql)
2. [`add_guest_sessions.sql`](./add_guest_sessions.sql)
3. [`protect_member_registration.sql`](./protect_member_registration.sql)
4. [`member_recovery.sql`](./member_recovery.sql)

The congregation uses exactly 16 valid section codes:
`A1`–`A3`, `B1`–`B3`, `C1`–`C2`, `D1`–`D3`, `E1`–`E2` and `F1`–`F3`.
For an existing project, first verify that the Treasury foundation is present,
then review and run these as **two separate scripts**, in this order:

1. [`correct_congregation_sections.sql`](./correct_congregation_sections.sql)
   aligns the member and Treasury-account constraints and replaces the
   deployed officer-assignment RPC, which was verified to still accept retired
   section codes.
   Its preflight stops if any existing member or Treasury account has an
   invalid section; review those rows before retrying.
2. [`update_treasury_application_section.sql`](./update_treasury_application_section.sql)
   updates the existing `register_treasury_application()` trigger function.
   Run it before accepting new Treasury applications. It validates an
   Atumiki's requested section and writes it to the existing
   `treasury_applications.assigned_section` column; it adds no column or
   trigger. Its preflight verifies the existing Auth trigger is attached to
   that exact function and that `treasury_applications.user_id` has a usable
   unique constraint or index for `ON CONFLICT`.

Review the live columns, named constraints, trigger binding, and deployed
function definitions before running either script. Each script has its own
transaction and preflight; do not combine them or rerun the one-time Treasury
foundation. These scripts have not been applied by this repository change.
Existing pending Atumiki applications with no assigned section cannot recover
the earlier request; the System Admin must choose the final section when
approving.

Do not run [`rcz_kanyama_treasury_phase1.sql`](./rcz_kanyama_treasury_phase1.sql)
again if the Treasury tables already exist. That foundation script is
intentionally one-time and is not idempotent.
The original Media Team / congregation-history migration reported as applied,
but the live API returned `PGRST205` for `media_team_accounts`,
`church_history_entries` and `church_history_photos`. The corrective script is
idempotent: it creates missing objects, adds missing columns, and never drops a
table or deletes archive data. It also creates the private `church-history`
bucket, notice read receipts and two additive sermon columns.

`schema.sql` describes `church_notices.id` as `bigint`, but the live table uses
UUID ids. Notice receipts therefore store the id as text, and the RPCs validate
the notice instead of relying on a foreign key.

The base script creates the member list, sermon list, notices, Secretariat
access table, and the public `notice-photos` storage bucket. Notice photos are
uploaded with an expiry timestamp and the Secretariat dashboard removes expired
files when it is opened.

The guest migration creates a private `guest_sessions` table separate from
`members`; guests are never inserted into the congregation member list. It also
keeps the existing app/schema section codes compatible. Run it before enabling
guest entry in a deployment.
Enable anonymous sign-in under **Authentication > Sign In / Providers** in the
Supabase dashboard; guest entry uses a Supabase anonymous auth identity.

The member-registration migration prevents direct client table writes and
blocks a new device from creating an exact duplicate name/phone/section record.
It deliberately does not auto-merge or transfer an existing membership: those
matches require Secretariat verification because this app does not verify phone
ownership. Before reconciliation, review possible duplicates manually:

```sql
select
  lower(btrim(name)) as normalized_name,
  regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g') as normalized_phone,
  section,
  count(*) as record_count,
  array_agg(device_id order by registered_at) as device_ids
from public.members
group by 1, 2, 3
having count(*) > 1
order by record_count desc, normalized_name;
```

Do not merge records solely from this query; verify each person with the
Secretariat first.

The member-recovery migration adds a protected Secretariat review queue. This
app never sends SMS or WhatsApp one-time codes and does not require a paid
verification provider. When the app cannot reconnect an existing member from
the current device, it submits a recovery request using the member's full name,
phone and section. Possible matches, ambiguous duplicate matches, and changed
phone numbers stay as guests until an active Secretariat member reviews the
request and reconnects the correct existing row. Approval updates the linked
app identity only; it does not change the member ID, section, registration date
or giving history. A Secretariat member can also explicitly approve a genuinely
new person when the submitted details resemble an existing record.

Recovery matching recognises a normalised name and phone match regardless of
section (so a member who moved section can still be reviewed), while retaining
the existing auth-identity, device-id and name+section paths. The review
`register_new` duplicate guard also treats name+phone as an exact match across
sections. Apply the updated [`member_recovery.sql`](./member_recovery.sql) to
the live project transactionally before relying on cross-section recovery
matches; it only replaces the recovery functions and adds no table or data.

`public.register_member` never sends an ordinary new member into Secretariat
review. Name+section resemblance and reuse of a local device id are not treated
as proof of an existing member. Only a match on both normalised name and phone
is reported back as `existing_member_found`; the app then lets the person choose
between **Request account recovery** and **Register as new**. Choosing recovery
does not change any member row. Choosing new registration creates a separate row
only after that explicit confirmation and never reuses another identity's
`device_id`. Existing duplicate member rows are never automatically deleted or
merged.


Automatic Bible downloads use the `bibles` Storage bucket and its `catalog.json`
file. The catalog should contain only supported translations with a package path
and SHA-256 digest; the app ignores incomplete or unavailable entries. Keep the
World English Bible, King James Version, American Standard Version and AllBible
packages there if they are intended for users to download. Automatic-download
and Wi-Fi preferences are available at **More > Media Preferences**.

## Secretariat approval

After a Secretariat member registers in the app, an administrator must approve
that account in **Table Editor > secretariat_accounts** by setting `role` to
`SEC` or `VSEC` and `is_active` to `true`. The account's `user_id` is the
matching user ID from **Authentication > Users**.

The public notices page only reads published notices. Only active Secretariat
accounts can create, edit, delete notices, or upload/delete notice photos.

## Media Team approval

Media Team registration sets `requested_role = MEDIA` in the user's metadata.
The `create_media_team_account` trigger creates a row in
`media_team_accounts` with `is_active = false`. Authorisation always uses that
active row, never the person's name.

After registration, approve the account in **Table Editor >
media_team_accounts** by setting `is_active` to `true`. Until then, the app
shows a pending-approval message and signs the user out.

Approved Media Team members can manage the separate Kanyama Congregation
History archive: create, edit, delete, publish, unpublish and preview records,
upload a cover photograph and up to 20 ordered gallery photographs with
captions. The `church-history` bucket is private, so members see short-lived
signed URLs. Drafts and draft photographs are never visible to ordinary
members.

## Treasury

The app's Treasury screens depend on
[`rcz_kanyama_treasury_phase1.sql`](./rcz_kanyama_treasury_phase1.sql) and its
secured Treasury RPCs. The script is intentionally one-time and must not be
run again if its Treasury tables already exist. Review its final section for
the trusted, out-of-band first-Treasurer provisioning procedure; the officer
management RPC is Treasurer-only, so the first active Treasurer must be
provisioned by a trusted administrator.

The existing-project execution order above applies after the Treasury
foundation is present. The correction script validates existing member and
officer assignments, then enforces the app's exact 16-section list. It does
not repair or delete records with invalid assignments.

After the Treasury foundation and section/application corrections are
installed, [`fix_treasury_admin_dashboard_coalesce.sql`](./fix_treasury_admin_dashboard_coalesce.sql)
repairs the owner-only application-list RPC if its preflight confirms the known
broken `pg_catalog.coalesce` definition. It changes no data, grants, or
policies. Run it only after reviewing the deployed function and its preflight.
[`add_treasury_admin_finance.sql`](./add_treasury_admin_finance.sql) adds
read-only, owner-guarded reporting RPCs for verified contribution summaries
and filtered receipt history. It reads the immutable ledger and changes no
financial rows or RLS policies. Review and apply this script manually after
the Treasury foundation; do not rerun it if either reporting RPC already
exists.

For an existing Treasury deployment, keep the scripts separate and use this
order: `correct_congregation_sections.sql`,
`update_treasury_application_section.sql`,
`fix_treasury_admin_dashboard_coalesce.sql`, then
`add_treasury_admin_finance.sql`. The last two are independent additions
after the corrected Treasury foundation; run each only after its own preflight
and live-definition review succeeds.

Treasury applicants use the existing Supabase email/password Auth flow and
must be approved before they receive an active Treasury account. The deployed
System Admin RPCs were inspected read-only: `admin_list_treasury_applications()`
returns application identity/contact fields, requested role, assigned section,
status, linked-account activity, and review timestamps/reason;
`admin_approve_treasury_application(p_user_id, p_section)` activates the
account and sets the final section; and
`admin_reject_treasury_application(p_user_id, p_reason)` rejects the pending
application. The list RPC joins applications to officer accounts; they remain
separate records. The registration trigger previously ignored the requested
section, so apply the update migration before relying on this field.

Treasury authentication uses its own client and persistent storage key. It
does not replace or sign out the app's member/guest session. Leaving the
Treasury dashboard signs out only the isolated Treasury session.

Only already-received manual cash, bank-transfer and other contributions can
be entered in this phase. Mobile-money verification, ledger corrections and
reversals are not implemented. PDF receipts are generated on demand from the
verified receipt RPC response; no additional Supabase secret or environment
variable is required.

## Notice read receipts

Read state is stored immediately on each device with SharedPreferences, so the
unread badge works offline and survives restarts. A best-effort receipt is also
sent with the existing member `device_id`. The receipt is optional: if the RPC
is unavailable, the local badge still works and the app does not claim the
receipt was saved remotely.

## Member registration, sign-in and recovery

The app does not use SMS or WhatsApp one-time codes.

- A registered member stays signed in across app restarts. The saved Supabase
  Auth session is restored before the first screen is routed, so a member with
  a cached profile is never sent back to onboarding or silently made a guest.
  Temporary network failures and expired tokens leave the cached member signed
  in; the app retries quietly in the background and only signs out when the
  person chooses **Sign out**.
- **New member registration** reuses the current secure app session (or creates
  one anonymous identity when none exists), calls `register_member`, and links
  `members.auth_user_id`. No Secretariat approval is needed in that flow, and it
  never calls `request_member_recovery`. Success is shown only after both the
  Auth session and the member link exist. Retrying after a partial failure
  reuses the same `device_id`, so duplicate member or Auth records are not
  created. If another member row already owns the local device id, the RPC
  returns `device_in_use`; the app generates a fresh id and retries once instead
  of touching the other record.
- **Existing-account recovery** is separate. `register_member` reports
  `existing_member_found` only when both the normalised name and phone match a
  stored member. The app then explains the match and lets the person explicitly
  choose **Request account recovery** or **Register as new**. Only the recovery
  choice calls `request_member_recovery` and queues a Secretariat review. The
  new-registration choice is a deliberate confirmation for a false match (for
  example a shared phone) and creates a separate record; existing member details
  and giving history are never changed. A legacy server status
  (`MEMBER_VERIFICATION_REQUIRED` / `MEMBER_SECRETARIAT_REVIEW`) is still
  recognised until the updated SQL is applied.
- Converting from guest to member reuses the guest's authenticated identity and
  keeps their on-device data; it does not start a second anonymous session.

The updated `register_member` signature is
`register_member(p_device_id, p_name, p_phone, p_section, p_app_version,
p_confirm_new_member)`. Re-run `member_recovery.sql` to apply it; the app falls
back to the previous five-argument signature until then, but the updated SQL is
required for the new-member behaviour.


## Bundled offline Bible

The NIV is shipped inside the app at `assets/bibles/niv.zip` (66 books, 1,189
chapters, 31,103 verses; about 1.9 MB compressed). It is imported into the
on-device Sembast/IndexedDB library on first open, so Bible reading works
offline immediately and requires no Supabase Storage bucket, catalogue row or
download. The NIV cannot be removed from the app.

Other translations still use the optional catalogue and storage package flow.
Their packages, catalogue rows and SHA-256 values are unchanged. Rebuild the
bundled asset only from the supplied source archive with:

```text
python tool/build_bundled_niv.py
```

The source NIV text is preserved exactly, including the 16 verses that the
supplied dataset leaves empty. The reader labels those verses as not included
rather than inventing text.

## Secretariat registration trigger

The Secretariat access section now relies on a database trigger to create a
pending application row when a new Auth user registers with `requested_role`
of `SEC` or `VSEC`. Run `add_secretariat_registration.sql` after the admin
migration to enable this. Until then, Secretariat registrations will not
create an application record and login will report "No membership
application was found".

The project includes
[`functions/sync-youtube-sermons/index.ts`](./functions/sync-youtube-sermons/index.ts).
It resolves the public channel id, reads YouTube's Atom RSS feed for real
publication timestamps, and best-effort reads the channel streams page for live
and upcoming services. It upserts up to 25 videos into `public.sermons`.

Deploy it from the Supabase CLI:

```text
supabase functions deploy sync-youtube-sermons
```

The function uses Supabase's built-in `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY` secrets automatically. After deployment, opening
the Sermons tab syncs the channel before loading the list, and the app refreshes
every ten minutes while it is open.

Until the updated function is deployed, existing rows keep their previous
`published_at` values (currently null), so the repaired ordering is not visible
yet. The app still sorts null dates safely and never treats database creation
time as a real YouTube publication date when dated rows exist.

## Values needed for the app

Open **Project Settings > API** and copy only:

- **Project URL**
- **Publishable key** (or the legacy `anon` key if that is what the dashboard shows)

Never share the `service_role` key. Do not put it in the Flutter app.
