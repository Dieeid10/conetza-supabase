-- 1-landing-demo · T1: waitlist, anonymous events and per-IP rate limit hits.
-- None of these tables is reachable by `anon` or `authenticated`: they are written only
-- through `join_waitlist` and `log_event`, executable by `service_role` (D16).
-- No column stores an IP address: `rate_limit_hits` keeps only a daily-rotating hash.

create table public.waitlist (
  id               bigint generated always as identity primary key,
  email            text not null check (char_length(email) <= 254),
  email_normalized text generated always as (lower(btrim(email))) stored,
  role             text not null check (role in ('streamer', 'vtuber', 'artist', 'editor', 'widgets', 'viewer')),
  twitch_login     text check (twitch_login ~ '^[A-Za-z0-9_]{4,25}$'),
  reason           text not null check (reason in ('lista_espera', 'reclamar_canal')),
  consent_at       timestamptz not null,
  policy_version   date not null,  -- effective date of the accepted privacy policy (AC-3.3)
  created_at       timestamptz not null default now(),
  constraint waitlist_email_reason_key unique (email_normalized, reason),  -- AC-2.6, AC-8.6
  constraint waitlist_claim_requires_twitch_login
    check (reason <> 'reclamar_canal' or twitch_login is not null)          -- AC-8.5
);

comment on table public.waitlist is
  'Waitlist sign-ups (1-landing-demo). At most one row per email and reason. Written only by join_waitlist.';

create table public.events (
  id         bigint generated always as identity primary key,
  name       text not null check (name in ('visit', 'search', 'click')),
  props      jsonb not null default '{}',
  created_at timestamptz not null default now()
);

comment on table public.events is
  'Anonymous usage events (1-landing-demo). Written only by log_event.';

create table public.rate_limit_hits (
  bucket  text not null check (bucket in ('waitlist', 'events')),
  ip_hash text not null,
  hit_at  timestamptz not null default now()
);

create index rate_limit_hits_bucket_ip_hash_hit_at_idx
  on public.rate_limit_hits (bucket, ip_hash, hit_at);

comment on table public.rate_limit_hits is
  'Per-IP rate limit hits (hash and time only, unrelated to waitlist or events). Purged after 10 minutes.';

-- RLS on and no policies: nothing gets through the Data API without a grant anyway,
-- but this keeps the tables closed even if a default privilege grants access later.
alter table public.waitlist        enable row level security;
alter table public.events          enable row level security;
alter table public.rate_limit_hits enable row level security;

-- Supabase's default privileges grant everything on new objects in `public` to
-- `anon` and `authenticated`: take it back for the tables and their identity sequences.
revoke all on table public.waitlist, public.events, public.rate_limit_hits
  from public, anon, authenticated;
revoke all on sequence public.waitlist_id_seq, public.events_id_seq
  from public, anon, authenticated;
