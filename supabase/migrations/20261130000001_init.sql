-- Základní schéma podle zadání v1.0, kapitola 6, s opravami z docs/ROZHODNUTI.md.
-- Cíl: Supabase (PostgreSQL 15+ / PostGIS). Uživatelé a přihlášení = Supabase Auth (auth.users).
--
-- Vrstvy dat (kapitola 5.4):
--   osm.*      data převzatá z OpenStreetMap (ODbL 1.0), lze exportovat pod ODbL
--   partner.*  smluvní feedy partnerů, oddělitelné, NEpatří do ODbL exportu
--   app.*      vlastní vrstva: legalita, ověření, recenze, obsazenost, bezpečnost, redakční overlay
--   public.*   spojovací entita spots (jen ID, bod, typ, stav) + uživatelé a provoz
--
-- Tabulka spots záměrně NEDRŽÍ atributy (limity, služby, cena). Ty leží ve vrstvách
-- a skládají se za běhu v pohledu spot_effective (002_views.sql). Tak nevzniká
-- nerozdělitelná směs OSM a partnerských dat.

create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists pg_trgm with schema extensions;
create extension if not exists unaccent with schema extensions;
set search_path = public, extensions;

create schema if not exists osm;
create schema if not exists partner;
create schema if not exists app;

-- ---------------------------------------------------------------- typy
create type spot_status   as enum ('draft','in_review','published','rejected','archived','taken_down');
create type spot_kind     as enum ('campsite','caravan_site','aire','parking','private_host','dump_station','service_only','other');
create type source_kind   as enum ('osm','official','partner','user','editorial');
create type svc           as enum ('yes','no','customers_only','unknown');
create type tri           as enum ('yes','no','unknown');
create type fee_kind      as enum ('free','paid','unknown','conditional');
create type legality      as enum ('overnight_allowed','day_only','forbidden','unknown');
create type legality_basis as enum ('official_sign','operator_statement','municipal_list','user_report','osm_tag','editorial');
create type user_role     as enum ('user','moderator','admin');
create type user_status   as enum ('active','suspended','deleted');
create type vehicle_type  as enum ('motorhome','van','car_trailer','other');
create type occupancy     as enum ('full','some_free','empty','unknown_pass_by');
create type moderation_status as enum ('pending','approved','rejected');

-- ---------------------------------------------------------------- uživatelé
-- Profil k účtu ze Supabase Auth. E-mail a přihlášení drží auth.users (potvrzovací e-maily posílá Supabase).
create table profiles (
  id                 uuid primary key references auth.users(id) on delete cascade,
  display_name       text,
  role               user_role not null default 'user',
  locale             text not null default 'cs',
  marketing_opt_in   boolean not null default false,
  terms_version      text,
  terms_accepted_at  timestamptz,
  last_login_at      timestamptz,
  status             user_status not null default 'active',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  deleted_at         timestamptz
);

create table vehicles (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references profiles(id) on delete cascade,
  type               vehicle_type not null,
  length_m           numeric(4,2),
  trailer_length_m   numeric(4,2),
  combined_length_m  numeric(4,2),   -- zadané; když chybí, počítá se length + trailer
  height_m           numeric(3,2),
  width_m            numeric(3,2),
  weight_t           numeric(4,2),
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (type = 'car_trailer' or trailer_length_m is null)
);
create unique index vehicles_one_active on vehicles(user_id) where is_active;

