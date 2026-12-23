-- =====================================================================
--  elfdisco link shortener: schema, rules and functions
--  Applied as Supabase migrations; kept here as the record of truth.
--
--  Design notes
--  * Every link belongs to an account and a domain. Moving a public
--    version to its own domain later means adding a row to short_domains;
--    existing elfdisco.com links keep working.
--  * What an account may do comes from its plan (plans + account_plans).
--    No plan row = no shortener access (gift-list users). Payments later
--    only need to write account_plans (source = stripe / app_store / ...).
--  * All writes go through SECURITY DEFINER functions, so the rules live
--    in one place, whichever app (web, Mac, Android) is calling.
--  * Clicks never store an IP address: a daily-rotating salted hash gives
--    approximate unique visitors without tracking anyone.
-- =====================================================================

create schema if not exists private;   -- not exposed through the API
revoke all on schema private from public, anon, authenticated;

-- ---------- plans ----------
create table if not exists public.plans (
  id                     text primary key,
  name                   text not null,
  can_shorten            boolean not null default false,
  custom_slugs           boolean not null default false,   -- choose your own link name
  min_custom_slug_length int     not null default 4,
  links_per_month        int,                               -- null = unlimited
  analytics_days         int     not null default 30,
  custom_domains         boolean not null default false,
  api_access             boolean not null default false,
  created_at             timestamptz not null default now()
);
insert into public.plans (id,name,can_shorten,custom_slugs,min_custom_slug_length,links_per_month,analytics_days,custom_domains,api_access) values
  ('owner',  'Owner',   true, true,  1, null, 3650, true,  true),
  ('premium','Premium', true, true,  3, null,  730, true,  true),
  ('free',   'Free',    true, false, 4,   50,   30, false, false)
on conflict (id) do nothing;

create table if not exists public.account_plans (
  user_id            uuid primary key references auth.users(id) on delete cascade,
  plan_id            text not null references public.plans(id),
  status             text not null default 'active' check (status in ('active','trialing','past_due','cancelled')),
  source             text not null default 'manual' check (source in ('manual','stripe','app_store','google_play')),
  external_ref       text,
  current_period_end timestamptz,
  updated_at         timestamptz not null default now()
);

-- ---------- domains ----------
create table if not exists public.short_domains (
  id          uuid primary key default gen_random_uuid(),
  hostname    text not null unique check (hostname = lower(hostname)),
  owner_id    uuid references auth.users(id) on delete cascade,   -- null = shared site domain
  is_default  boolean not null default false,
  verified_at timestamptz,
  created_at  timestamptz not null default now()
);
insert into public.short_domains (hostname, is_default, verified_at)
  values ('elfdisco.com', true, now()) on conflict (hostname) do nothing;

-- ---------- reserved words ----------
create table if not exists public.reserved_slugs (
  slug   text primary key check (slug = lower(slug)),
  reason text not null
);

-- Reserved words, in three groups. Anything with a dot or slash can never be a link name anyway
-- (those are files and folders), so files like favicon.ico are covered without listing them.
insert into public.reserved_slugs (slug, reason)
select w, 'site' from unnest(array[
  'giftlist','links','api','app','apps','admin','account','accounts','auth','login','logout','signin','signout','signup',
  'register','settings','dashboard','profile','me','help','support','faq','about','contact','terms','privacy','legal',
  'cookies','security','status','docs','blog','news','pricing','plans','premium','upgrade','billing','checkout',
  'download','downloads','mac','android','ios','static','assets','public','images','img','css','js','fonts','media',
  'files','uploads','cdn','www','mail','email','webmail','smtp','root','new','edit','create','shorten','short','qr',
  'stats','analytics','report','abuse','robots','sitemap','favicon','manifest','well-known','vercel','index','home',
  'test','dev','staging','preview','elfdisco','null','undefined','icon-auto','iconauto'
]) w
union all
select w, 'kept for future site routes' from unnest(array['a','b','c','g','l','p','r','s','u','go','to','x']) w
on conflict (slug) do nothing;

-- a word can only be reserved if no link is already using it
create or replace function private.reserved_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.short_links where slug = new.slug) then
    raise exception 'A short link already uses "%"; rename it before reserving the word.', new.slug;
  end if;
  return new;
end $$;
drop trigger if exists reserved_guard on public.reserved_slugs;
create trigger reserved_guard before insert or update on public.reserved_slugs for each row execute function private.reserved_guard();

