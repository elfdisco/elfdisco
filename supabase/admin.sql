-- =====================================================================
--  elfdisco admin: one admin account, site switches, per-account
--  controls, activity tracking and an audit log of every admin action.
--
--  Apply after shortener.sql (it adds helpers the shortener functions use).
--
--  Design notes
--  * Who is admin lives in private.admins, which no app can read or write.
--    Every admin function checks it on the server, so the /admin page
--    itself holds no secrets: without the right account it gets nothing.
--  * Every admin change is written to private.admin_audit, with what it
--    was before and after.
--  * Activity: apps call record_seen() when they open. That gives first and
--    last use per app, country (from the request, never an IP address) and
--    one row per active day for the charts.
-- =====================================================================

-- ---------- tables (all private) ----------
create table if not exists private.admins (
  user_id  uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);

create table if not exists private.settings (
  id             boolean primary key default true check (id),   -- exactly one row
  signups_open   boolean not null default true,
  new_links_open boolean not null default true,
  default_plan   text references public.plans(id),               -- plan given to new accounts (null = none)
  updated_at     timestamptz not null default now(),
  updated_by     uuid
);
insert into private.settings (id) values (true) on conflict (id) do nothing;

create table if not exists private.account_controls (
  user_id         uuid primary key references auth.users(id) on delete cascade,
  links_paused    boolean not null default false,   -- can't make new links
  links_suspended boolean not null default false,   -- their links stop redirecting
  monthly_cap     int check (monthly_cap >= 0),     -- overrides the plan's monthly limit
  note            text check (length(note) <= 4000),
  updated_at      timestamptz not null default now(),
  updated_by      uuid
);

create table if not exists private.account_seen (
  user_id       uuid not null references auth.users(id) on delete cascade,
  app           text not null check (app in ('giftlist','links','mac','android','admin')),
  first_seen    timestamptz not null default now(),
  last_seen     timestamptz not null default now(),
  first_country text,
  last_country  text,
  last_device   text,
  visits        int not null default 1,
  primary key (user_id, app)
);

create table if not exists private.account_days (
  user_id uuid not null references auth.users(id) on delete cascade,
  day     date not null,
  app     text not null,
  primary key (user_id, day, app)
);
create index if not exists account_days_day_idx on private.account_days (day);

create table if not exists private.admin_audit (
  id           bigint generated always as identity primary key,
  at           timestamptz not null default now(),
  admin_id     uuid,
  admin_email  text,
  action       text not null,
  target_type  text,
  target_id    text,
  target_label text,
  detail       jsonb not null default '{}'
);
create index if not exists admin_audit_at_idx on private.admin_audit (at desc);
create index if not exists admin_audit_target_idx on private.admin_audit (target_type, target_id);

-- indexes the overview needs as the site grows
create index if not exists short_link_clicks_at_idx on public.short_link_clicks (clicked_at);
create index if not exists short_links_created_idx on public.short_links (created_at);
create index if not exists lists_owner_idx on public.lists (owner_id);
create index if not exists claims_created_idx on public.claims (created_at);
create index if not exists claims_list_idx on public.claims (list_id);
create index if not exists items_list_id_idx on public.items (list_id);

revoke all on private.admins, private.settings, private.account_controls, private.account_seen,
  private.account_days, private.admin_audit from public, anon, authenticated;

-- ---------- helpers ----------
create or replace function private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (select 1 from private.admins where user_id = auth.uid())
$$;

create or replace function private.require_admin() returns uuid
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'Not found.' using errcode = '42501'; end if;
  return auth.uid();
end $$;

create or replace function private.audit(p_action text, p_type text, p_id text, p_label text, p_detail jsonb default '{}')
returns void language sql volatile security definer set search_path = '' as $$
  insert into private.admin_audit (admin_id, admin_email, action, target_type, target_id, target_label, detail)
  values (auth.uid(), (select email from auth.users where id = auth.uid()), p_action, p_type, p_id, p_label, coalesce(p_detail, '{}'))
$$;

create or replace function private.req_header(p_name text) returns text
language sql stable set search_path = '' as $$
  select (nullif(current_setting('request.headers', true), '')::json) ->> p_name
$$;

-- "Mac app", "Android app", "iPhone · Safari", "Windows · Edge"…
create or replace function private.device_label(p_ua text) returns text
language sql immutable set search_path = '' as $$
  select case
    when ua = '' then null
    when ua ~* '^elfdisco(%20| )Links/' then 'Mac app'
    when ua ~* 'ktor-client|okhttp' then 'Android app'
    else nullif(concat_ws(' · ',
      case when ua ~* 'iphone' then 'iPhone' when ua ~* 'ipad' then 'iPad' when ua ~* 'android' then 'Android'
           when ua ~* 'mac os x|macintosh' then 'Mac' when ua ~* 'windows' then 'Windows' when ua ~* 'linux' then 'Linux' end,
      case when ua ~* 'edg/' then 'Edge' when ua ~* 'opr/|opera' then 'Opera' when ua ~* 'firefox|fxios' then 'Firefox'
           when ua ~* 'samsungbrowser' then 'Samsung Internet' when ua ~* 'chrome|crios' then 'Chrome'
           when ua ~* 'safari' then 'Safari' end), '')
  end
  from (select coalesce(p_ua, '') as ua) x
$$;

-- why this account can't make a new link right now (null = it can)
create or replace function private.account_block(p_user uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from auth.users u where u.id = p_user and u.banned_until > now()) then 'This account is suspended.'
    when not (select s.new_links_open from private.settings s) then 'Making new short links is paused for the moment.'
    when exists (select 1 from private.account_controls c where c.user_id = p_user and c.links_paused) then 'Making new links is paused for this account.'
  end
