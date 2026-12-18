-- GameDrop schema, part 2: Row Level Security.
-- The Flutter app talks to Supabase with the anon key; the engine uses the
-- service-role key which bypasses RLS.

alter table public.offers enable row level security;
alter table public.devices enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notifications_log enable row level security;
alter table public.engine_runs enable row level security;

-- Anyone (anon key) may READ offers and notification history.
create policy "offers are publicly readable"
    on public.offers for select
    using (true);

create policy "notification history is publicly readable"
    on public.notifications_log for select
    using (true);

create policy "engine runs are publicly readable"
    on public.engine_runs for select
    using (true);

-- The app may register its device and manage its own preferences.
create policy "devices can be registered"
    on public.devices for insert
    with check (true);

create policy "devices can refresh their token"
    on public.devices for update
    using (true)
    with check (true);

create policy "preferences are manageable by devices"
    on public.notification_preferences for insert
    with check (true);

create policy "preferences are readable"
    on public.notification_preferences for select
    using (true);

create policy "preferences are updatable"
    on public.notification_preferences for update
    using (true)
    with check (true);

-- Writes to offers/notifications_log/engine_runs happen only through the
-- service-role key (the engine), which bypasses RLS. No anon insert/update
-- policies are created for those tables on purpose.