-- ---------- links ----------
create table if not exists public.short_links (
  id              uuid primary key default gen_random_uuid(),
  domain_id       uuid not null references public.short_domains(id),
  slug            text not null check (slug ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$' and length(slug) between 1 and 64),
  slug_kind       text not null check (slug_kind in ('random','custom')),
  destination     text not null check (destination ~* '^https?://' and length(destination) <= 4096),
  owner_id        uuid not null references auth.users(id) on delete cascade,
  title           text check (length(title) <= 200),
  redirect_code   smallint not null default 302 check (redirect_code in (301,302,307,308)),
  is_active       boolean not null default true,
  expires_at      timestamptz,
  click_count     bigint not null default 0,
  last_clicked_at timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (domain_id, slug)
);
create index if not exists short_links_owner_idx on public.short_links (owner_id, created_at desc);

create table if not exists public.short_link_events (
  id              bigint generated always as identity primary key,
  link_id         uuid not null references public.short_links(id) on delete cascade,
  at              timestamptz not null default now(),
  actor           uuid,
  action          text not null,              -- created / edited / disabled / enabled
  old_destination text,
  new_destination text,
  old_slug        text,
  new_slug        text
);
create index if not exists short_link_events_link_idx on public.short_link_events (link_id, at desc);

create table if not exists public.short_link_clicks (
  id            bigint generated always as identity primary key,
  link_id       uuid not null references public.short_links(id) on delete cascade,
  clicked_at    timestamptz not null default now(),
  is_bot        boolean not null default false,  -- link previews (WhatsApp, Slack…) are logged but not counted
  country       text,
  referrer_host text,
  device        text,
  browser       text,
  os            text,
  visitor_hash  text                             -- salted, rotates daily; never an IP address
);
create index if not exists short_link_clicks_link_idx on public.short_link_clicks (link_id, clicked_at desc);

create table if not exists private.click_salts (
  day  date primary key,
  salt bytea not null default extensions.gen_random_bytes(16)
);

-- ---------- row-level security ----------
alter table public.plans             enable row level security;
alter table public.account_plans     enable row level security;
alter table public.short_domains     enable row level security;
alter table public.reserved_slugs    enable row level security;
alter table public.short_links       enable row level security;
alter table public.short_link_events enable row level security;
alter table public.short_link_clicks enable row level security;

drop policy if exists p_plans_read on public.plans;
create policy p_plans_read on public.plans for select using (true);
drop policy if exists p_account_plans_own on public.account_plans;
create policy p_account_plans_own on public.account_plans for select using (user_id = auth.uid());
drop policy if exists p_short_domains_read on public.short_domains;
create policy p_short_domains_read on public.short_domains for select using (owner_id is null or owner_id = auth.uid());
drop policy if exists p_reserved_read on public.reserved_slugs;
create policy p_reserved_read on public.reserved_slugs for select using (true);
drop policy if exists p_short_links_own_read on public.short_links;
create policy p_short_links_own_read on public.short_links for select using (owner_id = auth.uid());
drop policy if exists p_short_links_own_delete on public.short_links;
create policy p_short_links_own_delete on public.short_links for delete using (owner_id = auth.uid());
drop policy if exists p_events_own on public.short_link_events;
create policy p_events_own on public.short_link_events for select using (exists (select 1 from public.short_links l where l.id = link_id and l.owner_id = auth.uid()));
drop policy if exists p_clicks_own on public.short_link_clicks;
create policy p_clicks_own on public.short_link_clicks for select using (exists (select 1 from public.short_links l where l.id = link_id and l.owner_id = auth.uid()));

-- only reads (and deleting your own links) happen directly; everything else goes through the functions below
-- (Supabase grants anon/authenticated everything on new public tables, so start from nothing)
revoke all on public.plans, public.account_plans, public.short_domains, public.reserved_slugs,
  public.short_links, public.short_link_events, public.short_link_clicks from public, anon, authenticated;
grant select on public.plans, public.reserved_slugs to anon, authenticated;
grant select on public.account_plans, public.short_domains, public.short_links, public.short_link_events, public.short_link_clicks to authenticated;
grant delete on public.short_links to authenticated;

-- ---------- helpers (private) ----------
create or replace function private.current_plan(p_user uuid)
returns public.plans language sql stable security definer set search_path = public as $$
  select p.* from public.account_plans a join public.plans p on p.id = a.plan_id
   where a.user_id = p_user and a.status in ('active','trialing')
$$;

-- tidy a pasted link; returns null if it isn't a usable web address
create or replace function private.normalize_destination(p_url text)
returns text language plpgsql immutable as $$
declare u text := btrim(coalesce(p_url,''));
begin
  if u = '' then return null; end if;
  if u !~* '^[a-z][a-z0-9+.-]*:' then u := 'https://' || u; end if;   -- "bbc.co.uk/news" → https://
  if u !~* '^https?://[^\s/?#]+\.[^\s/?#]+' and u !~* '^https?://localhost' then return null; end if;
  if u ~ '\s' or length(u) > 4096 then return null; end if;
  return u;
end $$;

-- why a link name can't be used (null = fine)
create or replace function private.slug_problem(p_slug text, p_plan public.plans, p_domain uuid, p_except uuid)
returns text language plpgsql stable security definer set search_path = public as $$
begin
  if p_slug is null or p_slug = '' then return 'empty'; end if;
  if p_slug !~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$' then return 'invalid'; end if;
  if length(p_slug) > 64 then return 'too_long'; end if;
  if length(p_slug) < p_plan.min_custom_slug_length then return 'too_short'; end if;
  if exists (select 1 from public.reserved_slugs r where r.slug = p_slug) then return 'reserved'; end if;
  if exists (select 1 from public.short_links l where l.domain_id = p_domain and l.slug = p_slug and l.id is distinct from p_except) then return 'taken'; end if;
  return null;
end $$;

create or replace function private.slug_message(p_problem text, p_plan public.plans)
returns text language sql immutable as $$
  select case p_problem
    when 'empty'     then 'Give the link a name.'
    when 'invalid'   then 'Use letters, numbers and dashes only (no spaces), starting and ending with a letter or number.'
    when 'too_long'  then 'That name is too long (64 characters max).'
    when 'too_short' then 'That name is too short (at least ' || p_plan.min_custom_slug_length || ' characters).'
    when 'reserved'  then 'That name is reserved for the site itself.'
    when 'taken'     then 'That name is already in use.'
    else 'That name can''t be used.' end
$$;

-- would this destination loop back into the shortener?
create or replace function private.is_loop(p_dest text)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare h text; path text;
begin
  h := lower(substring(p_dest from '^[a-zA-Z]+://([^/:?#]+)'));
  h := regexp_replace(h, '^www\.', '');
  if not exists (select 1 from public.short_domains d where d.hostname = h) then return false; end if;
  path := coalesce(substring(p_dest from '^[a-zA-Z]+://[^/?#]+(/[^?#]*)'), '/');
  if path ~ '^/[A-Za-z0-9-]+/?$' then
    return not exists (select 1 from public.reserved_slugs r where r.slug = lower(regexp_replace(path, '^/|/$', '', 'g')));
  end if;
  return false;
end $$;

create or replace function private.random_slug(p_len int)
returns text language plpgsql volatile as $$
declare alphabet text := 'abcdefghjkmnpqrstuvwxyz23456789'; b bytea := extensions.gen_random_bytes(p_len); s text := ''; i int;
begin
  for i in 0..p_len-1 loop s := s || substr(alphabet, 1 + (get_byte(b, i) % length(alphabet)), 1); end loop;
  return s;
end $$;

create or replace function private.resolve_domain(p_domain text, p_user uuid, p_plan public.plans)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare d public.short_domains;
begin
  if p_domain is null or btrim(p_domain) = '' then
    select * into d from public.short_domains where is_default limit 1;
  else
    select * into d from public.short_domains where hostname = lower(regexp_replace(btrim(p_domain), '^www\.', ''));
  end if;
  if d.id is null then raise exception 'Unknown domain.' using errcode = 'P0001'; end if;
  if d.owner_id is not null and (d.owner_id <> p_user or not p_plan.custom_domains) then
    raise exception 'You can''t use that domain.' using errcode = 'P0001';
  end if;
  return d.id;
end $$;

-- ---------- public functions (the API every client uses) ----------

-- what the signed-in account can do, and how much of this month's allowance is used.
-- links_per_month is the limit that actually applies (an admin cap overrides the plan's);
-- "blocked" says why new links can't be made right now, if they can't (see admin.sql).
create or replace function public.shortlink_account()
returns json language plpgsql stable security definer set search_path = public as $$
declare pl public.plans; used int;
begin
  if auth.uid() is null then return null; end if;
  pl := private.current_plan(auth.uid());
  if pl.id is null then return json_build_object('plan', null); end if;
  pl.links_per_month := private.monthly_cap(auth.uid(), pl);
  select count(*) into used from public.short_links where owner_id = auth.uid() and created_at >= date_trunc('month', now());
  return json_build_object('plan', row_to_json(pl), 'links_this_month', used, 'blocked', private.account_block(auth.uid()),
    'domains', (select coalesce(json_agg(json_build_object('hostname', hostname, 'is_default', is_default) order by is_default desc, hostname), '[]')
                  from public.short_domains where owner_id is null or (owner_id = auth.uid() and pl.custom_domains)));
end $$;

-- live check while typing a custom name
create or replace function public.shortlink_slug_status(p_slug text, p_domain text default null, p_except uuid default null)
returns json language plpgsql stable security definer set search_path = public as $$
declare pl public.plans; dom uuid; s text := lower(btrim(coalesce(p_slug,''))); prob text;
begin
  pl := private.current_plan(auth.uid());
  if pl.id is null or not pl.can_shorten then return json_build_object('ok', false, 'problem', 'no_access', 'message', 'Short links aren''t enabled for this account.'); end if;
  if not pl.custom_slugs then return json_build_object('ok', false, 'problem', 'not_on_plan', 'message', 'Choosing your own link name isn''t included in your plan.'); end if;
  dom := private.resolve_domain(p_domain, auth.uid(), pl);
  prob := private.slug_problem(s, pl, dom, p_except);
  return json_build_object('ok', prob is null, 'slug', s, 'problem', prob, 'message', case when prob is null then 'Available' else private.slug_message(prob, pl) end);
end $$;

create or replace function public.shortlink_create(p_destination text, p_slug text default null, p_title text default null, p_domain text default null)
returns public.short_links language plpgsql volatile security definer set search_path = public as $$
declare pl public.plans; uid uuid := auth.uid(); dest text; dom uuid; s text; prob text; used int; row public.short_links; tries int := 0;
begin
  if uid is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  pl := private.current_plan(uid);
  if pl.id is null or not pl.can_shorten then raise exception 'Short links aren''t enabled for this account.' using errcode = 'P0001'; end if;
  prob := private.account_block(uid);
  if prob is not null then raise exception '%', prob using errcode = 'P0001'; end if;
  pl.links_per_month := private.monthly_cap(uid, pl);
  if pl.links_per_month is not null then
    select count(*) into used from public.short_links where owner_id = uid and created_at >= date_trunc('month', now());
    if used >= pl.links_per_month then
      raise exception '%', case when pl.links_per_month = 0 then 'Making new links isn''t available for this account.'
                                else format('You''ve used this month''s %s links.', pl.links_per_month) end using errcode = 'P0001';
    end if;
  end if;
  dest := private.normalize_destination(p_destination);
  if dest is null then raise exception 'That doesn''t look like a web address.' using errcode = 'P0001'; end if;
  if private.is_loop(dest) then raise exception 'That''s already a short link.' using errcode = 'P0001'; end if;
  dom := private.resolve_domain(p_domain, uid, pl);

  if p_slug is not null and btrim(p_slug) <> '' then
    if not pl.custom_slugs then raise exception 'Choosing your own link name isn''t included in your plan.' using errcode = 'P0001'; end if;
    s := lower(btrim(p_slug));
    prob := private.slug_problem(s, pl, dom, null);
    if prob is not null then raise exception '%', private.slug_message(prob, pl) using errcode = 'P0001'; end if;
    insert into public.short_links (domain_id, slug, slug_kind, destination, owner_id, title)
      values (dom, s, 'custom', dest, uid, nullif(btrim(p_title), '')) returning * into row;
  else
    loop
      tries := tries + 1;
      s := private.random_slug(case when tries > 6 then 7 else 6 end);
      continue when exists (select 1 from public.reserved_slugs r where r.slug = s);
      begin
        insert into public.short_links (domain_id, slug, slug_kind, destination, owner_id, title)
          values (dom, s, 'random', dest, uid, nullif(btrim(p_title), '')) returning * into row;
        exit;
      exception when unique_violation then
        if tries > 12 then raise; end if;
      end;
    end loop;
  end if;
  insert into public.short_link_events (link_id, actor, action, new_destination, new_slug) values (row.id, uid, 'created', row.destination, row.slug);
  return row;
end $$;

create or replace function public.shortlink_update(
  p_id uuid, p_destination text default null, p_slug text default null, p_title text default null,
  p_is_active boolean default null, p_expires_at timestamptz default null, p_clear_expiry boolean default false)
returns public.short_links language plpgsql volatile security definer set search_path = public as $$
declare pl public.plans; uid uuid := auth.uid(); old public.short_links; dest text; s text; prob text; row public.short_links;
begin
  select * into old from public.short_links where id = p_id and owner_id = uid;
  if old.id is null then raise exception 'Link not found.' using errcode = 'P0001'; end if;
  pl := private.current_plan(uid);
  if pl.id is null then raise exception 'Short links aren''t enabled for this account.' using errcode = 'P0001'; end if;

  dest := old.destination;
  if p_destination is not null then
    dest := private.normalize_destination(p_destination);
    if dest is null then raise exception 'That doesn''t look like a web address.' using errcode = 'P0001'; end if;
    if private.is_loop(dest) then raise exception 'That''s already a short link.' using errcode = 'P0001'; end if;
  end if;
  s := old.slug;
  if p_slug is not null and lower(btrim(p_slug)) <> old.slug then
    if not pl.custom_slugs then raise exception 'Choosing your own link name isn''t included in your plan.' using errcode = 'P0001'; end if;
    s := lower(btrim(p_slug));
    prob := private.slug_problem(s, pl, old.domain_id, old.id);
    if prob is not null then raise exception '%', private.slug_message(prob, pl) using errcode = 'P0001'; end if;
  end if;

  update public.short_links set
      destination = dest,
      slug        = s,
      slug_kind   = case when s <> old.slug then 'custom' else slug_kind end,
      title       = case when p_title is null then title else nullif(btrim(p_title), '') end,
      is_active   = coalesce(p_is_active, is_active),
      expires_at  = case when p_clear_expiry then null else coalesce(p_expires_at, expires_at) end,
      updated_at  = now()
    where id = old.id returning * into row;

  if row.destination <> old.destination or row.slug <> old.slug then
    insert into public.short_link_events (link_id, actor, action, old_destination, new_destination, old_slug, new_slug)
      values (row.id, uid, 'edited', old.destination, row.destination, old.slug, row.slug);
  end if;
  if row.is_active <> old.is_active then
    insert into public.short_link_events (link_id, actor, action) values (row.id, uid, case when row.is_active then 'enabled' else 'disabled' end);
  end if;
  return row;
end $$;

-- the redirect: look the link up and record the click in one round trip
create or replace function public.shortlink_resolve(p_host text, p_slug text, p_ip text default null,
  p_user_agent text default null, p_referrer text default null, p_country text default null)
returns table (destination text, redirect_code int)
language plpgsql volatile security definer set search_path = public as $$
declare l public.short_links; ua text := coalesce(p_user_agent, ''); bot boolean; salt bytea; ref text;
begin
  select sl.* into l from public.short_links sl join public.short_domains d on d.id = sl.domain_id
   where d.hostname = lower(regexp_replace(coalesce(p_host,''), '^www\.', '')) and sl.slug = lower(coalesce(p_slug,''))
     and sl.is_active and (sl.expires_at is null or sl.expires_at > now())
     and not exists (select 1 from private.account_controls c where c.user_id = sl.owner_id and c.links_suspended);
  if l.id is null then return; end if;

  bot := ua = '' or ua ~* '(bot|crawl|spider|slurp|preview|facebookexternalhit|whatsapp|telegram|discord|slack|skype|linkedin|embedly|quora|pinterest|vkshare|curl|wget|python-requests|headless|monitor)';
  insert into private.click_salts (day) values (current_date) on conflict (day) do nothing;
  delete from private.click_salts where day < current_date - 1;   -- old salts gone: old hashes can't be re-identified
  select cs.salt into salt from private.click_salts cs where cs.day = current_date;
  ref := lower(substring(coalesce(p_referrer,'') from '^[a-zA-Z]+://([^/:?#]+)'));

  insert into public.short_link_clicks (link_id, is_bot, country, referrer_host, device, browser, os, visitor_hash)
  values (l.id, bot, nullif(upper(left(coalesce(p_country,''), 2)), ''), nullif(regexp_replace(coalesce(ref,''), '^www\.', ''), ''),
    case when bot then 'bot' when ua ~* 'ipad|tablet' then 'tablet' when ua ~* 'mobi|iphone|android' then 'mobile' else 'desktop' end,
    case when ua ~* 'edg/' then 'Edge' when ua ~* 'opr/|opera' then 'Opera' when ua ~* 'firefox|fxios' then 'Firefox'
         when ua ~* 'chrome|crios' then 'Chrome' when ua ~* 'safari' then 'Safari' else 'Other' end,
    case when ua ~* 'iphone|ipad|ios' then 'iOS' when ua ~* 'android' then 'Android' when ua ~* 'mac os x|macintosh' then 'macOS'
         when ua ~* 'windows' then 'Windows' when ua ~* 'linux' then 'Linux' else 'Other' end,
    case when p_ip is null then null else left(encode(extensions.digest(convert_to(p_ip || '|' || ua, 'UTF8') || salt, 'sha256'), 'hex'), 20) end);

  if not bot then update public.short_links set click_count = click_count + 1, last_clicked_at = now() where id = l.id; end if;
  destination := l.destination; redirect_code := l.redirect_code; return next;
end $$;

-- click stats for one link, limited to the plan's analytics history
create or replace function public.shortlink_stats(p_id uuid, p_days int default 30)
returns json language plpgsql stable security definer set search_path = public as $$
declare pl public.plans; days int; since timestamptz;
begin
  if not exists (select 1 from public.short_links where id = p_id and owner_id = auth.uid()) then
    raise exception 'Link not found.' using errcode = 'P0001'; end if;
  pl := private.current_plan(auth.uid());
  days := least(greatest(coalesce(p_days, 30), 1), coalesce(pl.analytics_days, 30));
  since := date_trunc('day', now()) - make_interval(days => days - 1);
  return json_build_object(
    'days', days,
    'total', (select count(*) from public.short_link_clicks where link_id = p_id and not is_bot and clicked_at >= since),
    'unique', (select count(distinct visitor_hash) from public.short_link_clicks where link_id = p_id and not is_bot and clicked_at >= since),
    'previews', (select count(*) from public.short_link_clicks where link_id = p_id and is_bot and clicked_at >= since),
    'daily', (select coalesce(json_agg(json_build_object('day', d::date, 'clicks', coalesce(c.n,0)) order by d), '[]')
                from generate_series(since, date_trunc('day', now()), interval '1 day') d
                left join (select date_trunc('day', clicked_at) dd, count(*) n from public.short_link_clicks
                            where link_id = p_id and not is_bot and clicked_at >= since group by 1) c on c.dd = d),
    'countries', (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(country,'??') k, count(*) n from public.short_link_clicks where link_id = p_id and not is_bot and clicked_at >= since group by 1 order by 2 desc limit 8) x),
    'referrers', (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(referrer_host,'direct') k, count(*) n from public.short_link_clicks where link_id = p_id and not is_bot and clicked_at >= since group by 1 order by 2 desc limit 8) x),
    'devices',   (select coalesce(json_agg(x order by x.n desc), '[]') from (select coalesce(device,'?') k, count(*) n from public.short_link_clicks where link_id = p_id and not is_bot and clicked_at >= since group by 1 order by 2 desc) x)
  );