$$;

-- the monthly link limit that actually applies: the admin's cap if set, else the plan's
create or replace function private.monthly_cap(p_user uuid, p_plan public.plans) returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((select c.monthly_cap from private.account_controls c where c.user_id = p_user), p_plan.links_per_month)
$$;


-- the admin's own lists in surprise mode: their claims stay hidden from the admin too,
-- exactly as they are in the gift list itself (seeing them here would spoil the surprise)
create or replace function private.claims_hidden(g public.lists) returns boolean
language sql stable set search_path = '' as $$
  select g.surprise_mode and g.owner_id = auth.uid()
$$;

revoke execute on all functions in schema private from public, anon, authenticated;

-- ---------- sign-ups: freeze switch and default plan ----------
create or replace function private.on_user_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(new.is_anonymous, false) and not (select s.signups_open from private.settings s) then
    raise exception 'Sign-ups are closed at the moment.' using errcode = 'P0001';
  end if;
  return new;
end $$;

create or replace function private.on_user_created() returns trigger
language plpgsql security definer set search_path = '' as $$
declare dp text;
begin
  select s.default_plan into dp from private.settings s;
  if dp is not null then
    insert into public.account_plans (user_id, plan_id, source) values (new.id, dp, 'manual') on conflict (user_id) do nothing;
  end if;
  return null;
end $$;

drop trigger if exists elfdisco_signup_guard on auth.users;
create trigger elfdisco_signup_guard before insert on auth.users for each row execute function private.on_user_insert();
drop trigger if exists elfdisco_default_plan on auth.users;
create trigger elfdisco_default_plan after insert on auth.users for each row execute function private.on_user_created();

-- ---------- public: used by the apps ----------
-- lets the sign-up form say "closed" before anyone fills it in
create or replace function public.site_status() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object('signups_open', s.signups_open) from private.settings s
$$;

-- each app calls this when it opens; feeds "last active", "apps used" and the activity charts
create or replace function public.record_seen(p_app text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); c text; d text;
begin
  if uid is null or p_app is null or p_app not in ('giftlist','links','mac','android','admin') then return; end if;
  c := nullif(upper(left(coalesce(private.req_header('cf-ipcountry'), ''), 2)), '');
  if c in ('XX', 'T1') then c := null; end if;                -- unknown / Tor
  d := private.device_label(private.req_header('user-agent'));
  insert into private.account_seen as s (user_id, app, first_country, last_country, last_device)
  values (uid, p_app, c, c, d)
  on conflict (user_id, app) do update set
    last_seen = now(), visits = s.visits + 1,
    last_country = coalesce(excluded.last_country, s.last_country),
    first_country = coalesce(s.first_country, excluded.first_country),
    last_device = coalesce(excluded.last_device, s.last_device);
  insert into private.account_days (user_id, day, app) values (uid, current_date, p_app) on conflict do nothing;
end $$;

-- ---------- admin: reading ----------
create or replace function public.admin_whoami() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then return json_build_object('admin', false); end if;
  return json_build_object('admin', true, 'id', auth.uid(), 'email', (select email from auth.users where id = auth.uid()));
end $$;

create or replace function public.admin_overview(p_days int default 30) returns json
language plpgsql stable security definer set search_path = '' as $$
declare days int := least(greatest(coalesce(p_days, 30), 7), 730); since date; prev date;
begin
  perform private.require_admin();
  since := current_date - (days - 1);
  prev := since - days;
  return json_build_object(
    'days', days,
    'totals', json_build_object(
      'accounts',      (select count(*) from auth.users),
      'accounts_new',  (select count(*) from auth.users where created_at >= since),
      'accounts_prev', (select count(*) from auth.users where created_at >= prev and created_at < since),
      'active',        (select count(distinct user_id) from private.account_days where day >= since),
      'active_prev',   (select count(distinct user_id) from private.account_days where day >= prev and day < since),
      'shortener',     (select count(*) from public.account_plans),
      'links',         (select count(*) from public.short_links),
      'links_new',     (select count(*) from public.short_links where created_at >= since),
      'links_prev',    (select count(*) from public.short_links where created_at >= prev and created_at < since),
      'clicks',        (select count(*) from public.short_link_clicks where not is_bot and clicked_at >= since),
      'clicks_prev',   (select count(*) from public.short_link_clicks where not is_bot and clicked_at >= prev and clicked_at < since),
      'previews',      (select count(*) from public.short_link_clicks where is_bot and clicked_at >= since),
      'lists',         (select count(*) from public.lists),
      'lists_new',     (select count(*) from public.lists where created_at >= since),
      'lists_prev',    (select count(*) from public.lists where created_at >= prev and created_at < since),
      'items',         (select count(*) from public.items),
      'claims',        (select count(*) from public.claims k join public.lists g on g.id = k.list_id
                          where k.created_at >= since and not private.claims_hidden(g)),
      'claims_prev',   (select count(*) from public.claims k join public.lists g on g.id = k.list_id
                          where k.created_at >= prev and k.created_at < since and not private.claims_hidden(g)),
      'claims_hidden', exists (select 1 from public.lists g where private.claims_hidden(g))
    ),
    'series', (
      with d as (select g::date as day from generate_series(since, current_date, interval '1 day') g),
      s as (select created_at::date as day, count(*) n from auth.users where created_at >= since group by 1),
      a as (select day, count(distinct user_id) n from private.account_days where day >= since group by 1),
      l as (select created_at::date as day, count(*) n from public.short_links where created_at >= since group by 1),
      c as (select clicked_at::date as day, count(*) n from public.short_link_clicks where not is_bot and clicked_at >= since group by 1),
      g as (select created_at::date as day, count(*) n from public.lists where created_at >= since group by 1),
      k as (select k.created_at::date as day, count(*) n from public.claims k join public.lists g on g.id = k.list_id
            where k.created_at >= since and not private.claims_hidden(g) group by 1)
      select json_agg(json_build_object('day', d.day, 'signups', coalesce(s.n, 0), 'active', coalesce(a.n, 0),
               'links', coalesce(l.n, 0), 'clicks', coalesce(c.n, 0), 'lists', coalesce(g.n, 0), 'claims', coalesce(k.n, 0)) order by d.day)
      from d left join s using (day) left join a using (day) left join l using (day) left join c using (day)
             left join g using (day) left join k using (day)
    ),
    'newest', coalesce((
      select json_agg(x) from (
        select u.id, u.email, u.created_at, p.username, p.display_name
        from auth.users u left join public.profiles p on p.id = u.id
        order by u.created_at desc limit 6) x), '[]'),
    'top_links', coalesce((
      select json_agg(x) from (
        select l.id, l.slug, d.hostname as host, l.destination, l.owner_id, u.email as owner_email, count(*) as clicks
        from public.short_link_clicks k
        join public.short_links l on l.id = k.link_id
        join public.short_domains d on d.id = l.domain_id
        join auth.users u on u.id = l.owner_id
        where not k.is_bot and k.clicked_at >= since
        group by l.id, d.hostname, u.email order by count(*) desc, l.slug limit 6) x), '[]'),
    'settings', (select json_build_object('signups_open', s.signups_open, 'new_links_open', s.new_links_open, 'default_plan', s.default_plan) from private.settings s)
  );
