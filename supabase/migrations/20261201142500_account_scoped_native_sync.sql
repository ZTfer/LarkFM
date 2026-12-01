-- RSS and enclosure URLs may carry subscription credentials. Keep catalog
-- payloads in the account that supplied them, even for ordinary public feeds.
alter table public.podcasts
    add column owner_id uuid references auth.users(id) on delete cascade,
    add column legacy_id uuid;
alter table public.episodes add column legacy_id uuid;
-- The conflict identity lets a device with the original GUID rehydrate the
-- redacted row in place, without changing the account's episode references.
alter table public.episodes add column sync_identity text;
update public.episodes set sync_identity = encode(sha256(convert_to(guid, 'UTF8')), 'hex');
alter table public.episodes alter column sync_identity set not null;
alter table public.episodes add unique (sync_identity, podcast_id);

create function larkfm_private.set_native_episode_identity()
returns trigger language plpgsql set search_path = '' as $$
begin
    new.sync_identity := case when new.guid ~ '^legacy-redacted:[0-9a-f]{64}$'
        then substr(new.guid, 17)
        else encode(sha256(convert_to(new.guid, 'UTF8')), 'hex')
    end;
    return new;
end;
$$;
revoke execute on function larkfm_private.set_native_episode_identity() from public, anon, authenticated;
create trigger assign_native_episode_identity before insert or update on public.episodes
    for each row execute function larkfm_private.set_native_episode_identity();

alter table public.episodes drop constraint episodes_podcast_id_fkey;
alter table public.episodes add foreign key (podcast_id) references public.podcasts(id) on delete cascade;

alter table public.podcasts drop constraint podcasts_itunes_id_key;
alter table public.podcasts add unique (owner_id, itunes_id);
alter table public.podcasts alter column owner_id set default auth.uid();

-- Preserve existing account relations. The old unowned rows stay inaccessible;
-- an account gets a copy only for catalog items its own library referenced.
create temporary table native_podcast_relink (
    user_id uuid, old_id uuid, new_id uuid default gen_random_uuid(),
    primary key (user_id, old_id)
);
create temporary table native_episode_relink (
    user_id uuid, old_id uuid, new_id uuid default gen_random_uuid(),
    primary key (user_id, old_id)
);

insert into native_episode_relink (user_id, old_id)
select user_id, episode_id from public.playback_history
union select user_id, episode_id from public.favorites
union select user_id, episode_id from public.queue_items;

insert into native_podcast_relink (user_id, old_id)
select user_id, podcast_id from public.user_podcast_subscriptions
union
select link.user_id, e.podcast_id
from native_episode_relink link join public.episodes e on e.id = link.old_id;

-- No legacy shared URL has trustworthy account provenance. Keep minimal
-- metadata and an opaque episode conflict identity; owning clients can
-- republish URLs they already have in their own local library.
insert into public.podcasts (id, owner_id, legacy_id, itunes_id, title, last_updated, updated_at)
select link.new_id, link.user_id, link.old_id, p.itunes_id, p.title, '0001-01-01 00:00:00+00', '0001-01-01 00:00:00+00'
from native_podcast_relink link join public.podcasts p on p.id = link.old_id;

insert into public.episodes (id, legacy_id, podcast_id, guid, title, duration, pub_date, updated_at)
select link.new_id, link.old_id, parent.new_id, 'legacy-redacted:' || e.sync_identity,
    e.title, e.duration, e.pub_date, '0001-01-01 00:00:00+00'
from native_episode_relink link
join public.episodes e on e.id = link.old_id
join native_podcast_relink parent on parent.old_id = e.podcast_id and parent.user_id = link.user_id;

update public.user_podcast_subscriptions s set podcast_id = link.new_id
from native_podcast_relink link where s.user_id = link.user_id and s.podcast_id = link.old_id;
update public.playback_history h set episode_id = link.new_id
from native_episode_relink link where h.user_id = link.user_id and h.episode_id = link.old_id;
update public.favorites f set episode_id = link.new_id
from native_episode_relink link where f.user_id = link.user_id and f.episode_id = link.old_id;
update public.queue_items q set episode_id = link.new_id
from native_episode_relink link where q.user_id = link.user_id and q.episode_id = link.old_id;

drop table native_episode_relink, native_podcast_relink;

drop policy read_podcasts on public.podcasts;
drop policy add_podcasts on public.podcasts;
drop policy update_podcasts on public.podcasts;
drop policy read_episodes on public.episodes;
drop policy add_episodes on public.episodes;
drop policy update_episodes on public.episodes;

create policy own_podcast_catalog on public.podcasts for all to authenticated
    using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
