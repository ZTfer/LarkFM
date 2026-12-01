-- Bootstrap the native-v1 Data API on a new Supabase project.
-- Catalog rows are shared by signed-in clients. Account data is owner-scoped.
create table public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    email text not null
);

create table public.podcasts (
    id uuid primary key default gen_random_uuid(),
    itunes_id text not null unique,
    title text not null default '',
    author text,
    description text,
    is_explicit boolean not null default false,
    rss_urls text[],
    last_updated timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    artwork_url text,
    categories text[],
    itunes_artwork_url text,
    itunes_collection_explicitness text,
    itunes_collection_view_url text,
    itunes_content_advisory_rating text,
    itunes_country text,
    itunes_genre_ids text[],
    itunes_genres text[],
    itunes_primary_genre_name text,
    itunes_release_date timestamptz,
    keywords text[],
    language text,
    owner_email text,
    owner_name text,
    subtitle text,
    website_url text
);

create table public.episodes (
    id uuid primary key default gen_random_uuid(),
    podcast_id uuid not null references public.podcasts(id),
    guid text not null check (length(btrim(guid)) > 0),
    title text not null default '',
    description text,
    audio_url text,
    enclosure_url text,
    link text,
    duration integer check (duration >= 0),
    pub_date timestamptz,
    updated_at timestamptz not null default now(),
    is_explicit boolean not null default false,
    artwork_url text,
    itunes_artwork_url text,
    itunes_content_advisory_rating text,
    itunes_explicitness text,
    itunes_id text,
    itunes_release_date timestamptz,
    podcast_itunes_id text,
    unique (guid, podcast_id)
);

create table public.user_podcast_subscriptions (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    podcast_id uuid not null references public.podcasts(id),
    subscribed_at timestamptz default now(),
    unique (user_id, podcast_id)
);

create table public.playback_history (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    episode_id uuid not null references public.episodes(id),
    title text,
    description text,
    artwork_url text,
    episode_guid text,
    episode_itunes_id text,
    podcast_guid text,
    podcast_itunes_id text,
    is_deleted boolean not null default false,
    is_played boolean not null default false,
    last_played_position_ms bigint,
    last_update_time timestamptz not null default now(),
    played_duration bigint,
    play_progress double precision,
    status text,
    unique (user_id, episode_id)
);

create table public.favorites (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    episode_id uuid not null references public.episodes(id),
    episode_guid text,
    episode_itunes_id text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (user_id, episode_id)
);

create table public.queue_items (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    episode_id uuid not null references public.episodes(id),
    episode_guid text,
    episode_itunes_id text,
    podcast_guid text,
    podcast_itunes_id text,
    position integer not null default 0,
    added_at timestamptz default now(),
    unique (user_id, episode_id)
);

create index podcasts_sync_cursor on public.podcasts (updated_at, id);
create index episodes_sync_cursor on public.episodes (updated_at, id);
create index episodes_podcast on public.episodes (podcast_id);
create index subscriptions_podcast on public.user_podcast_subscriptions (podcast_id);
create index history_sync_cursor on public.playback_history (user_id, last_update_time, id);
create index playback_history_episode on public.playback_history (episode_id);
create index favorites_episode on public.favorites (episode_id);
create index queue_items_episode on public.queue_items (episode_id);

alter table public.profiles enable row level security;
alter table public.podcasts enable row level security;
alter table public.episodes enable row level security;
alter table public.user_podcast_subscriptions enable row level security;
alter table public.playback_history enable row level security;
alter table public.favorites enable row level security;
alter table public.queue_items enable row level security;

revoke all on public.profiles, public.podcasts, public.episodes,
    public.user_podcast_subscriptions, public.playback_history, public.favorites,
    public.queue_items from public, anon, authenticated;
grant select, insert, update on public.profiles, public.podcasts, public.episodes to authenticated;
grant select, insert, update, delete on public.user_podcast_subscriptions,
    public.playback_history, public.favorites, public.queue_items to authenticated;

create policy own_profile on public.profiles for all to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy own_subscriptions on public.user_podcast_subscriptions for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_playback_history on public.playback_history for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_favorites on public.favorites for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_queue on public.queue_items for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create policy read_podcasts on public.podcasts for select to authenticated using (true);
create policy add_podcasts on public.podcasts for insert to authenticated with check (true);
create policy update_podcasts on public.podcasts for update to authenticated using (true) with check (true);
create policy read_episodes on public.episodes for select to authenticated using (true);
create policy add_episodes on public.episodes for insert to authenticated with check (true);
create policy update_episodes on public.episodes for update to authenticated using (true) with check (true);

-- A device writing between another device's pull and push must not lose its
-- newer metadata or a history tombstone to the other device's stale payload.
create schema if not exists larkfm_private;
revoke all on schema larkfm_private from public, anon, authenticated;

create function larkfm_private.keep_latest_sync_row()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if tg_table_name = 'playback_history' then
        if new.last_update_time < old.last_update_time
            or (new.last_update_time = old.last_update_time and old.is_deleted and not new.is_deleted) then
            return old;
        end if;
    elsif tg_table_name = 'podcasts' then
        if new.last_updated < old.last_updated then
            return old;
        end if;
    elsif new.updated_at < old.updated_at then
        return old;
    end if;
    return new;
end;
$$;
revoke execute on function larkfm_private.keep_latest_sync_row() from public, anon, authenticated;

create trigger keep_latest_podcast before update on public.podcasts
    for each row execute function larkfm_private.keep_latest_sync_row();
create trigger keep_latest_episode before update on public.episodes
    for each row execute function larkfm_private.keep_latest_sync_row();
create trigger keep_latest_history before update on public.playback_history
    for each row execute function larkfm_private.keep_latest_sync_row();
