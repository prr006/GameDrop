-- GameDrop schema, part 3: convenience view for the app's home feed.
-- Only eligible offers are exposed; expired rows remain queryable for history.

create or replace view public.active_offers as
    select
        fingerprint, store, title, claim_url, cover_url, description,
        starts_at, ends_at, status, verification_status, verification_source,
        discovered_at, source
    from public.offers
    where status in ('active', 'upcoming')
      and verification_status <> 'failed'
    order by
        case status when 'upcoming' then 1 else 0 end,
        ends_at asc nulls last,
        discovered_at desc;

create or replace view public.expired_offers as
    select
        fingerprint, store, title, claim_url, cover_url,
        starts_at, ends_at, status, verification_status,
        discovered_at, source
    from public.offers
    where status = 'expired'
    order by ends_at desc nulls last;