end $$;

create or replace function public.admin_accounts(p_search text default null, p_filter text default 'all',
  p_sort text default 'newest', p_limit int default 50, p_offset int default 0) returns json
language plpgsql stable security definer set search_path = '' as $$
declare q text := nullif(lower(btrim(coalesce(p_search, ''))), '');
        lim int := least(greatest(coalesce(p_limit, 50), 1), 200); off int := greatest(coalesce(p_offset, 0), 0);
begin
  perform private.require_admin();
  return (
    with base as (
      select u.id, u.email, u.created_at, u.last_sign_in_at, u.email_confirmed_at is not null as confirmed,
             coalesce(u.banned_until > now(), false) as banned,
             p.username, p.display_name, ap.plan_id,
             coalesce(c.links_paused, false) as paused, coalesce(c.links_suspended, false) as suspended,
             exists (select 1 from private.admins a where a.user_id = u.id) as is_admin,
             (select max(s.last_seen) from private.account_seen s where s.user_id = u.id) as last_seen,
             (select count(*) from public.short_links l where l.owner_id = u.id) as links,
             (select coalesce(sum(l.click_count), 0) from public.short_links l where l.owner_id = u.id) as clicks,
             (select count(*) from public.lists g where g.owner_id = u.id) as lists
      from auth.users u
      left join public.profiles p on p.id = u.id
      left join public.account_plans ap on ap.user_id = u.id
      left join private.account_controls c on c.user_id = u.id
      where q is null or strpos(lower(u.email), q) > 0 or strpos(lower(coalesce(p.username, '')), q) > 0
         or strpos(lower(coalesce(p.display_name, '')), q) > 0
    ), f as (
      select * from base where case coalesce(p_filter, 'all')
        when 'shortener' then plan_id is not null
        when 'restricted' then paused or suspended or banned
        when 'unconfirmed' then not confirmed
        else true end
    )
    select json_build_object('total', (select count(*) from f), 'rows', coalesce((
      select json_agg(r) from (
        select * from f order by
          case when p_sort = 'oldest' then created_at end asc,
          case when p_sort = 'active' then coalesce(last_seen, last_sign_in_at) end desc nulls last,
          case when p_sort = 'links' then links end desc,
          case when p_sort = 'clicks' then clicks end desc,
          case when p_sort = 'email' then lower(email) end asc,
          created_at desc
        limit lim offset off) r), '[]'))
  );
end $$;

