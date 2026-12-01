begin;

insert into auth.users (id, email)
values ('deda0000-0000-4000-8000-000000000001', 'larkfm-policy-one@example.test'),
       ('deda0000-0000-4000-8000-000000000002', 'larkfm-policy-two@example.test');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'deda0000-0000-4000-8000-000000000001', true);

insert into public.profiles (id, email) values (auth.uid(), 'larkfm-policy-one@example.test');
insert into public.podcasts (id, itunes_id, title, last_updated, updated_at)
values ('deda0000-0000-4000-8000-000000000003', 'rls-policy-test', 'Latest title', '2026-01-02', '2026-01-02');

insert into public.podcasts (itunes_id, title, last_updated, updated_at)
values ('rls-policy-test', 'Older title', '2026-01-01', '2026-01-01')
on conflict (owner_id, itunes_id) do update set title = excluded.title, last_updated = excluded.last_updated;

insert into public.episodes (id, podcast_id, guid)
values ('deda0000-0000-4000-8000-000000000004', 'deda0000-0000-4000-8000-000000000003', '00042');

insert into public.user_podcast_subscriptions (user_id, podcast_id)
values (auth.uid(), 'deda0000-0000-4000-8000-000000000003');
insert into public.playback_history (user_id, episode_id, is_deleted, last_update_time)
values (auth.uid(), 'deda0000-0000-4000-8000-000000000004', true, '2026-01-02');
insert into public.favorites (user_id, episode_id)
values (auth.uid(), 'deda0000-0000-4000-8000-000000000004');
insert into public.queue_items (user_id, episode_id)
values (auth.uid(), 'deda0000-0000-4000-8000-000000000004');

insert into public.playback_history (user_id, episode_id, is_deleted, last_update_time)
values (auth.uid(), 'deda0000-0000-4000-8000-000000000004', false, '2026-01-01')
on conflict (user_id, episode_id) do update
set is_deleted = excluded.is_deleted, last_update_time = excluded.last_update_time;

do $$
begin
    if (select title from public.podcasts where itunes_id = 'rls-policy-test') is distinct from 'Latest title' then
        raise exception 'stale writer overwrote the podcast';
    end if;
    if (select is_deleted from public.playback_history where user_id = auth.uid()) is distinct from true then
        raise exception 'stale writer restored a deleted history row';
    end if;
    if jsonb_array_length(public.native_sync_snapshot()->'episodes') <> 1
        or jsonb_array_length(public.native_sync_snapshot()->'queue') <> 1
        or jsonb_array_length(public.native_sync_snapshot('2026-01-03')->'history') <> 1 then
        raise exception 'snapshot is missing account rows or uses the device timestamp as a cursor';
    end if;
end;
$$;

-- Upserting an original GUID restores a withheld URL on the same episode ID.
insert into public.episodes (id, podcast_id, legacy_id, guid, updated_at)
values ('deda0000-0000-4000-8000-000000000005', 'deda0000-0000-4000-8000-000000000003',
        'deda0000-0000-4000-8000-000000000006',
        'legacy-redacted:' || encode(sha256(convert_to('restore-guid', 'UTF8')), 'hex'),
        '0001-01-01 00:00:00+00');
insert into public.episodes (podcast_id, guid, audio_url)
values ('deda0000-0000-4000-8000-000000000003', 'restore-guid', 'https://example.test/audio')
on conflict (sync_identity, podcast_id) do update
set guid = excluded.guid, audio_url = excluded.audio_url, updated_at = excluded.updated_at;
do $$
begin
    if (select audio_url from public.episodes where id = 'deda0000-0000-4000-8000-000000000005')
        is distinct from 'https://example.test/audio' then
        raise exception 'rehydration did not keep the migrated episode ID';
    end if;
end;
$$;

insert into public.episodes (podcast_id, guid)
select 'deda0000-0000-4000-8000-000000000003', 'bulk-' || n from generate_series(1, 1001) n;
insert into public.queue_items (user_id, episode_id)
select auth.uid(), id from public.episodes where guid like 'bulk-%';

do $$
begin
    if jsonb_array_length(public.native_sync_snapshot()->'queue') <> 1002
        or jsonb_array_length(public.native_sync_snapshot()->'episodes') <> 1003 then
        raise exception 'snapshot did not include the full membership set';
    end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'deda0000-0000-4000-8000-000000000002', true);

do $$
begin
    if exists (select 1 from public.episodes) or exists (select 1 from public.podcasts)
        or jsonb_array_length(public.native_sync_snapshot()->'episodes') <> 0 then
        raise exception 'another account can see the catalog';
    end if;

    if exists (select 1 from public.profiles)
       or exists (select 1 from public.user_podcast_subscriptions)
       or exists (select 1 from public.playback_history)
       or exists (select 1 from public.favorites)
       or exists (select 1 from public.queue_items) then
        raise exception 'account rows are visible to a different user';
    end if;

    update public.queue_items set position = 10 where episode_id = 'deda0000-0000-4000-8000-000000000004';
    if found then raise exception 'account can update another user''s queue'; end if;
    delete from public.favorites where episode_id = 'deda0000-0000-4000-8000-000000000004';
    if found then raise exception 'account can delete another user''s favorites'; end if;

    begin
        insert into public.queue_items (user_id, episode_id)
        values ('deda0000-0000-4000-8000-000000000001', 'deda0000-0000-4000-8000-000000000004');
        raise exception 'account can insert into another user''s queue';
    exception when insufficient_privilege then
        null;
    end;
    begin
        insert into public.queue_items (user_id, episode_id)
        values (auth.uid(), 'deda0000-0000-4000-8000-000000000004');
        raise exception 'account can use another account''s episode';
    exception when insufficient_privilege then
        null;
    end;

    insert into public.podcasts (itunes_id, title) values ('rls-policy-test', 'Independent account');
    if (select count(*) from public.podcasts) <> 1
        or jsonb_array_length(public.native_sync_snapshot()->'podcasts') <> 0 then
        raise exception 'account catalog upsert or reference scoping failed';
    end if;
end;
$$;

reset role;
set local role anon;

do $$
begin
    begin
        perform 1 from public.podcasts;
        raise exception 'unsigned clients have catalog access';
    exception when insufficient_privilege then
        null;
    end;
    begin
        perform public.native_sync_snapshot();
        raise exception 'unsigned clients have snapshot access';
    exception when insufficient_privilege then
        null;
    end;
end;
$$;

rollback;
