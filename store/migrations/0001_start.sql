-- PostgreSQL 18 or newer: uses the built-in uuidv7(), so ids are in time order.

create table players (
  id           uuid primary key default uuidv7(),
  name         text not null check (char_length(name) between 2 and 12),
  friend_code  text not null unique,
  look         smallint not null default 0,
  created_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);
-- Other ways to sign in than this phone: Play Games, later Apple.
create table identities (
  provider  text not null check (provider in ('play_games', 'apple')),
  subject   text not null,
  player_id uuid not null references players on delete cascade,
  primary key (provider, subject)
);
create index on identities (player_id);
create table sessions (
  token_hash bytea primary key,
  player_id  uuid not null references players on delete cascade,
  expires_at timestamptz not null
);
create index on sessions (player_id);
create index on sessions (expires_at);
create table push_tokens (
  token      text primary key,
  player_id  uuid not null references players on delete cascade,
  updated_at timestamptz not null default now()
);
create index on push_tokens (player_id);

-- Only open requests live here. Accepting one deletes it. An ignored one stays,
-- so whoever asked cannot tell, and cannot ask again.
create table friend_requests (
  from_id    uuid not null references players on delete cascade,
  to_id      uuid not null references players on delete cascade,
  created_at timestamptz not null default now(),
  ignored    boolean not null default false,
  primary key (from_id, to_id),
  check (from_id <> to_id)
);
-- One open request per pair, whoever asked first.
create unique index one_request_per_pair
  on friend_requests (least(from_id, to_id), greatest(from_id, to_id));
create index friend_requests_inbox on friend_requests (to_id, created_at desc);

-- Two rows per friendship, one for each side, with that side's record.
create table friendships (
  player_id uuid not null references players on delete cascade,
  friend_id uuid not null references players on delete cascade,
  since     timestamptz not null default now(),
  played    int not null default 0,
  beat_them int not null default 0,
  hit_them  int not null default 0,
  primary key (player_id, friend_id),
  check (player_id <> friend_id)
);
create index on friendships (friend_id);
create table blocks (
  player_id  uuid not null references players on delete cascade,
  blocked_id uuid not null references players on delete cascade,
  created_at timestamptz not null default now(),
  primary key (player_id, blocked_id)
);
create index on blocks (blocked_id);
create table reports (
  id          uuid primary key default uuidv7(),
  reporter_id uuid references players on delete set null,
  target_id   uuid not null references players on delete cascade,
  reason      text not null,
  target_name text not null,  -- as it was when they were reported
  created_at  timestamptz not null default now(),
  handled_at  timestamptz
);
create index on reports (target_id);
create index on reports (reporter_id);
create index reports_open on reports (created_at) where handled_at is null;

-- Split by month. The server adds months ahead and drops old ones whole.
-- Nothing in matches says who played: people are in match_players only, so
-- deleting an account is one delete there.
create table matches (
  id            uuid not null,
  started_at    timestamptz not null,
  ended_at      timestamptz not null,
  track_seed    bigint not null,  -- with the version, enough to rebuild the track
  track_version int not null,
  mischief      text not null,
  racers        smallint not null,  -- bots included
  receipts      jsonb not null default '[]',
  primary key (id, started_at)
) partition by range (started_at);
create table match_players (
  player_id  uuid not null,
  started_at timestamptz not null,
  match_id   uuid not null,
  place      smallint not null,
  finish_ms  int,                 -- null when they did not finish
  points     int not null,
  stats      jsonb not null default '{}',
  primary key (player_id, started_at, match_id)
) partition by range (started_at);
create index on match_players (match_id);