create or replace function public.admin_account(p_id uuid) returns json
language plpgsql stable security definer set search_path = '' as $$
declare u auth.users; since date := current_date - 89;
begin
  perform private.require_admin();
  select * into u from auth.users where id = p_id;
  if u.id is null then raise exception 'Account not found.' using errcode = 'P0001'; end if;
  return json_build_object(
    'id', u.id, 'email', u.email, 'created_at', u.created_at, 'confirmed_at', u.email_confirmed_at,
    'last_sign_in_at', u.last_sign_in_at, 'banned', coalesce(u.banned_until > now(), false),
    'provider', u.raw_app_meta_data ->> 'provider',
    'signup_app', coalesce(u.raw_user_meta_data ->> 'signup_app',
                    (select s.app from private.account_seen s where s.user_id = u.id order by s.first_seen limit 1)),
    'signup_country', (select s.first_country from private.account_seen s where s.user_id = u.id order by s.first_seen limit 1),
    'last_seen', (select max(s.last_seen) from private.account_seen s where s.user_id = u.id),
    'is_admin', exists (select 1 from private.admins a where a.user_id = u.id),
    'is_me', u.id = auth.uid(),
    'profile', (select json_build_object('username', p.username, 'display_name', p.display_name) from public.profiles p where p.id = u.id),
    'plan', (select ap.plan_id from public.account_plans ap where ap.user_id = u.id),
    'plan_limit', (select pl.links_per_month from public.account_plans ap join public.plans pl on pl.id = ap.plan_id where ap.user_id = u.id),
    'controls', coalesce(
      (select json_build_object('links_paused', c.links_paused, 'links_suspended', c.links_suspended, 'monthly_cap', c.monthly_cap,
                                'note', c.note, 'updated_at', c.updated_at)
       from private.account_controls c where c.user_id = u.id),
      json_build_object('links_paused', false, 'links_suspended', false, 'monthly_cap', null, 'note', null, 'updated_at', null)),
    'links_this_month', (select count(*) from public.short_links l where l.owner_id = u.id and l.created_at >= date_trunc('month', now())),
    'counts', json_build_object(
      'links',  (select count(*) from public.short_links l where l.owner_id = u.id),
      'clicks', (select coalesce(sum(l.click_count), 0) from public.short_links l where l.owner_id = u.id),
      'lists',  (select count(*) from public.lists g where g.owner_id = u.id),
      'items',  (select count(*) from public.items i join public.lists g on g.id = i.list_id where g.owner_id = u.id),
      'claims', (select count(*) from public.claims k join public.lists g on g.id = k.list_id where g.owner_id = u.id and not private.claims_hidden(g)),
      'active_days', (select count(distinct d.day) from private.account_days d where d.user_id = u.id)),
    'apps', coalesce((
      select json_agg(json_build_object('app', s.app, 'first_seen', s.first_seen, 'last_seen', s.last_seen, 'visits', s.visits,
                                        'country', s.last_country, 'device', s.last_device) order by s.last_seen desc)
      from private.account_seen s where s.user_id = u.id), '[]'),
    'sessions', coalesce((
      select json_agg(json_build_object('created_at', s.created_at, 'last_active', greatest(s.updated_at, s.refreshed_at at time zone 'UTC'),
                                        'ip', host(s.ip), 'device', private.device_label(s.user_agent), 'user_agent', s.user_agent)
                      order by greatest(s.updated_at, s.refreshed_at at time zone 'UTC') desc nulls last)
      from auth.sessions s where s.user_id = u.id), '[]'),
    'lists', coalesce((
      select json_agg(x order by x.created_at desc) from (
        select g.id, g.slug, g.title, g.is_archived, g.surprise_mode, g.created_at, p.username,
               exists (select 1 from public.list_secrets ls where ls.list_id = g.id) as has_password,
               (select count(*) from public.items i where i.list_id = g.id) as items,
               case when private.claims_hidden(g) then null else (select count(*) from public.claims k where k.list_id = g.id) end as claims,
               private.claims_hidden(g) as claims_hidden
        from public.lists g join public.profiles p on p.id = g.owner_id where g.owner_id = u.id) x), '[]'),
    'links', coalesce((
      select json_agg(x order by x.created_at desc) from (
        select l.id, l.slug, d.hostname as host, l.destination, l.title, l.is_active, l.click_count, l.last_clicked_at,
               l.created_at, l.slug_kind
        from public.short_links l join public.short_domains d on d.id = l.domain_id
        where l.owner_id = u.id order by l.created_at desc limit 500) x), '[]'),
    'series', (
      with d as (select g::date as day from generate_series(since, current_date, interval '1 day') g),
      l as (select created_at::date as day, count(*) n from public.short_links where owner_id = u.id and created_at >= since group by 1),
      c as (select k.clicked_at::date as day, count(*) n from public.short_link_clicks k join public.short_links sl on sl.id = k.link_id
            where sl.owner_id = u.id and not k.is_bot and k.clicked_at >= since group by 1),
      a as (select ad.day, count(*) n from private.account_days ad where ad.user_id = u.id and ad.day >= since group by 1)
      select json_agg(json_build_object('day', d.day, 'links', coalesce(l.n, 0), 'clicks', coalesce(c.n, 0), 'active', coalesce(a.n, 0)) order by d.day)
      from d left join l using (day) left join c using (day) left join a using (day)
    ),
    'timeline', coalesce((
      select json_agg(t order by t.at desc) from (
        select * from (
          select u.created_at as at, 'signed_up' as kind, null::text as label, null::text as ref, null::jsonb as detail
          union all
          select g.created_at, 'list_created', g.title, '/giftlist/' || p.username || '/' || g.slug || '/', null
          from public.lists g join public.profiles p on p.id = g.owner_id where g.owner_id = u.id
          union all
          select e.at, 'link_' || e.action, coalesce(e.new_slug, l.slug), l.id::text,
                 jsonb_build_object('old_slug', e.old_slug, 'new_slug', e.new_slug, 'from', e.old_destination,
                                    'to', e.new_destination, 'by_admin', e.actor is distinct from u.id)
          from public.short_link_events e join public.short_links l on l.id = e.link_id where l.owner_id = u.id
          union all
          select s.created_at, 'signed_in', private.device_label(s.user_agent), null, null from auth.sessions s where s.user_id = u.id
          union all
          select a.at, 'admin', a.action, a.admin_email, a.detail from private.admin_audit a
          where a.target_type = 'account' and a.target_id = u.id::text
        ) all_events order by at desc limit 150) t), '[]')
  );
end $$;

create or replace function public.admin_links(p_search text default null, p_filter text default 'all',
  p_sort text default 'newest', p_limit int default 50, p_offset int default 0) returns json
language plpgsql stable security definer set search_path = '' as $$
declare q text := nullif(lower(btrim(coalesce(p_search, ''))), '');
        lim int := least(greatest(coalesce(p_limit, 50), 1), 200); off int := greatest(coalesce(p_offset, 0), 0);
