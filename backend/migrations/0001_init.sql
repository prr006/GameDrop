-- GameDrop schema, part 1: core tables.
-- Apply with the Supabase SQL editor or `supabase db push` (see README).

create extension if not exists "pgcrypto";

-- ---------------------------------------------------------------------------
-- offers: one row per unique giveaway (deduped by fingerprint)
-- ---------------------------------------------------------------------------
create table if not exists public.offers (
    fingerprint        text primary key,
    store              text not null check (store in ('epic', 'steam', 'gog')),
    external_id        text not null default '',
    title              text not null,
    claim_url          text not null default '',
    cover_url          text,
    description        text,
    starts_at          timestamptz,
    ends_at            timestamptz,
    status             text not null default 'active'
                       check (status in ('active', 'upcoming', 'expired')),
    qualification_summary text not null default '',
    verification_status   text not null default 'unverified'
                       check (verification_status in ('verified', 'unverified', 'failed')),
    verification_source   text not null default 'none',
    verification_detail   text not null default '',
    verified_at        timestamptz,
    discovered_at      timestamptz not null default now(),
    updated_at         timestamptz not null default now(),
    source             text not null default 'epic'
                       check (source in ('epic', 'steam', 'gog', 'ggdeals')),
    verified           boolean not null default false
);

create index if not exists offers_status_idx on public.offers (status);
create index if not exists offers_store_idx on public.offers (store);
create index if not exists offers_ends_at_idx on public.offers (ends_at);
create index if not exists offers_discovered_idx on public.offers (discovered_at desc);

-- ---------------------------------------------------------------------------
-- devices: phones registered for push notifications
-- ---------------------------------------------------------------------------
create table if not exists public.devices (
    id          uuid primary key default gen_random_uuid(),
    fcm_token   text not null unique,
    platform    text not null default 'android',
    created_at  timestamptz not null default now(),
    updated_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- notification_preferences: per-device, per-store opt-in
-- ---------------------------------------------------------------------------
create table if not exists public.notification_preferences (
    device_id   uuid not null references public.devices (id) on delete cascade,
    store       text not null check (store in ('epic', 'steam', 'gog')),
    enabled     boolean not null default true,
    updated_at  timestamptz not null default now(),
    primary key (device_id, store)
);

-- ---------------------------------------------------------------------------
-- notifications_log: what we dispatched (dedupe_key prevents duplicates)
-- ---------------------------------------------------------------------------
create table if not exists public.notifications_log (
    id           bigserial primary key,
    dedupe_key   text not null unique,
    fingerprint  text not null,
    title        text not null,
    store        text not null,
    claim_url    text not null default '',
    status       text not null default 'skipped',
    detail       text not null default '',
    message_id   text,
    sent_at      timestamptz not null default now(),
    created_at   timestamptz not null default now()
);

create index if not exists notifications_log_sent_idx
    on public.notifications_log (sent_at desc);

-- ---------------------------------------------------------------------------
-- engine_runs: execution history and failure tracking
-- ---------------------------------------------------------------------------
create table if not exists public.engine_runs (
    run_id      text primary key,
    started_at  timestamptz not null,
    finished_at timestamptz,
    status      text not null default 'running'
                check (status in ('running', 'success', 'partial', 'failed')),
    dry_run     boolean not null default false,
    stats       jsonb not null default '[]'::jsonb,
    errors      jsonb not null default '[]'::jsonb,
    created_at  timestamptz not null default now()
);

create index if not exists engine_runs_started_idx
    on public.engine_runs (started_at desc);

-- Keep `updated_at` and `verified` honest on every upsert.
create or replace function public.offers_touch() returns trigger as $$
begin
    new.updated_at = now();
    new.verified = (new.verification_status = 'verified');
    return new;
end;
$$ language plpgsql;

drop trigger if exists offers_touch_trg on public.offers;
create trigger offers_touch_trg
    before insert or update on public.offers
    for each row execute function public.offers_touch();
