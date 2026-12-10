-- prospect_hunter_schema (applied to production as version 20260914220631).
-- Recovered verbatim from supabase_migrations.schema_migrations on 2026-12-10;
-- the original file was lost with the repository.

create extension if not exists "pgcrypto";

create table if not exists prospects (
  id                 uuid primary key default gen_random_uuid(),
  business_name      text not null,
  website            text,
  domain             text unique,
  place_id           text unique not null,
  city               text,
  vertical           text,
  phone_places       text,
  address_places     text,
  lat                double precision,
  lng                double precision,
  rating             numeric(2,1),
  review_count       int,
  has_profile_photos boolean,
  score              int not null default 0,
  findings           jsonb not null default '[]'::jsonb,
  qualified          boolean not null default false,
  disqualified_for   text,
  contact_name       text,
  contact_role       text,
  contact_email      text,
  contact_phone      text,
  contact_source     text check (contact_source in ('sunbiz','site','places','whois','manual')),
  contact_confidence text not null default 'none' check (contact_confidence in ('high','medium','low','none')),
  linkedin_search_url text,
  sunbiz_filing      text,
  tier               int not null default 1 check (tier in (1,2)),
  proposal_pdf_path  text,
  homepage_pdf_path  text,
  status             text not null default 'new' check (status in ('new','sent','replied','call','won','lost','dnc','skip')),
  first_seen         timestamptz not null default now(),
  last_audited       timestamptz,
  places_refreshed_at timestamptz not null default now(),
  sent_at            timestamptz,
  updated_at         timestamptz not null default now()
);

create index if not exists prospects_status_score_idx on prospects (status, score desc);
create index if not exists prospects_qualified_idx on prospects (qualified, score desc) where status = 'new';
create index if not exists prospects_places_refreshed_idx on prospects (places_refreshed_at);
create index if not exists prospects_city_idx on prospects (city);
create index if not exists prospects_vertical_idx on prospects (vertical);

create table if not exists prospect_runs (
  id            uuid primary key default gen_random_uuid(),
  ran_at        timestamptz not null default now(),
  finished_at   timestamptz,
  mode          text not null default 'full',
  scanned       int not null default 0,
  audited       int not null default 0,
  qualified     int not null default 0,
  tier2_built   int not null default 0,
  digest_sent   boolean not null default false,
  errors        jsonb not null default '[]'::jsonb,
  notes         text
);
create index if not exists prospect_runs_ran_at_idx on prospect_runs (ran_at desc);

create table if not exists suppressions (
  id         uuid primary key default gen_random_uuid(),
  domain     text,
  email      text,
  phone      text,
  reason     text not null,
  note       text,
  created_at timestamptz not null default now(),
  constraint suppressions_has_a_key check (domain is not null or email is not null or phone is not null)
);
create unique index if not exists suppressions_domain_key on suppressions (domain) where domain is not null;
create unique index if not exists suppressions_email_key on suppressions (lower(email)) where email is not null;

create table if not exists outreach (
  id           uuid primary key default gen_random_uuid(),
  prospect_id  uuid not null references prospects(id) on delete cascade,
  template     text not null,
  to_email     text not null,
  subject      text not null,
  body         text not null,
  attachments  jsonb not null default '[]'::jsonb,
  sent_at      timestamptz not null default now(),
  bounced      boolean not null default false,
  bounce_type  text,
  replied_at   timestamptz,
  reply_sentiment text
);
create index if not exists outreach_prospect_idx on outreach (prospect_id, sent_at desc);
create index if not exists outreach_sent_at_idx on outreach (sent_at desc);

create table if not exists send_quota (
  day  date primary key,
  cap  int not null,
  used int not null default 0
);

create or replace function set_prospects_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

drop trigger if exists prospects_updated_at on prospects;
create trigger prospects_updated_at
  before update on prospects
  for each row execute function set_prospects_updated_at();

alter table prospects     enable row level security;
alter table prospect_runs enable row level security;
alter table suppressions  enable row level security;
alter table outreach      enable row level security;
alter table send_quota    enable row level security;

comment on table prospects is 'prospect-hunter: one row per discovered business. Upsert on place_id.';
comment on column prospects.places_refreshed_at is 'Google Maps Platform terms allow indefinite storage of place_id but not other Place fields. Fields are purged 30 days after this timestamp.';
comment on table suppressions is 'Checked at send time, not discovery time. A business can be in prospects and be unsendable.';