begin
  perform private.require_admin();
  return (
    with f as (
      select l.id, l.slug, d.hostname as host, l.destination, l.title, l.is_active, l.click_count, l.last_clicked_at,
             l.created_at, l.slug_kind, l.owner_id, u.email as owner_email, p.display_name as owner_name,
             coalesce(c.links_suspended, false) as owner_suspended
      from public.short_links l
      join public.short_domains d on d.id = l.domain_id
      join auth.users u on u.id = l.owner_id
      left join public.profiles p on p.id = u.id
      left join private.account_controls c on c.user_id = l.owner_id
      where (q is null or strpos(lower(l.slug), q) > 0 or strpos(lower(l.destination), q) > 0
             or strpos(lower(coalesce(l.title, '')), q) > 0 or strpos(lower(u.email), q) > 0)
        and case coalesce(p_filter, 'all')
              when 'live' then l.is_active and not coalesce(c.links_suspended, false)
              when 'off' then not l.is_active or coalesce(c.links_suspended, false)
              when 'custom' then l.slug_kind = 'custom'
              else true end
    )
    select json_build_object('total', (select count(*) from f), 'rows', coalesce((
      select json_agg(r) from (
        select * from f order by
          case when p_sort = 'clicks' then click_count end desc,
          case when p_sort = 'recent' then last_clicked_at end desc nulls last,
          case when p_sort = 'oldest' then created_at end asc,
          created_at desc
        limit lim offset off) r), '[]'))
  );
end $$;

create or replace function public.admin_lists(p_search text default null, p_filter text default 'all',
  p_sort text default 'newest', p_limit int default 50, p_offset int default 0) returns json
language plpgsql stable security definer set search_path = '' as $$
declare q text := nullif(lower(btrim(coalesce(p_search, ''))), '');
        lim int := least(greatest(coalesce(p_limit, 50), 1), 200); off int := greatest(coalesce(p_offset, 0), 0);
begin
  perform private.require_admin();
  return (
    with f as (
      select g.id, g.slug, g.title, g.is_archived, g.surprise_mode, g.created_at, g.owner_id,
             p.username, p.display_name, u.email as owner_email,
             exists (select 1 from public.list_secrets ls where ls.list_id = g.id) as has_password,
             (select count(*) from public.items i where i.list_id = g.id) as items,
             (select count(*) from public.items i where i.list_id = g.id and i.taken) as taken,
             case when private.claims_hidden(g) then null else (select count(*) from public.claims k where k.list_id = g.id) end as claims,
             case when private.claims_hidden(g) then null else (select max(k.created_at) from public.claims k where k.list_id = g.id) end as last_claim,
             private.claims_hidden(g) as claims_hidden
      from public.lists g join public.profiles p on p.id = g.owner_id join auth.users u on u.id = g.owner_id
      where (q is null or strpos(lower(g.title), q) > 0 or strpos(lower(g.slug), q) > 0
             or strpos(lower(p.username), q) > 0 or strpos(lower(u.email), q) > 0)
        and case coalesce(p_filter, 'all') when 'live' then not g.is_archived when 'archived' then g.is_archived else true end
    )
    select json_build_object('total', (select count(*) from f), 'rows', coalesce((
      select json_agg(r) from (
        select * from f order by
          case when p_sort = 'items' then items end desc,
          case when p_sort = 'claims' then coalesce(claims, -1) end desc,
          case when p_sort = 'oldest' then created_at end asc,
          created_at desc
        limit lim offset off) r), '[]'))
  );
end $$;

create or replace function public.admin_link(p_id uuid, p_days int default 30) returns json
language plpgsql stable security definer set search_path = '' as $$
declare l public.short_links; days int := least(greatest(coalesce(p_days, 30), 1), 730); since timestamptz;
begin
  perform private.require_admin();
  select * into l from public.short_links where id = p_id;
  if l.id is null then raise exception 'Link not found.' using errcode = 'P0001'; end if;
  since := date_trunc('day', now()) - make_interval(days => days - 1);
  return json_build_object(
    'link', (select json_build_object('id', l.id, 'slug', l.slug, 'host', d.hostname, 'destination', l.destination, 'title', l.title,
               'is_active', l.is_active, 'slug_kind', l.slug_kind, 'redirect_code', l.redirect_code, 'click_count', l.click_count,
               'last_clicked_at', l.last_clicked_at, 'created_at', l.created_at, 'updated_at', l.updated_at, 'expires_at', l.expires_at,
               'owner_id', l.owner_id, 'owner_email', u.email, 'owner_name', p.display_name,
               'owner_suspended', coalesce(c.links_suspended, false))
             from public.short_domains d, auth.users u
             left join public.profiles p on p.id = u.id
             left join private.account_controls c on c.user_id = u.id
             where d.id = l.domain_id and u.id = l.owner_id),
    'events', coalesce((select json_agg(json_build_object('at', e.at, 'action', e.action, 'old_slug', e.old_slug, 'new_slug', e.new_slug,
               'from', e.old_destination, 'to', e.new_destination, 'by_admin', e.actor is distinct from l.owner_id) order by e.at desc)
             from public.short_link_events e where e.link_id = l.id), '[]'),
    'stats', json_build_object(
      'days', days,
      'total', (select count(*) from public.short_link_clicks where link_id = l.id and not is_bot and clicked_at >= since),
      'unique', (select count(distinct visitor_hash) from public.short_link_clicks where link_id = l.id and not is_bot and clicked_at >= since),
      'previews', (select count(*) from public.short_link_clicks where link_id = l.id and is_bot and clicked_at >= since),
      'daily', (select coalesce(json_agg(json_build_object('day', g::date, 'clicks', coalesce(c.n, 0)) order by g), '[]')
                from generate_series(since, date_trunc('day', now()), interval '1 day') g
                left join (select date_trunc('day', clicked_at) dd, count(*) n from public.short_link_clicks
                           where link_id = l.id and not is_bot and clicked_at >= since group by 1) c on c.dd = g),
      'countries', (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(country, '??') k, count(*) n from public.short_link_clicks where link_id = l.id and not is_bot and clicked_at >= since group by 1 order by 2 desc limit 8) x),
      'referrers', (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(referrer_host, 'direct') k, count(*) n from public.short_link_clicks where link_id = l.id and not is_bot and clicked_at >= since group by 1 order by 2 desc limit 8) x),
      'devices', (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(device, '?') k, count(*) n from public.short_link_clicks where link_id = l.id and not is_bot and clicked_at >= since group by 1 order by 2 desc) x))
  );