-- ---------------------------------------------------------------- spojovací entita
create table spots (
  id            uuid primary key default gen_random_uuid(),
  status        spot_status not null default 'draft',
  spot_kind     spot_kind not null default 'other',
  geom          geography(Point,4326) not null,
  country_code  char(2),
  admin_region  text,
  primary_source_kind source_kind not null,
  redirect_to   uuid references spots(id),   -- po sloučení (7.2), web vrací 308
  is_demo       boolean not null default false,
  published_at  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index spots_geom_gix on spots using gist (geom);
create index spots_status_idx on spots (status);

create table spot_sources (
  id            uuid primary key default gen_random_uuid(),
  spot_id       uuid not null references spots(id) on delete cascade,
  source_kind   source_kind not null,
  source_name   text not null,
  external_id   text,
  source_url    text,
  license       text not null,
  is_separable  boolean not null default false,
  raw_payload   jsonb,
  imported_at   timestamptz not null default now(),
  revoked_at    timestamptz,
  unique (source_kind, source_name, external_id)
);
create index spot_sources_spot_idx on spot_sources(spot_id);

-- ---------------------------------------------------------------- šablona atributů
-- Každá vrstva má stejnou sadu atributů. NULL / 'unknown' = vrstva údaj nezná.
create table attr_template (
  name              text,
  allows_motorhome  tri not null default 'unknown',
  allows_caravan    tri not null default 'unknown',
  max_length_m      numeric(5,2),
  max_height_m      numeric(4,2),
  max_width_m       numeric(4,2),
  max_weight_t      numeric(5,2),
  maxstay_hours     int,
  fee               fee_kind not null default 'unknown',
  price_note        text,
  opening_hours     text,
  water             svc not null default 'unknown',
  dump_station      svc not null default 'unknown',
  electricity       svc not null default 'unknown',
  laundry           svc not null default 'unknown',
  toilets           svc not null default 'unknown',
  showers           svc not null default 'unknown',
  wifi              svc not null default 'unknown',
  waste_bins        svc not null default 'unknown',
  shop              svc not null default 'unknown',
  pets              svc not null default 'unknown'
);

-- ---------------------------------------------------------------- vrstva OSM (ODbL)
create table osm.objects (
  like attr_template including defaults,
  osm_type     text not null check (osm_type in ('node','way','relation')),
  osm_id       bigint not null,
  spot_id      uuid references spots(id) on delete set null,
  geom         geography(Point,4326) not null,   -- střed / reprezentativní bod
  tags         jsonb not null,
  osm_version  int,
  osm_timestamp timestamptz,
  region       text,                              -- importní region (cz, sk, ...)
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  last_import_run bigint,                         -- id z import_runs; co v běhu nepřišlo, je gone
  gone_at      timestamptz,                       -- zmizelo z extraktu / disused
  primary key (osm_type, osm_id)
);
create index osm_objects_spot_idx on osm.objects(spot_id);
create index osm_objects_geom_gix on osm.objects using gist(geom);

-- ---------------------------------------------------------------- vrstva partnerů (smluvní)
create table partner.partners (
  id           uuid primary key default gen_random_uuid(),
  name         text not null unique,
  license      text not null default 'contractual',
  contract_ref text,
  enabled      boolean not null default false     -- v2: vypnutí partnera nesmí rozbít OSM vrstvu
);

create table partner.listings (
  like attr_template including defaults,
  partner_id   uuid not null references partner.partners(id) on delete cascade,
  external_id  text not null,
  spot_id      uuid references spots(id) on delete set null,
  geom         geography(Point,4326) not null,
  payload      jsonb,
  imported_at  timestamptz not null default now(),
  primary key (partner_id, external_id)
);
create index partner_listings_spot_idx on partner.listings(spot_id);

-- ---------------------------------------------------------------- vlastní vrstva (app)
-- Redakční / moderovaný overlay atributů. Má přednost před OSM i partnerem.
create table app.spot_overlay (
  like attr_template including defaults,
  spot_id      uuid primary key references spots(id) on delete cascade,
  set_by       uuid references profiles(id),
  updated_at   timestamptz not null default now()
);

create table app.spot_field_provenance (
  id          bigserial primary key,
  spot_id     uuid not null references spots(id) on delete cascade,
  field_name  text not null,
  source_id   uuid references spot_sources(id),
  value_json  jsonb,
  set_at      timestamptz not null default now(),
  set_by      uuid references profiles(id)
);
create index spot_field_prov_idx on app.spot_field_provenance(spot_id, field_name, set_at desc);

create table app.spot_legality (
  id          uuid primary key default gen_random_uuid(),
  spot_id     uuid not null references spots(id) on delete cascade,
  status      legality not null default 'unknown',
  basis       legality_basis,
  note        text,
  valid_from  date,
  valid_to    date,
  verified_at timestamptz,          -- NULL = neověřeno na místě
  verified_by uuid references profiles(id),
  verified_by_system boolean not null default false,
  is_current  boolean not null default true,
  created_at  timestamptz not null default now()
);
create unique index spot_legality_one_current on app.spot_legality(spot_id) where is_current;

create table app.verifications (
  id          uuid primary key default gen_random_uuid(),
  spot_id     uuid not null references spots(id) on delete cascade,
  user_id     uuid references profiles(id),
  visited_on  date not null,
  outcome     text not null check (outcome in ('confirmed_overnight','confirmed_day_only','now_forbidden','closed','ok_services','services_broken','other')),
  comment     text,
  moderation_status moderation_status not null default 'pending',
  created_at  timestamptz not null default now()
);
create index verifications_spot_idx on app.verifications(spot_id, created_at desc);

create table app.reviews (
  id          uuid primary key default gen_random_uuid(),
  spot_id     uuid not null references spots(id) on delete cascade,
  user_id     uuid references profiles(id) on delete set null,   -- po výmazu účtu „smazaný uživatel“
  rating      smallint not null check (rating between 1 and 5),
  body        text,
  visited_on  date,
  status      moderation_status not null default 'approved',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);
create index reviews_spot_idx on app.reviews(spot_id, created_at desc);

create table app.photos (
  id            uuid primary key default gen_random_uuid(),
  spot_id       uuid not null references spots(id) on delete cascade,
  user_id       uuid references profiles(id) on delete set null,
  storage_key   text not null,          -- ošetřená veřejná verze
  original_key  text,                   -- jen pro moderaci, mazat po 30 dnech
  width int, height int,
  taken_at      timestamptz,
  exif_stripped boolean not null default false,
  blur_status   text not null default 'pending' check (blur_status in ('pending','auto_blurred','manual_blurred','clean','rejected')),
  contains_plate_or_face boolean,
  license       text not null default 'CC-BY-4.0',
  status        moderation_status not null default 'pending',
  created_at    timestamptz not null default now(),
  deleted_at    timestamptz,
  -- veřejně jen ošetřené fotky bez EXIF (akceptační kritérium MVP)
  check (status <> 'approved' or (exif_stripped and blur_status in ('auto_blurred','manual_blurred','clean')))
);

create table app.reports (
  id          uuid primary key default gen_random_uuid(),
  spot_id     uuid references spots(id) on delete cascade,
  user_id     uuid references profiles(id) on delete set null,
  type        text not null check (type in ('wrong_location','closed','forbidden','fake','owner_complaint','photo_privacy','abuse','other')),
  body        text,
  reporter_contact text,               -- povinné u owner_complaint
  status      text not null default 'open' check (status in ('open','in_progress','resolved','dismissed')),
  due_at      timestamptz,
  created_at  timestamptz not null default now(),
  check (type <> 'owner_complaint' or reporter_contact is not null)
);

create table app.safety_reports (
  id           uuid primary key default gen_random_uuid(),
  spot_id      uuid not null references spots(id) on delete cascade,
  user_id      uuid references profiles(id) on delete set null,
  type         text not null check (type in ('theft','attempted_theft','police_visit','felt_unsafe','felt_safe','harassment','other')),
  happened_on  date,
  body         text,
  status       moderation_status not null default 'pending',
  created_at   timestamptz not null default now()
);
create index safety_spot_idx on app.safety_reports(spot_id, created_at desc);

create table app.occupancy_reports (
  id          uuid primary key default gen_random_uuid(),
  spot_id     uuid not null references spots(id) on delete cascade,
  user_id     uuid references profiles(id) on delete set null,
  state       occupancy not null,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null      -- výchozí +24 h, kempy +12 h
);
create index occupancy_spot_idx on app.occupancy_reports(spot_id, expires_at desc);

create table app.rules_pages (
  id          uuid primary key default gen_random_uuid(),
  country_code char(2) not null,
  region      text,
  title       text not null,
  body_md     text not null,
  updated_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------- provoz
create table dedup_candidates (
  id          bigserial primary key,
  spot_a      uuid not null references spots(id) on delete cascade,
  spot_b      uuid not null references spots(id) on delete cascade,
  distance_m  numeric not null,
  name_sim    real,
  reason      text not null,
  status      text not null default 'open' check (status in ('open','merged','not_duplicate')),
  created_at  timestamptz not null default now(),
  check (spot_a < spot_b),
  unique (spot_a, spot_b)
);

create table moderation_queue (
  id          bigserial primary key,
  object_type text not null,
  object_id   uuid not null,
  reason      text not null,
  priority    smallint not null default 3,
  assigned_to uuid references profiles(id),
  status      text not null default 'open' check (status in ('open','in_progress','done')),
  created_at  timestamptz not null default now()
);

create table audit_log (
  id          bigserial primary key,
  actor       uuid references profiles(id),
  actor_system text,
  action      text not null,
  object_type text not null,
  object_id   uuid,
  old_value   jsonb,
  new_value   jsonb,
  created_at  timestamptz not null default now()
);

create table import_runs (
  id          bigserial primary key,
  source      text not null,
  region      text,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  stats       jsonb
);
