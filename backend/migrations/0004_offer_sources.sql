-- GameDrop schema, part 4: multi-source discovery columns.
-- Additive migration; safe to apply on top of 0001-0003.

alter table public.offers
    add column if not exists last_checked_at timestamptz,
    add column if not exists source_url text,
    add column if not exists discovery_sources jsonb not null default '[]'::jsonb,
    add column if not exists mystery boolean not null default false;

comment on column public.offers.source_url is
    'Original discovery-source page (attribution), e.g. the IsThereAnyDeal giveaway page';
comment on column public.offers.discovery_sources is
    'Every discovery source that reported this offer, e.g. ["epic","isthereanydeal"]';
comment on column public.offers.mystery is
    'True while the official store hides the real title (mystery giveaways)';