end $$;

create or replace function public.admin_audit(p_limit int default 100, p_offset int default 0) returns json
language plpgsql stable security definer set search_path = '' as $$
declare lim int := least(greatest(coalesce(p_limit, 100), 1), 500); off int := greatest(coalesce(p_offset, 0), 0);
begin
  perform private.require_admin();
  return json_build_object(
    'total', (select count(*) from private.admin_audit),
    'rows', coalesce((select json_agg(a) from (
      select a.id, a.at, a.admin_email, a.action, a.target_type, a.target_id, a.target_label, a.detail,
             (a.target_type = 'account' and exists (select 1 from auth.users u where u.id::text = a.target_id)) as target_exists
      from private.admin_audit a order by a.at desc, a.id desc limit lim offset off) a), '[]'));
end $$;

create or replace function public.admin_search(p_q text) returns json
language plpgsql stable security definer set search_path = '' as $$
declare q text := nullif(lower(btrim(coalesce(p_q, ''))), '');
begin
  perform private.require_admin();
  if q is null then return json_build_object('accounts', '[]'::json, 'links', '[]'::json, 'lists', '[]'::json); end if;
  return json_build_object(
    'accounts', coalesce((select json_agg(x) from (
      select u.id, u.email, p.username, p.display_name from auth.users u left join public.profiles p on p.id = u.id
      where strpos(lower(u.email), q) > 0 or strpos(lower(coalesce(p.username, '')), q) > 0 or strpos(lower(coalesce(p.display_name, '')), q) > 0
      order by u.created_at desc limit 5) x), '[]'),
    'links', coalesce((select json_agg(x) from (
      select l.id, l.slug, d.hostname as host, l.destination, l.owner_id from public.short_links l join public.short_domains d on d.id = l.domain_id
      where strpos(lower(l.slug), q) > 0 or strpos(lower(l.destination), q) > 0 or strpos(lower(coalesce(l.title, '')), q) > 0
      order by l.click_count desc, l.created_at desc limit 5) x), '[]'),
    'lists', coalesce((select json_agg(x) from (
      select g.id, g.slug, g.title, p.username, g.owner_id from public.lists g join public.profiles p on p.id = g.owner_id
      where strpos(lower(g.title), q) > 0 or strpos(lower(g.slug), q) > 0
      order by g.created_at desc limit 5) x), '[]'));
end $$;

create or replace function public.admin_settings() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_admin();
  return json_build_object(
    'settings', (select json_build_object('signups_open', s.signups_open, 'new_links_open', s.new_links_open,
                                          'default_plan', s.default_plan, 'updated_at', s.updated_at) from private.settings s),
    'plans', (select json_agg(row_to_json(p) order by case p.id when 'free' then 1 when 'premium' then 2 else 3 end) from public.plans p),
    'plan_counts', coalesce((select json_object_agg(plan_id, n) from (select plan_id, count(*) n from public.account_plans group by 1) x), '{}'),
    'reserved', coalesce((select json_agg(json_build_object('slug', r.slug, 'reason', r.reason) order by r.slug) from public.reserved_slugs r), '[]'));
end $$;

