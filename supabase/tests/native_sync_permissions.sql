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
on conflict (itunes_id) do update set title = excluded.title, last_updated = excluded.last_updated;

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
end;
$$;

select set_config('request.jwt.claim.sub', 'deda0000-0000-4000-8000-000000000002', true);

do $$
begin
    if not exists (select 1 from public.episodes where guid = '00042') then
        raise exception 'signed-in clients must be able to read the shared catalog';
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
end;
$$;

rollback;