end $$;

-- keep-alive for the daily scheduled job (a real query, so Supabase counts it as activity)
create or replace function public.ping()
returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from public.short_domains
$$;

revoke all on function public.shortlink_account(), public.shortlink_slug_status(text,text,uuid),
  public.shortlink_create(text,text,text,text), public.shortlink_update(uuid,text,text,text,boolean,timestamptz,boolean),
  public.shortlink_resolve(text,text,text,text,text,text), public.shortlink_stats(uuid,int), public.ping() from public, anon, authenticated;
grant execute on function public.shortlink_account(), public.shortlink_slug_status(text,text,uuid),
  public.shortlink_create(text,text,text,text), public.shortlink_update(uuid,text,text,text,boolean,timestamptz,boolean),
  public.shortlink_stats(uuid,int) to authenticated;
grant execute on function public.shortlink_resolve(text,text,text,text,text,text), public.ping() to anon, authenticated;

-- gift list: usernames that clash with its own pages can't be taken
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'profiles_username_not_reserved') then
    alter table public.profiles add constraint profiles_username_not_reserved check (username not in
      ('signin','signup','setup','new','settings','account','admin','api','help','about','login','logout','links','giftlist'));
  end if;
end $$;

-- private helpers: no direct execution, fixed search paths
revoke execute on all functions in schema private from public, anon, authenticated;
alter default privileges in schema private revoke execute on functions from public;
alter function private.normalize_destination(text) set search_path = '';
alter function private.slug_message(text, public.plans) set search_path = '';
alter function private.random_slug(int) set search_path = '';

-- the site owner (run once by hand; payments will write this table later)
-- insert into public.account_plans (user_id, plan_id) values ('<ed''s user id>', 'owner');