-- ---------- admin: changing things ----------
create or replace function private.account_email(p_user uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare em text;
begin
  select email into em from auth.users where id = p_user;
  if em is null then raise exception 'Account not found.' using errcode = 'P0001'; end if;
  return em;
end $$;
revoke execute on function private.account_email(uuid) from public, anon, authenticated;

-- the admin account can't be banned or deleted, by itself or anyone
create or replace function private.guard_target(p_user uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from private.admins a where a.user_id = p_user) then
    raise exception 'That''s the admin account.' using errcode = 'P0001';
  end if;
end $$;
revoke execute on function private.guard_target(uuid) from public, anon, authenticated;

create or replace function public.admin_set_plan(p_user uuid, p_plan text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare em text; old text; np text := nullif(btrim(coalesce(p_plan, '')), '');
begin
  perform private.require_admin();
  em := private.account_email(p_user);
  select plan_id into old from public.account_plans where user_id = p_user;
  if np is null then
    delete from public.account_plans where user_id = p_user;
  else
    if not exists (select 1 from public.plans where id = np) then raise exception 'Unknown plan.' using errcode = 'P0001'; end if;
    insert into public.account_plans (user_id, plan_id, status, source) values (p_user, np, 'active', 'manual')
    on conflict (user_id) do update set plan_id = excluded.plan_id, status = 'active', source = 'manual', updated_at = now();
  end if;
  if old is distinct from np then
    perform private.audit('plan_changed', 'account', p_user::text, em, jsonb_build_object('from', old, 'to', np));
  end if;
  return json_build_object('plan', np);
end $$;

create or replace function public.admin_set_controls(p_user uuid, p_links_paused boolean default null,
  p_links_suspended boolean default null, p_monthly_cap int default null, p_clear_cap boolean default false,
  p_note text default null) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare em text; o private.account_controls; n private.account_controls; uid uuid;
begin
  uid := private.require_admin();
  em := private.account_email(p_user);
  if p_monthly_cap is not null and (p_monthly_cap < 0 or p_monthly_cap > 100000) then
    raise exception 'The limit must be between 0 and 100,000.' using errcode = 'P0001';
  end if;
  select * into o from private.account_controls where user_id = p_user;
  insert into private.account_controls as c (user_id, links_paused, links_suspended, monthly_cap, note, updated_by)
  values (p_user, coalesce(p_links_paused, false), coalesce(p_links_suspended, false),
          case when p_clear_cap then null else p_monthly_cap end, nullif(btrim(coalesce(p_note, '')), ''), uid)
  on conflict (user_id) do update set
    links_paused    = coalesce(p_links_paused, c.links_paused),
    links_suspended = coalesce(p_links_suspended, c.links_suspended),
    monthly_cap     = case when p_clear_cap then null else coalesce(p_monthly_cap, c.monthly_cap) end,
    note            = case when p_note is null then c.note else nullif(btrim(p_note), '') end,
    updated_at = now(), updated_by = uid
  returning * into n;

  if coalesce(o.links_paused, false) <> n.links_paused then
    perform private.audit(case when n.links_paused then 'links_paused' else 'links_unpaused' end, 'account', p_user::text, em);
  end if;
  if coalesce(o.links_suspended, false) <> n.links_suspended then
    perform private.audit(case when n.links_suspended then 'links_suspended' else 'links_restored' end, 'account', p_user::text, em,
      jsonb_build_object('links', (select count(*) from public.short_links where owner_id = p_user)));
  end if;
  if o.monthly_cap is distinct from n.monthly_cap then
    perform private.audit(case when n.monthly_cap is null then 'cap_cleared' else 'cap_set' end, 'account', p_user::text, em,
      jsonb_build_object('from', o.monthly_cap, 'to', n.monthly_cap));
  end if;
  if o.note is distinct from n.note then
    perform private.audit('note_updated', 'account', p_user::text, em);
  end if;
  return json_build_object('links_paused', n.links_paused, 'links_suspended', n.links_suspended,
                           'monthly_cap', n.monthly_cap, 'note', n.note, 'updated_at', n.updated_at);
end $$;

create or replace function public.admin_set_banned(p_user uuid, p_banned boolean, p_suspend_links boolean default false) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare em text; ended int := 0; uid uuid;
begin
  uid := private.require_admin();
  em := private.account_email(p_user);
  perform private.guard_target(p_user);
  if p_banned then
    update auth.users set banned_until = now() + interval '100 years' where id = p_user;
    delete from auth.sessions where user_id = p_user;
    get diagnostics ended = row_count;
    if p_suspend_links then
      insert into private.account_controls as c (user_id, links_suspended, updated_by) values (p_user, true, uid)
      on conflict (user_id) do update set links_suspended = true, updated_at = now(), updated_by = uid;
    end if;
    perform private.audit('banned', 'account', p_user::text, em, jsonb_build_object('sessions_ended', ended, 'links_suspended', p_suspend_links));
  else
    update auth.users set banned_until = null where id = p_user;
    perform private.audit('unbanned', 'account', p_user::text, em);
  end if;
  return json_build_object('banned', p_banned, 'sessions_ended', ended);
end $$;

create or replace function public.admin_sign_out(p_user uuid) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare em text; ended int;
begin
  perform private.require_admin();
  em := private.account_email(p_user);
  delete from auth.sessions where user_id = p_user;
  get diagnostics ended = row_count;
  perform private.audit('signed_out', 'account', p_user::text, em, jsonb_build_object('sessions', ended));
  return json_build_object('sessions_ended', ended);
end $$;

create or replace function public.admin_delete_account(p_user uuid, p_confirm text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare em text; nl int; ng int;
begin
  perform private.require_admin();
  em := private.account_email(p_user);
  perform private.guard_target(p_user);
  if lower(btrim(coalesce(p_confirm, ''))) <> lower(em) then
    raise exception 'Type the account''s email address to confirm.' using errcode = 'P0001';
  end if;
  select count(*) into nl from public.short_links where owner_id = p_user;
  select count(*) into ng from public.lists where owner_id = p_user;
  delete from auth.users where id = p_user;                         -- everything they own goes with it
  perform private.audit('account_deleted', 'account', p_user::text, em, jsonb_build_object('links', nl, 'lists', ng));
  return json_build_object('deleted', true);
end $$;

create or replace function public.admin_set_link_active(p_link uuid, p_active boolean) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare l public.short_links; host text;
begin
  perform private.require_admin();
  select * into l from public.short_links where id = p_link;
  if l.id is null then raise exception 'Link not found.' using errcode = 'P0001'; end if;
  select hostname into host from public.short_domains where id = l.domain_id;
  if l.is_active is distinct from p_active then
    update public.short_links set is_active = p_active, updated_at = now() where id = p_link;
    insert into public.short_link_events (link_id, actor, action) values (p_link, auth.uid(), case when p_active then 'enabled' else 'disabled' end);
    perform private.audit(case when p_active then 'link_enabled' else 'link_disabled' end, 'link', p_link::text, host || '/' || l.slug,
      jsonb_build_object('owner', l.owner_id));
  end if;
  return json_build_object('is_active', p_active);
end $$;

create or replace function public.admin_delete_link(p_link uuid) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare l public.short_links; host text;
begin
  perform private.require_admin();
  select * into l from public.short_links where id = p_link;
  if l.id is null then raise exception 'Link not found.' using errcode = 'P0001'; end if;
  select hostname into host from public.short_domains where id = l.domain_id;
  delete from public.short_links where id = p_link;
  perform private.audit('link_deleted', 'link', p_link::text, host || '/' || l.slug,
    jsonb_build_object('destination', l.destination, 'clicks', l.click_count, 'owner', l.owner_id));
  return json_build_object('deleted', true);
end $$;

create or replace function public.admin_update_settings(p_signups_open boolean default null, p_new_links_open boolean default null,
  p_default_plan text default null, p_set_default_plan boolean default false) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare o private.settings; n private.settings; uid uuid; dp text := nullif(btrim(coalesce(p_default_plan, '')), '');
begin
  uid := private.require_admin();
  if p_set_default_plan and dp is not null and not exists (select 1 from public.plans where id = dp) then
    raise exception 'Unknown plan.' using errcode = 'P0001';
  end if;
  select * into o from private.settings;
  update private.settings set
    signups_open   = coalesce(p_signups_open, signups_open),
    new_links_open = coalesce(p_new_links_open, new_links_open),
    default_plan   = case when p_set_default_plan then dp else default_plan end,
    updated_at = now(), updated_by = uid
  where id   -- the single settings row (the API refuses UPDATE without WHERE)
  returning * into n;
  if o.signups_open <> n.signups_open then
    perform private.audit(case when n.signups_open then 'signups_opened' else 'signups_closed' end, 'site', null, null);
  end if;
  if o.new_links_open <> n.new_links_open then
    perform private.audit(case when n.new_links_open then 'new_links_opened' else 'new_links_closed' end, 'site', null, null);
  end if;
  if o.default_plan is distinct from n.default_plan then
    perform private.audit('default_plan_changed', 'site', null, null, jsonb_build_object('from', o.default_plan, 'to', n.default_plan));
  end if;
  return json_build_object('signups_open', n.signups_open, 'new_links_open', n.new_links_open, 'default_plan', n.default_plan, 'updated_at', n.updated_at);
end $$;

create or replace function public.admin_reserved_add(p_slug text, p_reason text default 'site') returns json
language plpgsql volatile security definer set search_path = '' as $$
declare s text := lower(btrim(coalesce(p_slug, ''))); r text := coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'site');
begin
  perform private.require_admin();
  if s !~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$' or length(s) > 64 then
    raise exception 'Use letters, numbers and dashes only.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.reserved_slugs where slug = s) then
    raise exception '"%" is already reserved.', s using errcode = 'P0001';
  end if;
  insert into public.reserved_slugs (slug, reason) values (s, r);   -- reserved_guard refuses words a link already uses
  perform private.audit('reserved_added', 'reserved', s, s, jsonb_build_object('reason', r));
  return json_build_object('slug', s, 'reason', r);
end $$;

create or replace function public.admin_reserved_remove(p_slug text) returns json
language plpgsql volatile security definer set search_path = '' as $$
declare s text := lower(btrim(coalesce(p_slug, ''))); r text;
begin
  perform private.require_admin();
  delete from public.reserved_slugs where slug = s returning reason into r;
  if r is null then raise exception 'That word isn''t reserved.' using errcode = 'P0001'; end if;
  perform private.audit('reserved_removed', 'reserved', s, s, jsonb_build_object('reason', r));
  return json_build_object('slug', s);
end $$;

-- ---------- permissions ----------
revoke all on function
  public.site_status(), public.record_seen(text), public.admin_whoami(), public.admin_overview(int),
  public.admin_accounts(text,text,text,int,int), public.admin_account(uuid), public.admin_link(uuid,int), public.admin_links(text,text,text,int,int),
  public.admin_lists(text,text,text,int,int), public.admin_audit(int,int), public.admin_search(text), public.admin_settings(),
  public.admin_set_plan(uuid,text), public.admin_set_controls(uuid,boolean,boolean,int,boolean,text),
  public.admin_set_banned(uuid,boolean,boolean), public.admin_sign_out(uuid), public.admin_delete_account(uuid,text),
  public.admin_set_link_active(uuid,boolean), public.admin_delete_link(uuid),
  public.admin_update_settings(boolean,boolean,text,boolean), public.admin_reserved_add(text,text), public.admin_reserved_remove(text)
from public, anon, authenticated;

grant execute on function public.site_status() to anon, authenticated;
grant execute on function
  public.record_seen(text), public.admin_whoami(), public.admin_overview(int),
  public.admin_accounts(text,text,text,int,int), public.admin_account(uuid), public.admin_link(uuid,int), public.admin_links(text,text,text,int,int),
  public.admin_lists(text,text,text,int,int), public.admin_audit(int,int), public.admin_search(text), public.admin_settings(),
  public.admin_set_plan(uuid,text), public.admin_set_controls(uuid,boolean,boolean,int,boolean,text),
  public.admin_set_banned(uuid,boolean,boolean), public.admin_sign_out(uuid), public.admin_delete_account(uuid,text),
  public.admin_set_link_active(uuid,boolean), public.admin_delete_link(uuid),
  public.admin_update_settings(boolean,boolean,text,boolean), public.admin_reserved_add(text,text), public.admin_reserved_remove(text)
to authenticated;

-- the one admin (run once by hand):
-- insert into private.admins (user_id) select id from auth.users where email = 'ed@elfdisco.com';