-- The parent query is subject to the account catalog policy above.
create policy own_episode_catalog on public.episodes for all to authenticated
    using (exists (select 1 from public.podcasts p where p.id = podcast_id))
    with check (exists (select 1 from public.podcasts p where p.id = podcast_id));

alter policy own_subscriptions on public.user_podcast_subscriptions
    with check (user_id = (select auth.uid()) and
        exists (select 1 from public.podcasts p where p.id = podcast_id));
alter policy own_playback_history on public.playback_history
    with check (user_id = (select auth.uid()) and
        exists (select 1 from public.episodes e where e.id = episode_id));
alter policy own_favorites on public.favorites
    with check (user_id = (select auth.uid()) and
        exists (select 1 from public.episodes e where e.id = episode_id));
alter policy own_queue on public.queue_items
    with check (user_id = (select auth.uid()) and
        exists (select 1 from public.episodes e where e.id = episode_id));

-- Track server observation time independently of a device's conflict timestamp.
alter table public.episodes add column sync_changed_at timestamptz not null default now();
alter table public.user_podcast_subscriptions add column sync_changed_at timestamptz not null default now();
alter table public.playback_history add column sync_changed_at timestamptz not null default now();
create index episodes_snapshot_cursor on public.episodes (podcast_id, sync_changed_at);
create index playback_history_snapshot_cursor on public.playback_history (user_id, sync_changed_at);

create function larkfm_private.track_native_row_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if tg_op = 'INSERT' then
        new.sync_changed_at := clock_timestamp();
    else
        new.sync_changed_at := old.sync_changed_at;
        if new is distinct from old then
            new.sync_changed_at := clock_timestamp();
        end if;
    end if;
    return new;
end;
$$;
revoke execute on function larkfm_private.track_native_row_change() from public, anon, authenticated;
create trigger track_native_episode_change before insert or update on public.episodes
    for each row execute function larkfm_private.track_native_row_change();
create trigger track_native_subscription_change before insert or update on public.user_podcast_subscriptions
    for each row execute function larkfm_private.track_native_row_change();
create trigger track_native_history_change before insert or update on public.playback_history
    for each row execute function larkfm_private.track_native_row_change();

-- All membership lists come from one statement snapshot. Return a scalar JSON
-- object so the REST maximum-rows setting cannot silently truncate membership.
create function public.native_sync_snapshot(p_since timestamptz default null)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
    with
    account as (select auth.uid() as id),
    subscriptions as (
        select s.* from public.user_podcast_subscriptions s
        where s.user_id = (select id from account)
    ),
    favorites as (
        select f.* from public.favorites f where f.user_id = (select id from account)
    ),
    queue as (
        select q.* from public.queue_items q where q.user_id = (select id from account)
    ),
    history as (
        select h.* from public.playback_history h where h.user_id = (select id from account)
          and (p_since is null or h.sync_changed_at > p_since or exists (
              select 1 from public.episodes e where e.id = h.episode_id and e.sync_changed_at > p_since
          ))
    ),
    episode_ids as (
        select episode_id from favorites union select episode_id from queue union select episode_id from history
        union
        select e.id from subscriptions s join public.episodes e on e.podcast_id = s.podcast_id
        where p_since is null or s.sync_changed_at > p_since or e.sync_changed_at > p_since
    ),
    episodes as (
        select e.* from episode_ids refs join public.episodes e on e.id = refs.episode_id
    ),
    podcast_ids as (
        select podcast_id from subscriptions union select podcast_id from episodes
    ),
    podcasts as (
        select p.* from podcast_ids refs join public.podcasts p on p.id = refs.podcast_id
    )
    select jsonb_build_object(
        'snapshot_at', statement_timestamp(),
        'podcasts', coalesce((select jsonb_agg(p order by p.id) from podcasts p), '[]'::jsonb),
        'episodes', coalesce((select jsonb_agg(e order by e.id) from episodes e), '[]'::jsonb),
        'subscriptions', coalesce((select jsonb_agg(s order by s.id) from subscriptions s), '[]'::jsonb),
        'history', coalesce((select jsonb_agg(h order by h.id) from history h), '[]'::jsonb),
        'favorites', coalesce((select jsonb_agg(f order by f.id) from favorites f), '[]'::jsonb),
        'queue', coalesce((select jsonb_agg(q order by q.position, q.id) from queue q), '[]'::jsonb)
    );
$$;
revoke execute on function public.native_sync_snapshot(timestamptz) from public, anon;
grant execute on function public.native_sync_snapshot(timestamptz) to authenticated;
