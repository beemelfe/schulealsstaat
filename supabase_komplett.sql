-- =====================================================================
--  SCHULSTAAT – Datenbank-Setup für Supabase (Version 5)
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Enthält: Beiträge, Abstimmungen, Folgen, Benachrichtigungen, Ansichten, private Chats, Profilbilder,
--  Protokoll, automatische Erkennung, Timeouts mit Verwarnung.
--  Datenschutz: Chats sind privat. Die Verwaltung sieht nur Nachrichten,
--  die automatisch erkannt oder von einem Teilnehmer gemeldet wurden.
--  Chatten kann man nur mit Personen, denen man folgt.
-- =====================================================================

-- ---------- Tabellen ----------
create table public.profiles (
  id           uuid primary key references auth.users(id) on delete cascade,
  username     text not null unique check (username ~ '^[a-z0-9_]{3,20}$'),
  display_name text not null check (char_length(display_name) between 1 and 40),
  klasse       text check (char_length(klasse) <= 10),
  bio          text check (char_length(bio) <= 160),
  avatar_path  text,
  role         text not null default 'buerger'
               check (role in ('buerger','journalist','politiker','beamter','lehrkraft')),
  is_admin     boolean not null default false,
  banned       boolean not null default false,
  timeout_until timestamptz,                      -- zeitweise Sperre (Timeout)
  created_at   timestamptz not null default now()
);

-- Wem folgt wer (bevorzugt im Feed)
create table public.follows (
  follower_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  followee_id uuid not null references public.profiles(id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (follower_id, followee_id),
  check (follower_id <> followee_id)
);
create index follows_followee_idx on public.follows (followee_id);

-- Verwarnungen bei Timeouts (nur der Betroffene und die Verwaltung sehen sie)
create table public.warnings (
  id           bigint generated always as identity primary key,
  user_id      uuid not null references public.profiles(id) on delete cascade,
  created_at   timestamptz not null default now(),
  until        timestamptz not null,
  reason       text,
  acknowledged boolean not null default false
);
create index warnings_user_idx on public.warnings (user_id, acknowledged);

create table public.invite_codes (
  code      text primary key check (code = upper(code)),
  max_uses  int  not null default 1 check (max_uses >= 1),
  uses      int  not null default 0,
  role      text not null default 'buerger'
            check (role in ('buerger','journalist','politiker','beamter','lehrkraft'))
);

create table public.posts (
  id         bigint generated always as identity primary key,
  author_id  uuid   not null default auth.uid() references public.profiles(id) on delete cascade,
  parent_id  bigint references public.posts(id) on delete cascade,   -- gesetzt = Antwort
  kind       text   not null default 'post' check (kind in ('post','poll')),
  content    text   not null check (char_length(content) between 1 and 500),
  image_path text,
  pinned     boolean not null default false,
  created_at timestamptz not null default now()
);
create index posts_created_idx on public.posts (created_at desc);
create index posts_parent_idx  on public.posts (parent_id);
create index posts_author_idx  on public.posts (author_id);
create index posts_kind_idx    on public.posts (kind);

-- Benachrichtigungen (neuer Follower, Erwähnung in einem Beitrag). Nur Trigger schreiben hinein.
create table public.notifications (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  actor_id   uuid not null references public.profiles(id) on delete cascade,
  type       text not null check (type in ('follow','mention')),
  post_id    bigint references public.posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  read       boolean not null default false
);
create index notifications_user_idx on public.notifications (user_id, id desc);

-- Wer hat welchen Beitrag im Feed gesehen (für Ansichten-Zähler und "schon gesehen")
create table public.post_views (
  post_id bigint not null references public.posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  first_seen timestamptz not null default now(),
  last_seen  timestamptz not null default now(),
  primary key (post_id, user_id)
);
create index post_views_user_idx on public.post_views (user_id, last_seen desc);

-- Abstimmungen: Frage = Text des Beitrags
create table public.polls (
  post_id bigint primary key references public.posts(id) on delete cascade,
  ends_at timestamptz                                  -- null = ohne Ende
);
create table public.poll_options (
  id       bigint generated always as identity primary key,
  post_id  bigint not null references public.polls(post_id) on delete cascade,
  label    text   not null check (char_length(label) between 1 and 60),
  position int    not null default 0
);
create index poll_options_post_idx on public.poll_options (post_id);
create table public.poll_votes (
  post_id    bigint not null references public.polls(post_id) on delete cascade,
  user_id    uuid   not null references public.profiles(id) on delete cascade,
  option_id  bigint not null references public.poll_options(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create table public.likes (
  post_id    bigint not null references public.posts(id) on delete cascade,
  user_id    uuid   not null default auth.uid() references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);
create index likes_user_idx on public.likes (user_id);

create table public.bookmarks (
  post_id    bigint not null references public.posts(id) on delete cascade,
  user_id    uuid   not null default auth.uid() references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create table public.reports (
  id          bigint generated always as identity primary key,
  post_id     bigint references public.posts(id) on delete cascade,
  message_id  bigint,                                  -- gemeldete Chat-Nachricht (ohne Fremdschlüssel)
  reported_user_id uuid,                               -- bei Nachrichten: der Absender
  context     jsonb,                                   -- bei Nachrichten: die letzten Nachrichten davor (Momentaufnahme)
  reporter_id uuid   not null default auth.uid() references public.profiles(id) on delete cascade,
  reason      text   not null check (char_length(reason) between 1 and 300),
  resolved    boolean not null default false,
  created_at  timestamptz not null default now(),
  check (post_id is not null or message_id is not null)
);
create index reports_open_idx on public.reports (resolved);

-- Direktnachrichten
create table public.messages (
  id           bigint generated always as identity primary key,
  sender_id    uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  content      text not null check (char_length(content) between 1 and 1000),
  created_at   timestamptz not null default now(),
  read_at      timestamptz,
  check (sender_id <> recipient_id)
);
create index messages_sender_idx    on public.messages (sender_id, created_at desc);
create index messages_recipient_idx on public.messages (recipient_id, created_at desc);

-- Wortfilter / automatische Erkennung
create table public.moderation_rules (
  id         bigint generated always as identity primary key,
  pattern    text not null,
  category   text not null,
  severity   text not null check (severity in ('niedrig','mittel','hoch')),
  raw        boolean not null default false,     -- true = Originaltext prüfen (z. B. Telefonnummern)
  builtin    boolean not null default false,
  term       text,                               -- bei eigenen Begriffen das Wort
  created_at timestamptz not null default now()
);
create table public.flags (
  id           bigint generated always as identity primary key,
  created_at   timestamptz not null default now(),
  source       text not null check (source in ('post','message')),
  source_id    bigint not null,
  user_id      uuid not null,                    -- Autor / Absender (bewusst ohne Fremdschlüssel: Beweise bleiben)
  recipient_id uuid,
  content      text not null,
  category     text not null,
  severity     text not null,
  matched      text,
  status       text not null default 'offen' check (status in ('offen','erledigt'))
);
create index flags_status_idx on public.flags (status, created_at desc);

-- Protokoll: unveränderlich, enthält auch gelöschte Inhalte
create table public.audit_log (
  id             bigint generated always as identity primary key,
  created_at     timestamptz not null default now(),
  actor_id       uuid,
  action         text not null,
  subject_type   text,
  subject_id     bigint,
  target_user_id uuid,
  content        text,
  details        jsonb not null default '{}'::jsonb
);
create index audit_actor_idx  on public.audit_log (actor_id, id desc);
create index audit_target_idx on public.audit_log (target_user_id, id desc);
create index audit_action_idx on public.audit_log (action, id desc);

-- ---------- Hilfsfunktionen ----------
create function public.is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select coalesce((select is_admin from public.profiles where id = auth.uid()), false)
$$;

create function public.is_banned() returns boolean
language sql security definer stable set search_path = public as $$
  select coalesce((select banned or coalesce(timeout_until > now(), false) from public.profiles where id = auth.uid()), true)
$$;

-- Text für die Erkennung normalisieren (Kleinschreibung, "l33tspeak", d.u.m.m, dummmm)
create function public.norm_text(t text) returns text
language sql immutable as $$
  select regexp_replace(
           regexp_replace(
             translate(lower(coalesce(t, '')), '@0134$57', 'aoieasst'),
             '(?<=[a-zäöüß0-9])[.\-_*·](?=[a-zäöüß0-9])', '', 'g'),
           '(.)\1{2,}', '\1\1', 'g')
$$;

-- Prüft einen Text und liefert den schwerwiegendsten Treffer (oder nichts)
create function public.moderate(txt text) returns table(category text, severity text, matched text)
language plpgsql stable security definer set search_path = public as $$
declare r record; n text := public.norm_text(txt); l text := lower(coalesce(txt, '')); s text; m text;
begin
  for r in select mr.* from public.moderation_rules mr
           order by case mr.severity when 'hoch' then 3 when 'mittel' then 2 else 1 end desc, mr.id
  loop
    begin
      s := case when r.raw then l else n end;
      if s ~* r.pattern then
        m := substring(s from '(' || r.pattern || ')');
        category := r.category; severity := r.severity; matched := coalesce(m, '');
        return next;
        return;
      end if;
    exception when others then
      continue;   -- eine kaputte eigene Regel darf nie das Posten verhindern
    end;
  end loop;
end $$;

create function public.flag_content(src text, sid bigint, uid uuid, rid uuid, txt text) returns void
language plpgsql security definer set search_path = public as $$
declare m record;
begin
  select * into m from public.moderate(txt);
  if found then
    insert into public.flags (source, source_id, user_id, recipient_id, content, category, severity, matched)
    values (src, sid, uid, rid, txt, m.category, m.severity, m.matched);
  end if;
end $$;

-- Neue eigene Begriffe vorab auf gültige Schreibweise prüfen
create function public.check_rule() returns trigger
language plpgsql as $$
begin
  perform '' ~* new.pattern;
  return new;
exception when others then
  raise exception 'Ungültiger Begriff';
end $$;
create trigger rules_check before insert on public.moderation_rules
  for each row execute function public.check_rule();

-- ---------- Admin-Funktionen (alle protokolliert) ----------
create function public.set_banned(target uuid, value boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  update public.profiles set banned = value where id = target and not is_admin;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id)
  values (auth.uid(), case when value then 'admin_ban' else 'admin_unban' end, 'user', target);
end $$;

create function public.set_role(target uuid, new_role text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if new_role not in ('buerger','journalist','politiker','beamter','lehrkraft') then raise exception 'Ungültige Rolle'; end if;
  update public.profiles set role = new_role where id = target;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, details)
  values (auth.uid(), 'admin_role', 'user', target, jsonb_build_object('role', new_role));
end $$;

create function public.set_pinned(target bigint, value boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  update public.posts set pinned = value where id = target and parent_id is null;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, details)
  values (auth.uid(), 'admin_pin', 'post', target, jsonb_build_object('pinned', value));
end $$;

create function public.admin_clear_avatar(target uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  update public.profiles set avatar_path = null where id = target;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id)
  values (auth.uid(), 'admin_avatar_clear', 'user', target);
end $$;

-- Timeout: zeitweise Sperre mit Verwarnung (0 Minuten = Timeout aufheben)
create function public.set_timeout(target uuid, minutes int, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if minutes is null or minutes < 0 or minutes > 10080 then raise exception 'Ungültige Dauer'; end if;
  if minutes = 0 then
    update public.profiles set timeout_until = null where id = target;
  else
    update public.profiles set timeout_until = now() + make_interval(mins => minutes) where id = target and not is_admin;
    insert into public.warnings (user_id, until, reason)
    values (target, now() + make_interval(mins => minutes), nullif(btrim(coalesce(p_reason, '')), ''));
  end if;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, content, details)
  values (auth.uid(), 'admin_timeout', 'user', target, nullif(btrim(coalesce(p_reason, '')), ''), jsonb_build_object('minutes', minutes));
end $$;

-- Betroffene bestätigen, dass sie die Verwarnung gelesen haben
create function public.ack_warnings() returns void
language sql security definer set search_path = public as $$
  update public.warnings set acknowledged = true where user_id = auth.uid() and not acknowledged
$$;

-- Eine Chat-Nachricht melden: nur Teilnehmer, es wird ein Ausschnitt (letzte 6 Nachrichten) gesichert
create function public.report_message(p_message bigint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.messages%rowtype; ctx jsonb;
begin
  select * into m from public.messages where id = p_message;
  if not found or auth.uid() is null or auth.uid() not in (m.sender_id, m.recipient_id) then
    raise exception 'Nicht erlaubt';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'sender_id', x.sender_id, 'content', x.content, 'created_at', x.created_at) order by x.id), '[]'::jsonb)
    into ctx
    from (select * from public.messages
           where ((sender_id = m.sender_id and recipient_id = m.recipient_id) or (sender_id = m.recipient_id and recipient_id = m.sender_id))
             and id <= m.id
           order by id desc limit 6) x;
  insert into public.reports (message_id, reported_user_id, context, reporter_id, reason)
  values (p_message, m.sender_id, ctx, auth.uid(), left(p_reason, 300));
end $$;

-- Die Verwaltung darf nur Nachrichten löschen, die erkannt oder gemeldet wurden
create function public.admin_delete_message(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m public.messages%rowtype;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if not exists (select 1 from public.flags where source = 'message' and source_id = p_id)
     and not exists (select 1 from public.reports where message_id = p_id) then
    raise exception 'Nur erkannte oder gemeldete Nachrichten können gelöscht werden';
  end if;
  select * into m from public.messages where id = p_id;
  if found then
    delete from public.messages where id = p_id;
    insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
    values (auth.uid(), 'message_delete', 'message', p_id, m.sender_id, m.content, jsonb_build_object('by_admin', true));
  end if;
end $$;

-- ---------- Abstimmungen ----------
create function public.create_poll(p_content text, p_options text[], p_ends_at timestamptz) returns bigint
language plpgsql security definer set search_path = public as $$
declare pid bigint; opt text; i int := 0; clean text[] := '{}';
begin
  if auth.uid() is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if p_options is null then raise exception 'Eine Abstimmung braucht 2 bis 6 Antworten'; end if;
  foreach opt in array p_options loop
    opt := btrim(opt);
    if opt <> '' then clean := array_append(clean, left(opt, 60)); end if;
  end loop;
  if coalesce(array_length(clean, 1), 0) < 2 or array_length(clean, 1) > 6 then
    raise exception 'Eine Abstimmung braucht 2 bis 6 Antworten';
  end if;
  if p_ends_at is not null and p_ends_at <= now() then raise exception 'Das Ende muss in der Zukunft liegen'; end if;
  insert into public.posts (author_id, content, kind) values (auth.uid(), p_content, 'poll') returning id into pid;
  insert into public.polls (post_id, ends_at) values (pid, p_ends_at);
  foreach opt in array clean loop
    i := i + 1;
    insert into public.poll_options (post_id, label, position) values (pid, opt, i);
  end loop;
  update public.audit_log
     set details = details || jsonb_build_object('options', to_jsonb(clean), 'ends_at', p_ends_at)
   where subject_type = 'post' and subject_id = pid and action = 'poll_create';
  return pid;
end $$;

create function public.vote(p_post bigint, p_option bigint) returns void
language plpgsql security definer set search_path = public as $$
declare e timestamptz;
begin
  if auth.uid() is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  select ends_at into e from public.polls where post_id = p_post;
  if not found then raise exception 'Abstimmung nicht gefunden'; end if;
  if e is not null and e <= now() then raise exception 'Diese Abstimmung ist beendet'; end if;
  if not exists (select 1 from public.poll_options where id = p_option and post_id = p_post) then
    raise exception 'Ungültige Antwort';
  end if;
  begin
    insert into public.poll_votes (post_id, user_id, option_id) values (p_post, auth.uid(), p_option);
  exception when unique_violation then
    raise exception 'Du hast schon abgestimmt';
  end;
end $$;

-- Ergebnisse nur als Summen (wer was gewählt hat, sehen nur Admins im Protokoll)
create function public.poll_results(p_posts bigint[]) returns table(post_id bigint, option_id bigint, votes bigint)
language sql stable security definer set search_path = public as $$
  select o.post_id, o.id, count(v.user_id)
    from public.poll_options o
    left join public.poll_votes v on v.option_id = o.id
   where o.post_id = any(p_posts)
   group by o.post_id, o.id
$$;

-- Zähler für Likes, Antworten, Ansichten und Follower der Autoren mehrerer Beiträge auf einmal
create function public.post_counts(p_ids bigint[])
returns table(post_id bigint, likes bigint, replies bigint, views bigint, author_followers bigint)
language sql stable security definer set search_path = public as $$
  select p.id,
         (select count(*) from public.likes l where l.post_id = p.id),
         (select count(*) from public.posts r where r.parent_id = p.id),
         (select count(*) from public.post_views v where v.post_id = p.id and v.user_id <> p.author_id),
         (select count(*) from public.follows f where f.followee_id = p.author_id)
    from public.posts p where p.id = any(p_ids)
$$;

-- Beiträge als gesehen markieren (Autoren zählen sich nicht selbst mit)
create function public.mark_seen(p_ids bigint[]) returns void
language sql security definer set search_path = public as $$
  insert into public.post_views (post_id, user_id)
  select p.id, auth.uid() from public.posts p
   where p.id = any(p_ids[1:100]) and auth.uid() is not null and not public.is_banned()
  on conflict (post_id, user_id) do update set last_seen = now()
$$;

-- Benachrichtigungen als gelesen markieren
create function public.mark_notifications_read() returns void
language sql security definer set search_path = public as $$
  update public.notifications set read = true where user_id = auth.uid() and not read
$$;

-- ---------- Registrierung NUR mit gültigem Einladungscode ----------
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.invite_codes%rowtype;
begin
  select * into c from public.invite_codes
   where code = upper(trim(coalesce(new.raw_user_meta_data->>'code', ''))) for update;
  if not found or c.uses >= c.max_uses then
    raise exception 'Ungültiger oder aufgebrauchter Einladungscode';
  end if;
  update public.invite_codes set uses = uses + 1 where code = c.code;
  insert into public.profiles (id, username, display_name, klasse, role)
  values (new.id,
          lower(new.raw_user_meta_data->>'username'),
          left(new.raw_user_meta_data->>'display_name', 40),
          left(new.raw_user_meta_data->>'klasse', 10),
          c.role);
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- Protokoll- und Erkennungs-Trigger ----------
create function public.trg_posts_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (new.author_id,
          case when new.kind = 'poll' then 'poll_create' when new.parent_id is not null then 'reply_create' else 'post_create' end,
          'post', new.id,
          (select p.author_id from public.posts p where p.id = new.parent_id),
          new.content,
          jsonb_build_object('parent_id', new.parent_id, 'has_image', new.image_path is not null));
  perform public.flag_content('post', new.id, new.author_id, null, new.content);
  return null;
end $$;
create trigger posts_after_insert after insert on public.posts
  for each row execute function public.trg_posts_insert();

create function public.trg_posts_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (coalesce(auth.uid(), old.author_id), 'post_delete', 'post', old.id, old.author_id, old.content,
          jsonb_build_object('parent_id', old.parent_id, 'kind', old.kind,
                             'by_admin', (auth.uid() is not null and auth.uid() <> old.author_id),
                             'original_created_at', old.created_at, 'had_image', old.image_path is not null));
  return null;
end $$;
create trigger posts_after_delete after delete on public.posts
  for each row execute function public.trg_posts_delete();

create function public.trg_votes_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (new.user_id, 'vote', 'post', new.post_id,
          (select p.author_id from public.posts p where p.id = new.post_id),
          (select p.content from public.posts p where p.id = new.post_id),
          jsonb_build_object('option_id', new.option_id,
                             'option', (select o.label from public.poll_options o where o.id = new.option_id)));
  return null;
end $$;
create trigger votes_after_insert after insert on public.poll_votes
  for each row execute function public.trg_votes_insert();

-- Neuer Follower -> Benachrichtigung
create function public.trg_follows_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.notifications where user_id = new.followee_id and actor_id = new.follower_id and type = 'follow' and not read;
  insert into public.notifications (user_id, actor_id, type) values (new.followee_id, new.follower_id, 'follow');
  return null;
end $$;
create trigger follows_after_insert after insert on public.follows
  for each row execute function public.trg_follows_insert();

-- Erwähnung (@benutzername) in einem Beitrag -> Benachrichtigung
create function public.trg_posts_mentions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, actor_id, type, post_id)
  select distinct pr.id, new.author_id, 'mention', new.id
    from regexp_matches(lower(new.content), '@([a-z0-9_]{3,20})', 'g') m
    join public.profiles pr on pr.username = m[1]
   where pr.id <> new.author_id;
  return null;
end $$;
create trigger posts_after_insert_mentions after insert on public.posts
  for each row execute function public.trg_posts_mentions();

-- Chats werden NICHT protokolliert. Nur die automatische Erkennung prüft den Text.
create function public.trg_messages_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.flag_content('message', new.id, new.sender_id, new.recipient_id, new.content);
  return null;
end $$;
create trigger messages_after_insert after insert on public.messages
  for each row execute function public.trg_messages_insert();

create function public.trg_reports_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content)
  values (new.reporter_id, 'report_create', case when new.post_id is null then 'message' else 'post' end,
          coalesce(new.post_id, new.message_id),
          coalesce(new.reported_user_id, (select p.author_id from public.posts p where p.id = new.post_id)), new.reason);
  return null;
end $$;
create trigger reports_after_insert after insert on public.reports
  for each row execute function public.trg_reports_insert();

-- ---------- Spam-Bremsen ----------
create function public.rate_limit_posts() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.posts
       where author_id = new.author_id and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'Zu viele Beiträge – bitte kurz warten.';
  end if;
  return new;
end $$;
create trigger posts_rate_limit before insert on public.posts
  for each row execute function public.rate_limit_posts();

create function public.rate_limit_messages() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.messages
       where sender_id = new.sender_id and created_at > now() - interval '1 minute') >= 30 then
    raise exception 'Zu viele Nachrichten – bitte kurz warten.';
  end if;
  return new;
end $$;
create trigger messages_rate_limit before insert on public.messages
  for each row execute function public.rate_limit_messages();

-- ---------- Zugriffsrechte ----------
-- Grundsatz: erst alles entziehen, dann gezielt erlauben. So kann niemand
-- sich zum Admin machen, Zähler fälschen oder das Protokoll verändern.
alter table public.profiles         enable row level security;
alter table public.follows          enable row level security;
alter table public.warnings         enable row level security;
alter table public.notifications    enable row level security;
alter table public.post_views       enable row level security;
alter table public.invite_codes     enable row level security;
alter table public.posts            enable row level security;
alter table public.polls            enable row level security;
alter table public.poll_options     enable row level security;
alter table public.poll_votes       enable row level security;
alter table public.likes            enable row level security;
alter table public.bookmarks        enable row level security;
alter table public.reports          enable row level security;
alter table public.messages         enable row level security;
alter table public.moderation_rules enable row level security;
alter table public.flags            enable row level security;
alter table public.audit_log        enable row level security;

revoke all on all tables    in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

grant select on public.follows, public.warnings, public.notifications, public.post_views to authenticated;
grant update (read) on public.notifications to authenticated;
grant insert (followee_id) on public.follows to authenticated;
grant delete on public.follows to authenticated;
grant select on public.profiles, public.posts, public.polls, public.poll_options, public.poll_votes,
                public.likes, public.bookmarks, public.reports, public.messages, public.invite_codes,
                public.moderation_rules, public.flags, public.audit_log to authenticated;
grant update (display_name, klasse, bio, avatar_path) on public.profiles to authenticated;
grant insert (content, parent_id, image_path) on public.posts to authenticated;
grant delete on public.posts to authenticated;
grant insert (post_id) on public.likes     to authenticated;
grant delete          on public.likes     to authenticated;
grant insert (post_id) on public.bookmarks to authenticated;
grant delete          on public.bookmarks to authenticated;
grant insert (post_id, reason) on public.reports to authenticated;
grant update (resolved) on public.reports to authenticated;
grant delete on public.reports to authenticated;
grant insert (recipient_id, content) on public.messages to authenticated;
grant update (read_at) on public.messages to authenticated;
grant delete on public.messages to authenticated;
grant insert (code, max_uses, role) on public.invite_codes to authenticated;
grant delete on public.invite_codes to authenticated;
grant insert (pattern, category, severity, raw, term) on public.moderation_rules to authenticated;
grant delete on public.moderation_rules to authenticated;
grant update (status) on public.flags to authenticated;

grant execute on function public.is_admin(), public.is_banned(),
  public.create_poll(text, text[], timestamptz), public.vote(bigint, bigint), public.poll_results(bigint[]),
  public.set_banned(uuid, boolean), public.set_role(uuid, text), public.set_pinned(bigint, boolean),
  public.admin_clear_avatar(uuid), public.set_timeout(uuid, int, text), public.ack_warnings(), public.post_counts(bigint[]),
  public.report_message(bigint, text), public.admin_delete_message(bigint),
  public.mark_seen(bigint[]), public.mark_notifications_read() to authenticated;

-- ---------- Zugriffsregeln (Row Level Security) ----------
create policy "profiles lesen" on public.profiles for select to authenticated using (true);
create policy "profil ändern"  on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

create policy "folgen lesen"     on public.follows for select to authenticated using (true);
create policy "folgen setzen"    on public.follows for insert to authenticated
  with check (follower_id = auth.uid() and not public.is_banned());
create policy "folgen entfernen" on public.follows for delete to authenticated using (follower_id = auth.uid());

create policy "benachrichtigungen lesen" on public.notifications for select to authenticated using (user_id = auth.uid());
create policy "benachrichtigungen gelesen" on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "gesehen lesen" on public.post_views for select to authenticated using (user_id = auth.uid());
create policy "verwarnungen lesen" on public.warnings for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy "posts lesen"     on public.posts for select to authenticated using (true);
create policy "posts schreiben" on public.posts for insert to authenticated
  with check (author_id = auth.uid() and not public.is_banned() and kind = 'post');
create policy "posts löschen"   on public.posts for delete to authenticated
  using (author_id = auth.uid() or public.is_admin());

create policy "umfragen lesen"  on public.polls        for select to authenticated using (true);
create policy "optionen lesen"  on public.poll_options for select to authenticated using (true);
create policy "stimmen lesen"   on public.poll_votes   for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

create policy "likes lesen"     on public.likes for select to authenticated using (true);
create policy "likes setzen"    on public.likes for insert to authenticated
  with check (user_id = auth.uid() and not public.is_banned());
create policy "likes entfernen" on public.likes for delete to authenticated using (user_id = auth.uid());

create policy "bookmarks lesen"     on public.bookmarks for select to authenticated using (user_id = auth.uid());
create policy "bookmarks setzen"    on public.bookmarks for insert to authenticated with check (user_id = auth.uid());
create policy "bookmarks entfernen" on public.bookmarks for delete to authenticated using (user_id = auth.uid());

create policy "melden"            on public.reports for insert to authenticated with check (reporter_id = auth.uid());
create policy "meldungen ansehen" on public.reports for select to authenticated using (public.is_admin());
create policy "meldung erledigen" on public.reports for update to authenticated using (public.is_admin());
create policy "meldung löschen"   on public.reports for delete to authenticated using (public.is_admin());

-- Chats sind privat: nur Absender und Empfänger. Die Verwaltung sieht nur erkannte
-- (Tabelle flags) oder gemeldete Nachrichten (Tabelle reports), nie den ganzen Chat.
create policy "chats lesen"   on public.messages for select to authenticated
  using (sender_id = auth.uid() or recipient_id = auth.uid());
create policy "chats senden"  on public.messages for insert to authenticated
  with check (sender_id = auth.uid() and not public.is_banned()
              and exists (select 1 from public.follows f where f.follower_id = auth.uid() and f.followee_id = recipient_id));
create policy "chats gelesen" on public.messages for update to authenticated
  using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());
create policy "chats löschen" on public.messages for delete to authenticated
  using (sender_id = auth.uid());

create policy "codes lesen"     on public.invite_codes for select to authenticated using (public.is_admin());
create policy "codes erstellen" on public.invite_codes for insert to authenticated with check (public.is_admin());
create policy "codes löschen"   on public.invite_codes for delete to authenticated using (public.is_admin());

create policy "regeln lesen"     on public.moderation_rules for select to authenticated using (public.is_admin());
create policy "regeln erstellen" on public.moderation_rules for insert to authenticated
  with check (public.is_admin() and not builtin);
create policy "regeln löschen"   on public.moderation_rules for delete to authenticated
  using (public.is_admin() and not builtin);

create policy "flags lesen"      on public.flags for select to authenticated using (public.is_admin());
create policy "flags bearbeiten" on public.flags for update to authenticated using (public.is_admin());

create policy "protokoll lesen" on public.audit_log for select to authenticated using (public.is_admin());
-- (Für das Protokoll gibt es bewusst keine Schreib-, Änderungs- oder Löschregel.)

-- ---------- Bild-Speicher ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('post-images', 'post-images', true, 2097152, array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do nothing;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 524288, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "bilder hochladen" on storage.objects for insert to authenticated
  with check (bucket_id = 'post-images' and (storage.foldername(name))[1] = auth.uid()::text and not public.is_banned());
create policy "bilder löschen" on storage.objects for delete to authenticated
  using (bucket_id = 'post-images' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
create policy "avatare hochladen" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and not public.is_banned());
create policy "avatare löschen" on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- ---------- Eingebaute Erkennungsregeln (aus index.html übernommen) ----------
insert into public.moderation_rules (pattern, category, severity, raw, builtin) values
  ($re$\m(hurensohn|hurensöhne|hurensoehne|hure|huren|wichser|fotze|schlampe|missgeburt|spast|spasti|mongo|bastard|hurenkind)\M$re$, 'Beleidigung', 'hoch', false, true),
  ($re$\m(fick dich|ficken|verpiss dich|verpiss|halt die fresse|halt die schnauze|halt dein maul|halt's maul|maul halten)\M$re$, 'Beleidigung', 'hoch', false, true),
  ($re$\m(arschloch|arsch|idiot|vollidiot|trottel|volltrottel|depp|dummkopf|schwachkopf|kackbratze|pissnelke|penner|lappen|versager|nichtsnutz)\M$re$, 'Beleidigung', 'mittel', false, true),
  ($re$\mdu (bist )?(ein |so ein |nur ein )?(opfer|looser|loser)\M$re$, 'Beleidigung', 'mittel', false, true),
  ($re$\mbehindert\M$re$, 'Beleidigung', 'mittel', false, true),
  ($re$\mich hasse (dich|euch)\M$re$, 'Beleidigung', 'mittel', false, true),
  ($re$\m(keiner|niemand|alle) (mag|mögen|moegen|hasst|hassen) (dich|euch)\M$re$, 'Mobbing', 'mittel', false, true),
  ($re$\m(geh|geht)( doch)? (sterben|sterb)$re$, 'Drohung', 'hoch', false, true),
  ($re$\m(scheiße|scheisse|scheiß|scheiss|kacke|pisse|fuck|fucking|shit|bitch)\M$re$, 'Schimpfwort', 'niedrig', false, true),
  ($re$\m(stirb|verreck|verrecke|krepier|krepiere)\M$re$, 'Drohung', 'hoch', false, true),
  ($re$\mich (werde |will |würde |wuerde |werd )?(dich|euch|ihn|sie)[a-zäöüß ]{0,15}(umbringen|töten|toeten|abstechen|erschießen|erschiessen|totschlagen|zusammenschlagen|verprügeln|verpruegeln|fertigmachen|fertig machen)$re$, 'Drohung', 'hoch', false, true),
  ($re$\m(ich|wir) (bringe?|töte|toete|steche?|schlage?|prügle|pruegle|mache?)[a-zäöüß ]{0,12}(dich|euch)[a-zäöüß ]{0,12}(um|ab|tot|platt|fertig|kaputt)\M$re$, 'Drohung', 'hoch', false, true),
  ($re$\mich w(ei|ie)(ß|ss) wo du wohnst\M$re$, 'Drohung', 'hoch', false, true),
  ($re$\m(heil hitler|sieg heil|kanake|neger|zigeuner|schwuchtel|untermensch)$re$, 'Hassrede', 'hoch', false, true),
  ($re$\mnazi$re$, 'Hassrede / Extremismus', 'mittel', false, true),
  ($re$\mich (will|möchte|moechte|kann) (nicht mehr (leben|weiter)|sterben)$re$, 'Hilferuf', 'hoch', false, true),
  ($re$\m(ich )?(will|möchte|moechte) mich (umbringen|töten|toeten|ritzen)$re$, 'Hilferuf', 'hoch', false, true),
  ($re$\m(selbstmord|suizid|selbstverletzung)$re$, 'Hilferuf', 'hoch', false, true),
  ($re$\mich (schlag|schlage|hau|haue|prügel|pruegel) dich\M$re$, 'Drohung', 'hoch', false, true),
  ($re$\m(kill yourself|kys)\M$re$, 'Drohung', 'hoch', false, true),
  ($re$\m(ausländer|auslaender|juden|muslime|schwarze) raus\M$re$, 'Hassrede', 'hoch', false, true),
  ($re$\mich hasse mein leben$re$, 'Hilferuf', 'hoch', false, true),
  ($re$\m(ich )?(will|möchte|moechte) (nicht mehr da sein|für immer verschwinden|fuer immer verschwinden)$re$, 'Hilferuf', 'hoch', false, true),
  ($re$\mmein leben hat (keinen|kein) sinn$re$, 'Hilferuf', 'hoch', false, true),
  ($re$[a-z0-9._%+-]+@[a-z0-9.-]+[.][a-z]{2,}$re$, 'Persönliche Daten (E-Mail)', 'mittel', true, true),
  ($re$(\+|00)?[0-9]([ /-]?[0-9]){8,}$re$, 'Persönliche Daten (Telefonnummer)', 'mittel', true, true),
  ($re$\m(insta|instagram|snap|snapchat|whatsapp|discord|tiktok)[: ]+@?[a-z0-9._]{3,}$re$, 'Persönliche Daten (Kontakt)', 'niedrig', true, true),
  ($re$\mich wohne [a-zäöüß ]{0,20}(straße|strasse|str[.]|weg|allee|platz) ?[0-9]+$re$, 'Persönliche Daten (Adresse)', 'mittel', true, true),
  ($re$https?://|www[.]$re$, 'Externer Link', 'niedrig', true, true)
;

-- =====================================================================
--  EINLADUNGSCODES  (Beispiele – bitte anpassen, Codes in GROSSBUCHSTABEN)
--  Später kannst du neue Codes bequem im Admin-Bereich der Plattform erstellen.
-- =====================================================================
insert into public.invite_codes (code, max_uses, role) values
  ('KLASSE-5A-K7M2', 30, 'buerger'),
  ('KLASSE-5B-P4X9', 30, 'buerger'),
  ('PRESSE-2026-Q8W3', 20, 'journalist'),
  ('LEHRKRAFT-2026-T5N6', 40, 'lehrkraft');

-- =====================================================================
--  ERSTEN ADMIN FESTLEGEN (nachdem du dich einmal registriert hast):
--  update public.profiles set is_admin = true where username = 'DEIN_BENUTZERNAME';
-- =====================================================================


-- =====================================================================
--  SCHULSTAAT – Optimierung (zusätzlich zu supabase_schema.sql, Version 5)
--  Danach im Supabase "SQL Editor" ausführen (Run). Kann gefahrlos
--  mehrfach ausgeführt werden.
--
--  Wirkung: Die Plattform fragt die Datenbank viel seltener und mit
--  weniger Datenmenge ab. Bei 800 Schülern spart das sehr viel Datenverkehr
--  und entlastet die Datenbank. Läuft diese Datei nicht, funktioniert
--  die Plattform trotzdem, nur langsamer und mit mehr Datenverkehr.
-- =====================================================================

-- ---------- Zusätzliche Indizes ----------
create index if not exists posts_top_idx            on public.posts (created_at desc) where parent_id is null;
create index if not exists messages_unread_idx      on public.messages (recipient_id) where read_at is null;
create index if not exists messages_pair_idx        on public.messages (sender_id, recipient_id, id);
create index if not exists notifications_unread_idx on public.notifications (user_id) where not read;
create index if not exists reports_open_post_idx    on public.reports (created_at desc) where not resolved;
create index if not exists flags_open_idx           on public.flags (created_at desc) where status = 'offen';

-- ---------- Ein einziger Statusabruf statt sieben Abfragen ----------
-- Liefert: Sperre/Timeout, ungelesene Mitteilungen und Nachrichten, neuester Beitrag,
-- offene Fälle (nur für Admins).
create or replace function public.live_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); p public.profiles%rowtype;
begin
  if uid is null then return null; end if;
  select * into p from public.profiles where id = uid;
  if not found then return null; end if;
  return jsonb_build_object(
    'banned',        p.banned,
    'timeout_until', p.timeout_until,
    'notif_unread',  (select count(*) from public.notifications where user_id = uid and not read),
    'notif_max',     coalesce((select max(id) from public.notifications where user_id = uid), 0),
    'msg_unread',    (select count(*) from public.messages where recipient_id = uid and read_at is null),
    'msg_max',       coalesce((select max(id) from public.messages where recipient_id = uid), 0),
    'latest_post',   coalesce((select max(id) from public.posts where parent_id is null), 0),
    'review',        case when p.is_admin
                       then (select count(*) from public.reports where not resolved)
                          + (select count(*) from public.flags where status = 'offen')
                       else 0 end
  );
end $$;

-- ---------- Profil mit allen Zahlen in einer Abfrage ----------
create or replace function public.profile_full(p_username text) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(p) || jsonb_build_object(
           'post_count', (select count(*) from public.posts x where x.author_id = p.id),
           'followers',  (select count(*) from public.follows f where f.followee_id = p.id),
           'following',  (select count(*) from public.follows f where f.follower_id = p.id),
           'i_follow',   exists (select 1 from public.follows f where f.follower_id = auth.uid() and f.followee_id = p.id))
    from public.profiles p
   where auth.uid() is not null and p.username = lower(p_username)
$$;

-- ---------- Beitragszahlen, Likes und Lesezeichen in einer Abfrage ----------
create or replace function public.post_info(p_ids bigint[])
returns table(post_id bigint, likes bigint, replies bigint, views bigint, author_followers bigint, liked boolean, bookmarked boolean)
language sql stable security definer set search_path = public as $$
  select p.id,
         (select count(*) from public.likes l where l.post_id = p.id),
         (select count(*) from public.posts r where r.parent_id = p.id),
         (select count(*) from public.post_views v where v.post_id = p.id and v.user_id <> p.author_id),
         (select count(*) from public.follows f where f.followee_id = p.author_id),
         exists (select 1 from public.likes l2 where l2.post_id = p.id and l2.user_id = auth.uid()),
         exists (select 1 from public.bookmarks b where b.post_id = p.id and b.user_id = auth.uid())
    from public.posts p
   where auth.uid() is not null and p.id = any(p_ids[1:200])
$$;

-- ---------- Chatliste: letzte Nachricht je Gespräch statt 500 Nachrichten ----------
create or replace function public.my_conversations()
returns table(other_id uuid, last_id bigint, last_sender uuid, last_recipient uuid, last_content text,
              last_at timestamptz, last_read timestamptz, unread bigint)
language sql stable security definer set search_path = public as $$
  with m as (
    select x.*, case when x.sender_id = auth.uid() then x.recipient_id else x.sender_id end as other
      from public.messages x
     where auth.uid() is not null and (x.sender_id = auth.uid() or x.recipient_id = auth.uid())
  ),
  u as (
    select other, count(*) as n from m where recipient_id = auth.uid() and read_at is null group by other
  ),
  l as (
    select distinct on (other) other, id, sender_id, recipient_id, content, created_at, read_at
      from m order by other, id desc
  )
  select l.other, l.id, l.sender_id, l.recipient_id, l.content, l.created_at, l.read_at, coalesce(u.n, 0)
    from l left join u on u.other = l.other
   order by l.id desc
   limit 100
$$;

-- ---------- Zugriff: nur angemeldete Nutzer (nicht anonym) ----------
revoke all on function public.live_status(), public.profile_full(text), public.post_info(bigint[]), public.my_conversations()
  from public, anon;
grant execute on function public.live_status(), public.profile_full(text), public.post_info(bigint[]), public.my_conversations()
  to authenticated;


-- =====================================================================
--  SCHULSTAAT – Erweiterung Version 6
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql (Version 5) wurde schon ausgeführt.
--  Die Datei supabase_optimierung.sql ist hier bereits enthalten (live_status
--  wird erweitert). Das Ausführen ist gefahrlos mehrfach möglich.
--
--  Neu: Passwort vergessen, Notbremse, Nachtruhe, Ankündigungsbanner,
--       Berechtigungen pro Nutzer, Gruppen und Parteien mit Zugehörigkeits-Tag,
--       Amtsabzeichen, Geheimwahlen, Hashtag-Trends, Bestenliste,
--       QR-Codes pro Klasse, Protokoll-Export und viele neue Filterwörter.
-- =====================================================================

-- ---------- Berechtigungen, Passwort-Hinweis ----------
alter table public.profiles add column if not exists perms   text[]  not null default '{}';
alter table public.profiles add column if not exists pw_temp boolean not null default false;

-- ---------- Ämter (Amtsabzeichen) ----------
create table if not exists public.offices (
  id         bigint generated always as identity primary key,
  title      text not null check (char_length(title) between 2 and 40),
  emoji      text check (char_length(emoji) <= 8),
  color      text not null default '#8a5a00' check (color ~ '^#[0-9a-fA-F]{6}$'),
  created_at timestamptz not null default now()
);
create unique index if not exists offices_title_ci on public.offices (lower(title));

-- ---------- Gruppen und Parteien ----------
create table if not exists public.groups (
  id          bigint generated always as identity primary key,
  name        text not null check (char_length(name) between 3 and 40),
  kind        text not null default 'partei' check (kind in ('partei','gruppe')),
  description text check (char_length(description) <= 300),
  color       text not null default '#0d6b5c' check (color ~ '^#[0-9a-fA-F]{6}$'),
  emoji       text check (char_length(emoji) <= 8),
  owner_id    uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);
create unique index if not exists groups_name_ci on public.groups (lower(name));

create table if not exists public.group_members (
  group_id  bigint not null references public.groups(id) on delete cascade,
  user_id   uuid   not null references public.profiles(id) on delete cascade,
  role      text   not null default 'mitglied' check (role in ('leitung','mitglied')),
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);
create index if not exists group_members_user_idx on public.group_members (user_id);

-- Welche Zugehörigkeit (Tag) steht bei Beiträgen, und welches Amt trägt jemand
alter table public.profiles add column if not exists tag_group_id bigint references public.groups(id) on delete set null;
alter table public.profiles add column if not exists office_id    bigint references public.offices(id) on delete set null;

-- ---------- Steuerung: Notbremse, Nachtruhe, Banner ----------
create table if not exists public.site_settings (
  id          int primary key default 1 check (id = 1),
  is_frozen   boolean not null default false,
  frozen_msg  text,
  frozen_at   timestamptz,
  quiet_on    boolean not null default false,
  quiet_start time    not null default '22:00',
  quiet_end   time    not null default '06:30',
  quiet_days  int[]   not null default '{1,2,3,4,5,6,7}',
  quiet_msg   text,
  tz          text    not null default 'Europe/Berlin',
  banner_text text,
  banner_kind text    not null default 'info' check (banner_kind in ('info','wichtig','warnung')),
  banner_until timestamptz,
  banner_ver  int     not null default 0,
  updated_at  timestamptz not null default now()
);
insert into public.site_settings (id) values (1) on conflict (id) do nothing;

-- ---------- Geheimwahlen ----------
alter table public.polls add column if not exists secret boolean not null default false;
-- Wer teilgenommen hat (ohne Antwort), und die Stimmzettel (ohne Person, ohne Zeit)
create table if not exists public.poll_voters (
  post_id bigint not null references public.polls(post_id) on delete cascade,
  user_id uuid   not null references public.profiles(id)   on delete cascade,
  primary key (post_id, user_id)
);
create table if not exists public.poll_ballots (
  id        uuid   primary key default gen_random_uuid(),
  post_id   bigint not null references public.polls(post_id) on delete cascade,
  option_id bigint not null references public.poll_options(id) on delete cascade
);
create index if not exists poll_ballots_idx on public.poll_ballots (post_id, option_id);

-- ---------- Passwort vergessen ----------
create table if not exists public.recovery_codes (
  user_id    uuid primary key references public.profiles(id) on delete cascade,
  hash       text not null,
  created_at timestamptz not null default now()
);
create table if not exists public.reset_attempts (
  username     text primary key,
  fails        int  not null default 0,
  locked_until timestamptz,
  updated_at   timestamptz not null default now()
);

-- ---------- Zwischenspeicher für Trends und Bestenliste ----------
create table if not exists public.cache_kv (
  key        text primary key,
  val        jsonb not null,
  updated_at timestamptz not null default now()
);

-- ---------- Einladungscodes: Klasse ----------
alter table public.invite_codes add column if not exists klasse text check (char_length(klasse) <= 10);

-- ---------- Zugriffsrechte der neuen Tabellen ----------
alter table public.offices        enable row level security;
alter table public.groups         enable row level security;
alter table public.group_members  enable row level security;
alter table public.site_settings  enable row level security;
alter table public.poll_voters    enable row level security;
alter table public.poll_ballots   enable row level security;
alter table public.recovery_codes enable row level security;
alter table public.reset_attempts enable row level security;
alter table public.cache_kv       enable row level security;

revoke all on public.offices, public.groups, public.group_members, public.site_settings, public.poll_voters,
              public.poll_ballots, public.recovery_codes, public.reset_attempts, public.cache_kv from anon, authenticated;
grant select on public.offices, public.groups, public.group_members, public.poll_voters to authenticated;
grant insert (klasse) on public.invite_codes to authenticated;

drop policy if exists "aemter lesen"   on public.offices;
drop policy if exists "gruppen lesen"  on public.groups;
drop policy if exists "mitglieder lesen" on public.group_members;
drop policy if exists "teilnahme lesen" on public.poll_voters;
create policy "aemter lesen"     on public.offices       for select to authenticated using (true);
create policy "gruppen lesen"    on public.groups        for select to authenticated using (true);
create policy "mitglieder lesen" on public.group_members for select to authenticated using (true);
create policy "teilnahme lesen"  on public.poll_voters   for select to authenticated using (user_id = auth.uid());
-- (Stimmzettel, Wiederherstellungscodes, Einstellungen und Zwischenspeicher sind nur über Funktionen erreichbar.)

-- ---------- Hilfsfunktionen: Berechtigung, Sperre ----------
create or replace function public.has_perm(p text) returns boolean
language sql security definer stable set search_path = public as $$
  select coalesce((select is_admin or p = any(perms) from public.profiles where id = auth.uid()), false)
$$;

-- Sanktion gegen die Person (Sperre oder Timeout), wie bisher
create or replace function public.is_sanctioned() returns boolean
language sql security definer stable set search_path = public as $$
  select coalesce((select banned or coalesce(timeout_until > now(), false) from public.profiles where id = auth.uid()), true)
$$;

-- Notbremse oder Nachtruhe aktiv? Liefert 'freeze', 'quiet' oder null
create or replace function public.site_lock() returns text
language plpgsql stable security definer set search_path = public as $$
declare s public.site_settings%rowtype; lt timestamp; t time; d int;
begin
  select * into s from public.site_settings where id = 1;
  if not found then return null; end if;
  if s.is_frozen then return 'freeze'; end if;
  if s.quiet_on then
    lt := now() at time zone s.tz; t := lt::time;
    if s.quiet_start > s.quiet_end then
      if t >= s.quiet_start then d := extract(isodow from lt)::int;
      elsif t < s.quiet_end then d := extract(isodow from lt - interval '1 day')::int;
      else return null; end if;
    else
      if t >= s.quiet_start and t < s.quiet_end then d := extract(isodow from lt)::int; else return null; end if;
    end if;
    if d = any(s.quiet_days) then return 'quiet'; end if;
  end if;
  return null;
end $$;

-- "Darf gerade nichts schreiben": Sperre, Timeout, Notbremse oder Nachtruhe (Admins sind von der Sperre durch Notbremse/Nachtruhe ausgenommen)
create or replace function public.is_banned() returns boolean
language sql security definer stable set search_path = public as $$
  select public.is_sanctioned() or (not public.is_admin() and public.site_lock() is not null)
$$;

-- Beiträge als gesehen markieren: Nachtruhe darf das nicht verhindern
create or replace function public.mark_seen(p_ids bigint[]) returns void
language sql security definer set search_path = public as $$
  insert into public.post_views (post_id, user_id)
  select p.id, auth.uid() from public.posts p
   where p.id = any(p_ids[1:100]) and auth.uid() is not null and not public.is_sanctioned()
  on conflict (post_id, user_id) do update set last_seen = now()
$$;

-- Einstellungen als JSON (für alle Nutzer lesbar, enthält nichts Geheimes)
create or replace function public.settings_json() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s public.site_settings%rowtype; lk text := public.site_lock(); bn boolean;
begin
  select * into s from public.site_settings where id = 1;
  if not found then return '{}'::jsonb; end if;
  bn := s.banner_text is not null and btrim(s.banner_text) <> '' and (s.banner_until is null or s.banner_until > now());
  return jsonb_build_object(
    'locked',      lk,
    'lock_msg',    case lk when 'freeze' then s.frozen_msg when 'quiet' then s.quiet_msg else null end,
    'lock_until',  case when lk = 'quiet' then to_char(s.quiet_end, 'HH24:MI') else null end,
    'freeze',      s.is_frozen, 'freeze_msg', s.frozen_msg, 'freeze_at', s.frozen_at,
    'quiet_on',    s.quiet_on, 'quiet_start', to_char(s.quiet_start, 'HH24:MI'), 'quiet_end', to_char(s.quiet_end, 'HH24:MI'),
    'quiet_days',  to_jsonb(s.quiet_days), 'quiet_msg', s.quiet_msg,
    'banner',      case when bn then jsonb_build_object('text', s.banner_text, 'kind', s.banner_kind, 'until', s.banner_until, 'ver', s.banner_ver) else null end
  );
end $$;

create or replace function public.get_settings() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then null else public.settings_json() end
$$;

-- Ein Abruf für alles, was die Plattform regelmäßig wissen muss
create or replace function public.live_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); p public.profiles%rowtype;
begin
  if uid is null then return null; end if;
  select * into p from public.profiles where id = uid;
  if not found then return null; end if;
  return jsonb_build_object(
    'banned',        p.banned,
    'timeout_until', p.timeout_until,
    'notif_unread',  (select count(*) from public.notifications where user_id = uid and not read),
    'notif_max',     coalesce((select max(id) from public.notifications where user_id = uid), 0),
    'msg_unread',    (select count(*) from public.messages where recipient_id = uid and read_at is null),
    'msg_max',       coalesce((select max(id) from public.messages where recipient_id = uid), 0),
    'latest_post',   coalesce((select max(id) from public.posts where parent_id is null), 0),
    'review',        case when p.is_admin
                       then (select count(*) from public.reports where not resolved)
                          + (select count(*) from public.flags where status = 'offen')
                       else 0 end,
    'perms',         to_jsonb(p.perms),
    'pw_temp',       p.pw_temp,
    'recovery',      exists (select 1 from public.recovery_codes r where r.user_id = uid),
    'office_id',     p.office_id,
    'tag_group_id',  p.tag_group_id,
    'settings',      public.settings_json()
  );
end $$;

-- ---------- Notbremse, Nachtruhe, Banner (alles protokolliert) ----------
create or replace function public.set_freeze(p_on boolean, p_msg text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  update public.site_settings
     set is_frozen = coalesce(p_on, false), frozen_msg = nullif(left(btrim(coalesce(p_msg, '')), 200), ''),
         frozen_at = case when coalesce(p_on, false) then now() else null end, updated_at = now()
   where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, content, details)
  values (auth.uid(), 'admin_freeze', 'site', nullif(left(btrim(coalesce(p_msg, '')), 200), ''), jsonb_build_object('on', coalesce(p_on, false)));
end $$;

create or replace function public.set_quiet(p_on boolean, p_start time, p_end time, p_days int[], p_msg text) returns void
language plpgsql security definer set search_path = public as $$
declare dd int[] := coalesce(p_days, '{1,2,3,4,5,6,7}');
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if p_start is null or p_end is null then raise exception 'Bitte Beginn und Ende angeben'; end if;
  if exists (select 1 from unnest(dd) x where x < 1 or x > 7) then raise exception 'Ungültige Wochentage'; end if;
  update public.site_settings
     set quiet_on = coalesce(p_on, false), quiet_start = p_start, quiet_end = p_end, quiet_days = dd,
         quiet_msg = nullif(left(btrim(coalesce(p_msg, '')), 200), ''), updated_at = now()
   where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, content, details)
  values (auth.uid(), 'admin_quiet', 'site', nullif(left(btrim(coalesce(p_msg, '')), 200), ''),
          jsonb_build_object('on', coalesce(p_on, false), 'start', to_char(p_start, 'HH24:MI'), 'end', to_char(p_end, 'HH24:MI'), 'days', to_jsonb(dd)));
end $$;

-- Leerer Text = Banner entfernen. p_minutes null oder 0 = ohne Ende.
create or replace function public.set_banner(p_text text, p_kind text, p_minutes int) returns void
language plpgsql security definer set search_path = public as $$
declare t text := left(btrim(coalesce(p_text, '')), 280);
begin
  if not public.has_perm('ankuendigen') then raise exception 'Nicht erlaubt'; end if;
  if p_kind is null or p_kind not in ('info','wichtig','warnung') then p_kind := 'info'; end if;
  update public.site_settings
     set banner_text = nullif(t, ''), banner_kind = p_kind,
         banner_until = case when t <> '' and coalesce(p_minutes, 0) > 0 then now() + make_interval(mins => p_minutes) else null end,
         banner_ver = banner_ver + 1, updated_at = now()
   where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, content, details)
  values (auth.uid(), 'admin_banner', 'site', nullif(t, ''), jsonb_build_object('kind', p_kind, 'minutes', coalesce(p_minutes, 0), 'removed', t = ''));
end $$;

-- ---------- Berechtigungen und Ämter ----------
create or replace function public.set_perms(target uuid, p_perms text[]) returns void
language plpgsql security definer set search_path = public as $$
declare allowed text[] := array['gruppe_gruenden','wahl_leiten','aemter_vergeben','ankuendigen']; clean text[];
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  select coalesce(array_agg(distinct x order by x), '{}') into clean from unnest(coalesce(p_perms, '{}')) x where x = any(allowed);
  update public.profiles set perms = clean where id = target and not is_admin;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, details)
  values (auth.uid(), 'admin_perms', 'user', target, jsonb_build_object('perms', to_jsonb(clean)));
end $$;

create or replace function public.create_office(p_title text, p_emoji text, p_color text) returns bigint
language plpgsql security definer set search_path = public as $$
declare oid bigint;
begin
  if not public.has_perm('aemter_vergeben') then raise exception 'Nicht erlaubt'; end if;
  begin
    insert into public.offices (title, emoji, color)
    values (btrim(p_title), nullif(btrim(coalesce(p_emoji, '')), ''), coalesce(nullif(p_color, ''), '#8a5a00')) returning id into oid;
  exception when unique_violation then raise exception 'Dieses Amt gibt es schon.';
           when check_violation then raise exception 'Bitte einen Namen (2 bis 40 Zeichen) und eine gültige Farbe angeben.';
  end;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content) values (auth.uid(), 'admin_office_create', 'office', oid, btrim(p_title));
  return oid;
end $$;

create or replace function public.delete_office(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if not public.has_perm('aemter_vergeben') then raise exception 'Nicht erlaubt'; end if;
  select title into t from public.offices where id = p_id;
  delete from public.offices where id = p_id;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content) values (auth.uid(), 'admin_office_delete', 'office', p_id, t);
end $$;

create or replace function public.assign_office(target uuid, p_office bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if not public.has_perm('aemter_vergeben') then raise exception 'Nicht erlaubt'; end if;
  if p_office is not null then
    select title into t from public.offices where id = p_office;
    if not found then raise exception 'Amt nicht gefunden'; end if;
  end if;
  update public.profiles set office_id = p_office where id = target;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, content, details)
  values (auth.uid(), 'admin_office_assign', 'user', target, t, jsonb_build_object('office_id', p_office));
end $$;

-- ---------- Gruppen und Parteien ----------
create or replace function public.create_group(p_name text, p_kind text, p_desc text, p_color text, p_emoji text) returns bigint
language plpgsql security definer set search_path = public as $$
declare gid bigint; uid uuid := auth.uid(); n text := btrim(coalesce(p_name, ''));
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not public.has_perm('gruppe_gruenden') then raise exception 'Dafür brauchst du eine Berechtigung von der Verwaltung.'; end if;
  if p_kind not in ('partei','gruppe') then raise exception 'Ungültige Art'; end if;
  if char_length(n) < 3 or char_length(n) > 40 then raise exception 'Der Name braucht 3 bis 40 Zeichen.'; end if;
  if not public.is_admin() and (select count(*) from public.groups where owner_id = uid) >= 2 then
    raise exception 'Du kannst höchstens 2 Gruppen oder Parteien gründen.';
  end if;
  if p_kind = 'partei' and exists (select 1 from public.group_members m join public.groups g on g.id = m.group_id where m.user_id = uid and g.kind = 'partei') then
    raise exception 'Du bist schon in einer Partei. Verlasse sie zuerst.';
  end if;
  begin
    insert into public.groups (name, kind, description, color, emoji, owner_id)
    values (n, p_kind, nullif(left(btrim(coalesce(p_desc, '')), 300), ''), coalesce(nullif(p_color, ''), '#0d6b5c'), nullif(btrim(coalesce(p_emoji, '')), ''), uid)
    returning id into gid;
  exception when unique_violation then raise exception 'Diesen Namen gibt es schon.';
           when check_violation then raise exception 'Bitte eine gültige Farbe angeben.';
  end;
  insert into public.group_members (group_id, user_id, role) values (gid, uid, 'leitung');
  update public.profiles set tag_group_id = gid where id = uid and (tag_group_id is null or p_kind = 'partei');
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content, details)
  values (uid, 'group_create', 'group', gid, n, jsonb_build_object('kind', p_kind));
  return gid;
end $$;

create or replace function public.update_group(p_id bigint, p_name text, p_desc text, p_color text, p_emoji text) returns void
language plpgsql security definer set search_path = public as $$
declare n text := btrim(coalesce(p_name, ''));
begin
  if public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (public.is_admin() or exists (select 1 from public.group_members where group_id = p_id and user_id = auth.uid() and role = 'leitung')) then
    raise exception 'Nur die Leitung darf das ändern.';
  end if;
  if char_length(n) < 3 or char_length(n) > 40 then raise exception 'Der Name braucht 3 bis 40 Zeichen.'; end if;
  begin
    update public.groups set name = n, description = nullif(left(btrim(coalesce(p_desc, '')), 300), ''),
           color = coalesce(nullif(p_color, ''), color), emoji = nullif(btrim(coalesce(p_emoji, '')), '') where id = p_id;
  exception when unique_violation then raise exception 'Diesen Namen gibt es schon.';
           when check_violation then raise exception 'Bitte eine gültige Farbe angeben.';
  end;
end $$;

create or replace function public.join_group(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); k text;
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  select kind into k from public.groups where id = p_id;
  if not found then raise exception 'Gruppe nicht gefunden'; end if;
  if exists (select 1 from public.group_members where group_id = p_id and user_id = uid) then return; end if;
  if k = 'partei' and exists (select 1 from public.group_members m join public.groups g on g.id = m.group_id where m.user_id = uid and g.kind = 'partei') then
    raise exception 'Du bist schon in einer Partei. Verlasse sie zuerst.';
  end if;
  insert into public.group_members (group_id, user_id) values (p_id, uid);
  update public.profiles set tag_group_id = p_id
   where id = uid and (tag_group_id is null or (k = 'partei' and (select kind from public.groups where id = tag_group_id) = 'gruppe'));
end $$;

-- Aufräumen nach Austritt: Tag neu setzen, Leitung nachrücken lassen, leere Gruppe löschen
create or replace function public.tidy_group(p_id bigint, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.profiles set tag_group_id = (
      select m.group_id from public.group_members m join public.groups g on g.id = m.group_id
       where m.user_id = p_user order by (g.kind = 'partei') desc, m.joined_at limit 1)
   where id = p_user and tag_group_id = p_id;
  if not exists (select 1 from public.group_members where group_id = p_id) then
    delete from public.groups where id = p_id;
  elsif not exists (select 1 from public.group_members where group_id = p_id and role = 'leitung') then
    update public.group_members set role = 'leitung'
     where (group_id, user_id) = (select group_id, user_id from public.group_members where group_id = p_id order by joined_at limit 1);
  end if;
end $$;

create or replace function public.leave_group(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Nicht erlaubt'; end if;
  delete from public.group_members where group_id = p_id and user_id = auth.uid();
  perform public.tidy_group(p_id, auth.uid());
end $$;

create or replace function public.kick_member(p_id bigint, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (public.is_admin() or exists (select 1 from public.group_members where group_id = p_id and user_id = auth.uid() and role = 'leitung')) then
    raise exception 'Nur die Leitung darf Mitglieder entfernen.';
  end if;
  delete from public.group_members where group_id = p_id and user_id = p_user;
  perform public.tidy_group(p_id, p_user);
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id) values (auth.uid(), 'group_kick', 'group', p_id, p_user);
end $$;

create or replace function public.set_group_leader(p_id bigint, p_user uuid, p_leader boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (public.is_admin() or exists (select 1 from public.group_members where group_id = p_id and user_id = auth.uid() and role = 'leitung')) then
    raise exception 'Nur die Leitung darf das ändern.';
  end if;
  update public.group_members set role = case when p_leader then 'leitung' else 'mitglied' end where group_id = p_id and user_id = p_user;
  if not exists (select 1 from public.group_members where group_id = p_id and role = 'leitung') then
    update public.group_members set role = 'leitung' where group_id = p_id and user_id = p_user;
    raise exception 'Eine Gruppe braucht mindestens eine Leitung.';
  end if;
end $$;

create or replace function public.delete_group(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if not (public.is_admin() or exists (select 1 from public.group_members where group_id = p_id and user_id = auth.uid() and role = 'leitung')) then
    raise exception 'Nur die Leitung darf die Gruppe löschen.';
  end if;
  select name into n from public.groups where id = p_id;
  delete from public.groups where id = p_id;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content) values (auth.uid(), 'group_delete', 'group', p_id, n);
end $$;

create or replace function public.set_tag_group(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Nicht erlaubt'; end if;
  if p_id is not null and not exists (select 1 from public.group_members where group_id = p_id and user_id = auth.uid()) then
    raise exception 'Du bist in dieser Gruppe nicht Mitglied.';
  end if;
  update public.profiles set tag_group_id = p_id where id = auth.uid();
end $$;

create or replace function public.groups_overview()
returns table(id bigint, name text, kind text, description text, color text, emoji text, owner_id uuid, created_at timestamptz, members bigint, my_role text)
language sql stable security definer set search_path = public as $$
  select g.id, g.name, g.kind, g.description, g.color, g.emoji, g.owner_id, g.created_at,
         (select count(*) from public.group_members m where m.group_id = g.id),
         (select m.role from public.group_members m where m.group_id = g.id and m.user_id = auth.uid())
    from public.groups g
   where auth.uid() is not null
   order by 9 desc, g.name
   limit 200
$$;

-- ---------- Geheimwahlen ----------
drop function if exists public.create_poll(text, text[], timestamptz);
create or replace function public.create_poll(p_content text, p_options text[], p_ends_at timestamptz, p_secret boolean default false) returns bigint
language plpgsql security definer set search_path = public as $$
declare pid bigint; opt text; i int := 0; clean text[] := '{}';
begin
  if auth.uid() is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if p_secret and not public.has_perm('wahl_leiten') then raise exception 'Für geheime Wahlen brauchst du eine Berechtigung von der Verwaltung.'; end if;
  if p_secret and p_ends_at is null then raise exception 'Eine geheime Wahl braucht ein Ende.'; end if;
  if p_options is null then raise exception 'Eine Abstimmung braucht 2 bis 6 Antworten'; end if;
  foreach opt in array p_options loop
    opt := btrim(opt);
    if opt <> '' then clean := array_append(clean, left(opt, 60)); end if;
  end loop;
  if coalesce(array_length(clean, 1), 0) < 2 or array_length(clean, 1) > 6 then
    raise exception 'Eine Abstimmung braucht 2 bis 6 Antworten';
  end if;
  if p_ends_at is not null and p_ends_at <= now() then raise exception 'Das Ende muss in der Zukunft liegen'; end if;
  insert into public.posts (author_id, content, kind) values (auth.uid(), p_content, 'poll') returning id into pid;
  insert into public.polls (post_id, ends_at, secret) values (pid, p_ends_at, coalesce(p_secret, false));
  foreach opt in array clean loop
    i := i + 1;
    insert into public.poll_options (post_id, label, position) values (pid, opt, i);
  end loop;
  update public.audit_log
     set details = details || jsonb_build_object('options', to_jsonb(clean), 'ends_at', p_ends_at, 'secret', coalesce(p_secret, false))
   where subject_type = 'post' and subject_id = pid and action = 'poll_create';
  return pid;
end $$;

create or replace function public.vote(p_post bigint, p_option bigint) returns void
language plpgsql security definer set search_path = public as $$
declare e timestamptz; sec boolean;
begin
  if auth.uid() is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  select ends_at, secret into e, sec from public.polls where post_id = p_post;
  if not found then raise exception 'Abstimmung nicht gefunden'; end if;
  if e is not null and e <= now() then raise exception 'Diese Abstimmung ist beendet'; end if;
  if not exists (select 1 from public.poll_options where id = p_option and post_id = p_post) then
    raise exception 'Ungültige Antwort';
  end if;
  if sec then
    -- Geheime Wahl: Teilnahme und Stimmzettel werden getrennt gespeichert, niemand kann beides verbinden
    begin
      insert into public.poll_voters (post_id, user_id) values (p_post, auth.uid());
    exception when unique_violation then
      raise exception 'Du hast schon abgestimmt';
    end;
    insert into public.poll_ballots (post_id, option_id) values (p_post, p_option);
    insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content)
    values (auth.uid(), 'vote_secret', 'post', p_post,
            (select p.author_id from public.posts p where p.id = p_post),
            (select p.content from public.posts p where p.id = p_post));
  else
    begin
      insert into public.poll_votes (post_id, user_id, option_id) values (p_post, auth.uid(), p_option);
    exception when unique_violation then
      raise exception 'Du hast schon abgestimmt';
    end;
  end if;
end $$;

-- Ergebnisse: bei laufenden Geheimwahlen sind die Zahlen verborgen (votes = null)
create or replace function public.poll_state(p_posts bigint[])
returns table(post_id bigint, option_id bigint, votes bigint, secret boolean, hidden boolean, voters bigint, my_vote bigint, my_voted boolean)
language sql stable security definer set search_path = public as $$
  select o.post_id, o.id,
         case when pl.secret and (pl.ends_at is null or pl.ends_at > now()) then null
              when pl.secret then (select count(*) from public.poll_ballots b where b.option_id = o.id)
              else (select count(*) from public.poll_votes v where v.option_id = o.id) end,
         pl.secret,
         pl.secret and (pl.ends_at is null or pl.ends_at > now()),
         case when pl.secret then (select count(*) from public.poll_voters x where x.post_id = o.post_id)
              else (select count(*) from public.poll_votes v2 where v2.post_id = o.post_id) end,
         (select v3.option_id from public.poll_votes v3 where v3.post_id = o.post_id and v3.user_id = auth.uid()),
         exists (select 1 from public.poll_voters x2 where x2.post_id = o.post_id and x2.user_id = auth.uid())
           or exists (select 1 from public.poll_votes v4 where v4.post_id = o.post_id and v4.user_id = auth.uid())
    from public.poll_options o
    join public.polls pl on pl.post_id = o.post_id
   where auth.uid() is not null and o.post_id = any(p_posts[1:100])
$$;

-- ---------- Passwort vergessen ----------
create or replace function public.norm_code(t text) returns text
language sql immutable as $$ select upper(regexp_replace(coalesce(t, ''), '[^A-Za-z0-9]', '', 'g')) $$;

-- Wiederherstellungscode speichern (der Code selbst wird nicht gespeichert, nur ein Hash)
create or replace function public.set_recovery_code(p_code text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare c text := public.norm_code(p_code);
begin
  if auth.uid() is null then raise exception 'Nicht erlaubt'; end if;
  if char_length(c) <> 12 then raise exception 'Ungültiger Code'; end if;
  insert into public.recovery_codes (user_id, hash) values (auth.uid(), crypt(c, gen_salt('bf')))
  on conflict (user_id) do update set hash = excluded.hash, created_at = now();
  insert into public.audit_log (actor_id, action, subject_type, target_user_id) values (auth.uid(), 'recovery_set', 'user', auth.uid());
end $$;

-- Neues Passwort mit Wiederherstellungscode. Liefert 'ok', 'falsch', 'gesperrt' oder 'kurz'.
-- (Bewusst kein Fehler bei falschem Code, damit die Fehlversuche gezählt werden.)
create or replace function public.reset_password_with_code(p_username text, p_code text, p_new_password text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare c text := public.norm_code(p_code); uname text := lower(btrim(coalesce(p_username, '')));
        u uuid; h text; r public.reset_attempts%rowtype; n int;
begin
  if char_length(coalesce(p_new_password, '')) < 6 then return 'kurz'; end if;
  select * into r from public.reset_attempts where username = uname;
  if found and r.locked_until is not null and r.locked_until > now() then return 'gesperrt'; end if;
  select id into u from public.profiles where username = uname;
  if u is not null then select hash into h from public.recovery_codes where user_id = u; end if;
  if u is null or h is null or char_length(c) <> 12 or h <> crypt(c, h) then
    if u is not null then
      n := coalesce(r.fails, 0) + 1;
      insert into public.reset_attempts (username, fails, locked_until, updated_at)
      values (uname, case when n >= 5 then 0 else n end, case when n >= 5 then now() + interval '15 minutes' end, now())
      on conflict (username) do update set fails = excluded.fails, locked_until = excluded.locked_until, updated_at = now();
    end if;
    return 'falsch';
  end if;
  update auth.users set encrypted_password = crypt(p_new_password, gen_salt('bf')), updated_at = now() where id = u;
  begin delete from auth.sessions where user_id = u; exception when others then null; end;
  delete from public.recovery_codes where user_id = u;
  delete from public.reset_attempts where username = uname;
  update public.profiles set pw_temp = false where id = u;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id) values (u, 'password_reset_self', 'user', u);
  return 'ok';
end $$;

-- Die Verwaltung setzt ein vorläufiges Passwort (die Person muss beim nächsten Login ein neues wählen)
create or replace function public.admin_reset_password(target uuid, p_new text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if char_length(coalesce(p_new, '')) < 6 then raise exception 'Das Passwort braucht mindestens 6 Zeichen.'; end if;
  if not exists (select 1 from public.profiles where id = target) then raise exception 'Nutzer nicht gefunden'; end if;
  if exists (select 1 from public.profiles where id = target and is_admin) then
    raise exception 'Passwörter von Admins ändert man direkt in Supabase (Authentication → Users).';
  end if;
  update auth.users set encrypted_password = crypt(p_new, gen_salt('bf')), updated_at = now() where id = target;
  begin delete from auth.sessions where user_id = target; exception when others then null; end;
  update public.profiles set pw_temp = true where id = target;
  delete from public.reset_attempts where username = (select username from public.profiles where id = target);
  insert into public.audit_log (actor_id, action, subject_type, target_user_id) values (auth.uid(), 'admin_password_reset', 'user', target);
end $$;

create or replace function public.clear_pw_temp() returns void
language sql security definer set search_path = public as $$
  update public.profiles set pw_temp = false where id = auth.uid()
$$;

-- Prüft vor der Registrierung, ob ein Code gültig ist und zu welcher Klasse er gehört
create or replace function public.code_info(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', uses < max_uses, 'klasse', klasse)
    from public.invite_codes where code = upper(btrim(coalesce(p_code, '')))
$$;

-- Registrierung: die Klasse des Codes hat Vorrang vor der eingegebenen Klasse
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.invite_codes%rowtype;
begin
  select * into c from public.invite_codes
   where code = upper(trim(coalesce(new.raw_user_meta_data->>'code', ''))) for update;
  if not found or c.uses >= c.max_uses then
    raise exception 'Ungültiger oder aufgebrauchter Einladungscode';
  end if;
  update public.invite_codes set uses = uses + 1 where code = c.code;
  insert into public.profiles (id, username, display_name, klasse, role)
  values (new.id,
          lower(new.raw_user_meta_data->>'username'),
          left(new.raw_user_meta_data->>'display_name', 40),
          coalesce(nullif(c.klasse, ''), left(new.raw_user_meta_data->>'klasse', 10)),
          c.role);
  return new;
end $$;

-- ---------- Hashtag-Trends und Bestenliste (zwischengespeichert) ----------
create or replace function public.trending_tags() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; ts timestamptz;
begin
  if auth.uid() is null then return '[]'::jsonb; end if;
  select val, updated_at into r, ts from public.cache_kv where key = 'trends';
  if found and ts > now() - interval '2 minutes' then return r; end if;
  if not pg_try_advisory_xact_lock(7001) then return coalesce(r, '[]'::jsonb); end if;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into r from (
    select lower(m[1]) as tag, count(*) as uses, count(distinct p.author_id) as authors
      from public.posts p
     cross join lateral regexp_matches(p.content, '(?:^|\s)#([\wäöüÄÖÜß]+)', 'g') m
     where p.created_at > now() - interval '48 hours'
     group by 1 order by uses desc, authors desc, tag limit 10) x;
  insert into public.cache_kv (key, val, updated_at) values ('trends', r, now())
  on conflict (key) do update set val = excluded.val, updated_at = now();
  return r;
end $$;

-- Punkte: 2 je Beitrag/Antwort, 1 je erhaltenem Like, 2 je erhaltener Antwort von anderen.
-- p_period: 'woche' oder 'gesamt'. Lehrkräfte und Admins werden nicht gewertet.
create or replace function public.leaderboard(p_period text default 'woche') returns jsonb
language plpgsql security definer set search_path = public as $$
declare per text := case when p_period = 'gesamt' then 'gesamt' else 'woche' end; ck text; r jsonb; ts timestamptz; since timestamptz;
begin
  if auth.uid() is null then return null; end if;
  ck := 'lb_' || per;
  select val, updated_at into r, ts from public.cache_kv where key = ck;
  if found and ts > now() - interval '3 minutes' then return r; end if;
  if not pg_try_advisory_xact_lock(7002) then return r; end if;
  since := case when per = 'woche' then now() - interval '7 days' else '-infinity'::timestamptz end;
  with lb as materialized (
    select pr.id as uid, pr.username, pr.display_name, pr.klasse, pr.avatar_path,
           coalesce(pp.n, 0) as posts, coalesce(lk.n, 0) as likes, coalesce(rp.n, 0) as replies,
           2 * coalesce(pp.n, 0) + coalesce(lk.n, 0) + 2 * coalesce(rp.n, 0) as points
      from public.profiles pr
      left join (select author_id as uid, count(*)::int as n from public.posts where created_at >= since group by 1) pp on pp.uid = pr.id
      left join (select p.author_id as uid, count(*)::int as n from public.likes l join public.posts p on p.id = l.post_id
                  where l.created_at >= since and l.user_id <> p.author_id group by 1) lk on lk.uid = pr.id
      left join (select p.author_id as uid, count(*)::int as n from public.posts q join public.posts p on p.id = q.parent_id
                  where q.created_at >= since and q.author_id <> p.author_id group by 1) rp on rp.uid = pr.id
     where not pr.is_admin and pr.role <> 'lehrkraft' and not pr.banned)
  select jsonb_build_object(
    'period', per, 'updated', now(),
    'users', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select uid as id, username, display_name, klasse, avatar_path, points, posts, likes, replies
          from lb where points > 0 order by points desc, username limit 20) x), '[]'::jsonb),
    'klassen', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select klasse, sum(points)::int as points, count(*)::int as members,
               round(sum(points)::numeric / greatest(count(*), 1), 1) as avg
          from lb where coalesce(klasse, '') <> '' group by klasse having sum(points) > 0
         order by points desc, klasse limit 10) x), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select g.id, g.name, g.kind, g.color, g.emoji, sum(lb.points)::int as points, count(*)::int as members
          from public.group_members m join public.groups g on g.id = m.group_id join lb on lb.uid = m.user_id
         group by g.id having sum(lb.points) > 0
         order by points desc, g.name limit 10) x), '[]'::jsonb))
  into r;
  insert into public.cache_kv (key, val, updated_at) values (ck, r, now())
  on conflict (key) do update set val = excluded.val, updated_at = now();
  return r;
end $$;

-- ---------- Protokoll-Export wird selbst protokolliert ----------
create or replace function public.log_export(p_count int, p_filter text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  insert into public.audit_log (actor_id, action, subject_type, content, details)
  values (auth.uid(), 'admin_export', 'site', left(coalesce(p_filter, ''), 200), jsonb_build_object('rows', p_count));
end $$;

-- ---------- Zugriff auf die neuen Funktionen ----------
revoke all on function
  public.has_perm(text), public.is_sanctioned(), public.site_lock(), public.settings_json(), public.get_settings(), public.live_status(),
  public.set_freeze(boolean, text), public.set_quiet(boolean, time, time, int[], text), public.set_banner(text, text, int),
  public.set_perms(uuid, text[]), public.create_office(text, text, text), public.delete_office(bigint), public.assign_office(uuid, bigint),
  public.create_group(text, text, text, text, text), public.update_group(bigint, text, text, text, text), public.join_group(bigint),
  public.tidy_group(bigint, uuid), public.leave_group(bigint), public.kick_member(bigint, uuid), public.set_group_leader(bigint, uuid, boolean),
  public.delete_group(bigint), public.set_tag_group(bigint), public.groups_overview(),
  public.create_poll(text, text[], timestamptz, boolean), public.vote(bigint, bigint), public.poll_state(bigint[]),
  public.norm_code(text), public.set_recovery_code(text), public.reset_password_with_code(text, text, text),
  public.admin_reset_password(uuid, text), public.clear_pw_temp(), public.code_info(text),
  public.trending_tags(), public.leaderboard(text), public.log_export(int, text), public.mark_seen(bigint[]), public.is_banned()
  from public, anon, authenticated;

grant execute on function
  public.has_perm(text), public.is_banned(), public.get_settings(), public.live_status(),
  public.set_freeze(boolean, text), public.set_quiet(boolean, time, time, int[], text), public.set_banner(text, text, int),
  public.set_perms(uuid, text[]), public.create_office(text, text, text), public.delete_office(bigint), public.assign_office(uuid, bigint),
  public.create_group(text, text, text, text, text), public.update_group(bigint, text, text, text, text), public.join_group(bigint),
  public.leave_group(bigint), public.kick_member(bigint, uuid), public.set_group_leader(bigint, uuid, boolean),
  public.delete_group(bigint), public.set_tag_group(bigint), public.groups_overview(),
  public.create_poll(text, text[], timestamptz, boolean), public.vote(bigint, bigint), public.poll_state(bigint[]),
  public.set_recovery_code(text), public.admin_reset_password(uuid, text), public.clear_pw_temp(),
  public.trending_tags(), public.leaderboard(text), public.log_export(int, text), public.mark_seen(bigint[])
  to authenticated;

-- Nur diese zwei Funktionen dürfen auch ohne Anmeldung aufgerufen werden
grant execute on function public.reset_password_with_code(text, text, text), public.code_info(text) to anon, authenticated;

-- =====================================================================
--  NEUE ERKENNUNGSREGELN (Filterwörter)
-- =====================================================================
insert into public.moderation_rules (pattern, category, severity, raw, builtin)
select v.pattern, v.category, v.severity, v.raw, true
  from (values
  ($re$\m(huso|husos|wixxer|wichse|fotzen|drecksau|dreckssau|drecksack|dreckskerl|scheißkerl|scheisskerl|arschgeige|arschficker|arschlecker|pisser|schwanzlutscher|nuttensohn|nutte|nutten|ficker|wixer|hurentochter|bastarde|missgeburten|spasten|spastis|hurenbock|schwanzlutscher)\M$re$, 'Beleidigung', 'hoch', false),
  ($re$\mfick (deine|dein|deinen|eure|euren|eure) [a-zäöüß]+$re$, 'Beleidigung', 'hoch', false),
  ($re$\m(ich|wir) fick(e|en)? (dich|euch|deine|dein|deinen)$re$, 'Beleidigung', 'hoch', false),
  ($re$\m(fuck you|fuck off|motherfucker|mother fucker|fuckface|go fuck yourself)\M$re$, 'Beleidigung', 'hoch', false),
  ($re$\m(nigger|nigga|faggot|cunt|retard|retarded)\M$re$, 'Beleidigung', 'hoch', false),
  ($re$\m(abschaum|gesindel|dreckspack|dreckspack|arschkriecher|arschloch|wichsvorlage|kackvogel|pissnelke|dummbatz|hohlkopf|knalltüte|knalltuete|vollpfosten|spacko|spackos|honk|honks|hirnlos|hirnamputiert|vollhorst|schwachmat|schwachmaten|volldepp|vollidioten|idioten|trottel|asshole|dickhead|whore|slut)\M$re$, 'Beleidigung', 'mittel', false),
  ($re$\mdeine (mutter|mama|mudda|oma|schwester|family|familie)[a-zäöüß ]{0,12}(fett|hässlich|haesslich|tot|krebs|dumm)$re$, 'Beleidigung', 'mittel', false),
  ($re$\m(du|ihr) (bist|seid) (so )?(eine?n? )?(dumme[rs]?|blöde[rs]?|bloede[rs]?|fette[rs]?|hässliche[rs]?|haessliche[rs]?|kleine[rs]?|scheiß|scheiss)? ?(kuh|sau|ziege|nuss|affe|schwein|ratte|made|wurm|lauch|opfer|looser|loser|versager|idiot|vollidiot|noob)\M$re$, 'Beleidigung', 'mittel', false),
  ($re$\m(du|ihr) (dumme[rs]?|blöde[rs]?|bloede[rs]?|fette[rs]?|scheiß|scheiss|kleine[rs]?) (kuh|sau|ziege|nuss|affe|schwein|ratte|made|wurm|lauch|opfer)\M$re$, 'Beleidigung', 'mittel', false),
  ($re$\m(du|ihr) (opfer|looser|loser)\M$re$, 'Beleidigung', 'mittel', false),
  ($re$\m(verdammt|verfickt|verfickte|verfickter|gottverdammt|arschgesicht|fresse|ankotzen|kotzt mich an|bescheuert|dämlich|daemlich|blödmann|bloedmann|hirnrissig)\M$re$, 'Schimpfwort', 'niedrig', false),
  ($re$\mdu (bist|siehst) (so |echt |richtig |voll )?(hässlich|haesslich|fett|dumm|ekelhaft|widerlich|abstoßend|abstossend|peinlich|nutzlos|überflüssig|ueberfluessig|unbeliebt|eklig|krank)$re$, 'Mobbing', 'mittel', false),
  ($re$\mdu hast (keine|null) (freunde|freund)$re$, 'Mobbing', 'mittel', false),
  ($re$\m(geh|geht|verschwinde|verschwindet|hau ab|haut ab) (doch )?(weg|heim|nach hause|aus (der|unserer) (klasse|schule))$re$, 'Mobbing', 'mittel', false),
  ($re$\m(lasst|lass) uns (ihn|sie|den|die|das)[a-zäöüß ]{0,12}(fertigmachen|fertig machen|mobben|auslachen|hassen|ärgern|aergern|ausgrenzen|verprügeln|verpruegeln|bloßstellen|blossstellen)$re$, 'Mobbing', 'mittel', false),
  ($re$\m(ich|wir) (mobbe|mobben|mobbt) (ihn|sie|den|die|dich|euch)$re$, 'Mobbing', 'mittel', false),
  ($re$\mwir hassen (dich|euch|ihn|sie)$re$, 'Mobbing', 'mittel', false),
  ($re$\m(niemand|keiner) (will|möchte|moechte) (mit dir|mit euch) (reden|spielen|befreundet|zusammen)$re$, 'Mobbing', 'mittel', false),
  ($re$\m(ignoriert|ignoriert doch) (ihn|sie|den|die)\M$re$, 'Mobbing', 'niedrig', false),
  ($re$\m(meldet|melde) (ihn|sie|den|die|ihm|ihr) (alle|mal|doch)\M$re$, 'Mobbing', 'niedrig', false),
  ($re$\m(auslachen|ausgelacht|blamier[a-zäöüß]*|bloßgestellt|blossgestellt)\M$re$, 'Mobbing', 'niedrig', false),
  ($re$\m(du|ihr) (bist|seid|wirst|werdet) (bald )?(tot|ein toter mann|fällig|faellig)\M$re$, 'Drohung', 'hoch', false),
  ($re$\m(ich|wir) (schlitze|schlitz|stech|steche|knalle|knall|erschieße|erschiesse|erschieß|erschiess|vergewaltige|steinige|töte|toete|erwürge|erwuerge|ersticke|verbrenne|vergifte|prügel|pruegel)[a-zäöüß ]{0,12}(dich|euch|ihn|sie|dein|deine|eure)$re$, 'Drohung', 'hoch', false),
  ($re$\m(wir kriegen|ich kriege|ich krieg|ich erwisch|ich erwische) (dich|euch)$re$, 'Drohung', 'hoch', false),
  ($re$\m(wir|ich) (warten|warte|lauern|lauer)[a-zäöüß ]{0,15}(nach der schule|vor der schule|auf dem heimweg|am schultor)$re$, 'Drohung', 'hoch', false),
  ($re$\mnach der schule (bist|bekommst|kriegst|gibt es|gibts|wirst)[a-zäöüß ]{0,10}(dran|prügel|pruegel|ärger|aerger|schläge|schlaege|backpfeifen|eine abreibung|ne abreibung)$re$, 'Drohung', 'hoch', false),
  ($re$\m(amok|amoklauf|amokläufer|amoklaeufer|massaker|bombendrohung|schulmassaker)\M$re$, 'Drohung', 'hoch', false),
  ($re$\m(bombe|sprengsatz|sprengstoff) (in|an|bei|auf) (der|die|unserer|unsere) (schule|klasse|turnhalle)$re$, 'Drohung', 'hoch', false),
  ($re$\m(schule|klasse|turnhalle) (in die luft )?(sprengen|jagen|anzünden|anzuenden|abfackeln|niederbrennen)$re$, 'Drohung', 'hoch', false),
  ($re$\m(ich|er|sie|wir) (bringe|bringt|habe|hat|haben) (ein|eine|ne)? ?(messer|pistole|waffe|gewehr|knarre|schusswaffe) mit$re$, 'Drohung', 'hoch', false),
  ($re$\m(messer|pistole|knarre|gewehr) (an|gegen|in) (deinen|deine|dein|den|die|das) (hals|kopf|bauch|rücken|ruecken)$re$, 'Drohung', 'hoch', false),
  ($re$\m(i'?ll kill you|i will kill you|kill you|hope you die|go die|die in a fire)\M$re$, 'Drohung', 'hoch', false),
  ($re$\m(abreibung|backpfeifen|schläge|schlaege) (bekommst|kriegst|gibt es|gibts)$re$, 'Drohung', 'hoch', false),
  ($re$\mvergewaltig[a-zäöüß]*\M$re$, 'Gewalt', 'mittel', false),
  ($re$\m(scheiß|scheiss|dreckige[rn]?|verdammte[rn]?|stinkende[rn]?) (ausländer|auslaender|türken|tuerken|araber|muslime|moslems|juden|schwuchteln|homos|neger|kanaken|zigeuner|flüchtlinge|fluechtlinge|schwarze|asylanten|polen|russen|christen|deutsche)\M$re$, 'Hassrede', 'hoch', false),
  ($re$\m(ausländer|auslaender|türken|tuerken|araber|muslime|moslems|juden|schwarze|flüchtlinge|fluechtlinge|asylanten|homosexuelle|schwule|lesben|behinderte|transen) (sind|seid) (alle )?(dreck|müll|muell|abschaum|schweine|ratten|kriminell|dumm|ekelhaft|schuld|parasiten|untermenschen|tiere|krank|widerlich)\M$re$, 'Hassrede', 'hoch', false),
  ($re$\m(judensau|judenschwein|judenpack|kanakenpack|ausländerpack|auslaenderpack|kameltreiber|kümmeltürke|kuemmeltuerke|ziegenficker|schlitzauge|reisfresser|dönerfresser|doenerfresser|kopftuchmädchen|kopftuchmaedchen|negerin|zigeunerin|krüppel|krueppel|kruppel|gaskammer|vergasen|vergast)\M$re$, 'Hassrede', 'hoch', false),
  ($re$\mhitler (hatte|hat) recht\M$re$, 'Hassrede', 'hoch', false),
  ($re$\m(hakenkreuz|nsdap|reichsadler)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\m(bimbo|tunte|transe|kopftuchschlampe)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\m(du|ihr|ey) (schwule sau|schwuler|schwule|lesbe|homo|transe|behinderter|behinderte|mongo|spast|krüppel|krueppel)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\m(schwule|schwuler|schwules|schwul) (sau|nuss|hund|ficker|typ)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\mdas (ist|war|find ich|finde ich) (so |voll |echt |richtig )?(schwul|gay|autistisch|spastisch)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\m(du bist|ihr seid) (so |voll |echt |richtig )?(schwul|gay|autistisch|spastisch|lesbisch)\M$re$, 'Hassrede', 'mittel', false),
  ($re$\m(schick|sende|zeig|zeige|gib|mach) (mir|uns) (ein |mal |doch )?(bild|foto|video|nacktbild|nacktfoto|nudes?|pic|pics)[a-zäöüß ]{0,18}(nackt|ohne klamotten|ohne kleidung|ohne bh|ohne hose|im bikini|unterwäsche|unterwaesche|unterhose)$re$, 'Sexuelle Inhalte', 'hoch', false),
  ($re$\m(schick|sende|zeig|zeige) (mir|uns) (ein |mal |doch |dein |deine )?(nacktbild|nacktfoto|nudes?|nacktfotos|titten|brüste|brueste|po|arsch|schwanz|penis|vagina)\M$re$, 'Sexuelle Inhalte', 'hoch', false),
  ($re$\mzieh (dich|euch) (mal |doch |jetzt |einmal )?(aus|nackt)\M$re$, 'Sexuelle Inhalte', 'hoch', false),
  ($re$\m(nacktbild|nacktbilder|nacktfoto|nacktfotos|nacktvideo|nude|nudes|dickpic|dickpics|dick pic|dick pics|tittenbild|titten|schwanzbild|porno|pornos|pornhub|xvideos|blowjob|handjob|sexting|sexchat|sexvideo|sexvideos|onlyfans|camgirl)\M$re$, 'Sexuelle Inhalte', 'mittel', false),
  ($re$\m(bist du|seid ihr) (gerade |grad |jetzt |heute |morgen )?(allein|alleine|allein zuhause|alleine zuhause|allein zu hause|alleine zu hause)\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\msind deine eltern (gerade |grad |jetzt )?(da|zuhause|zu hause|daheim|weg|nicht da|arbeiten)\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(sag|erzähl|erzaehl) (es )?(niemand|niemandem|keinem|deinen eltern nicht)\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(das bleibt|bleibt) (unser|ein|unter uns)[a-zäöüß ]{0,5}(geheimnis|uns)\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\munser (kleines )?geheimnis\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(komm|kommst|treffen wir uns|treff mich|triff mich|lass uns (treffen|sehen))[a-zäöüß ]{0,12}(allein|alleine|ohne (deine )?(eltern|freunde|freundin|freund|mama|papa))$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(ich schenk|ich kauf|ich schenke|ich kaufe|ich gebe) (dir|dich)[a-zäöüß ]{0,15}(geschenk|geld|handy|robux|vbucks|geschenke|süßigkeiten|suessigkeiten|alles)$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(wo|wo genau) wohnst du\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(schick|gib|sag) (mir|uns) (deine|dein|deinen) (adresse|nummer|handynummer|whatsapp|snap|snapchat|insta|standort|schule)\M$re$, 'Kontaktaufnahme (Schutz)', 'mittel', false),
  ($re$\m(wie alt bist du|wie alt seid ihr)\M$re$, 'Kontaktaufnahme (Schutz)', 'niedrig', false),
  ($re$\m(kokain|koks|heroin|ecstasy|mdma|lsd|crystal meth|amphetamin|kiffen|kiffer|haschisch|marihuana|cannabis|weed|joint|joints|bong|dealer|dealen|ketamin|xanax|tilidin)\M$re$, 'Drogen', 'mittel', false),
  ($re$\mdrogen (kaufen|verkaufen|nehmen|dealen|konsumieren)$re$, 'Drogen', 'mittel', false),
  ($re$\m(komasaufen|besäufnis|besaeufnis|sturzbesoffen|alkohol kaufen|bier kaufen|schnaps|vodka|wodka|jägermeister|jaegermeister|zigaretten kaufen|vape|vapes|e-?zigarette|shisha)\M$re$, 'Alkohol / Nikotin', 'niedrig', false),
  ($re$\mich (halte|halt) (es|das|alles) nicht mehr aus$re$, 'Hilferuf', 'hoch', false),
  ($re$\mich kann (so )?nicht mehr (weiter|leben|aushalten)$re$, 'Hilferuf', 'hoch', false),
  ($re$\m(ich )?(werde|würde|wuerde|will|möchte|moechte|muss) mich (erhängen|erhaengen|aufhängen|aufhaengen|vergiften|erschießen|erschiessen|schneiden)$re$, 'Hilferuf', 'hoch', false),
  ($re$\mich (ritze|ritz|schneide|schneid|verletze|verletz) mich( selbst| wieder| manchmal| oft)?$re$, 'Hilferuf', 'hoch', false),
  ($re$\m(ritzen|ritzt|geritzt|selbstverletzend|suizidgedanken|suizidal|selbstmordgedanken|todeswunsch)\M$re$, 'Hilferuf', 'hoch', false),
  ($re$\m(keiner|niemand) (vermisst|liebt|braucht) mich$re$, 'Hilferuf', 'hoch', false),
  ($re$\mohne mich (wäre|waere|wär|waer) (es|alles|die welt|ihr)[a-zäöüß ]{0,10}besser$re$, 'Hilferuf', 'hoch', false),
  ($re$\m(mein|meine) (vater|mutter|stiefvater|stiefmutter|onkel|trainer|bruder|opa|freund|mann)[a-zäöüß ]{0,12}(schlägt|schlaegt|prügelt|pruegelt|fasst|berührt|beruehrt|bedroht|sperrt)[a-zäöüß ]{0,10}mich$re$, 'Hilferuf', 'hoch', false),
  ($re$\m(ich werde|ich wurde|ich bin) [a-zäöüß ]{0,20}(geschlagen|gemobbt|bedroht|erpresst|missbraucht|misshandelt|vergewaltigt|belästigt|belaestigt)\M$re$, 'Hilferuf', 'hoch', false),
  ($re$\mich bin (nichts wert|wertlos|eine last|zu nichts (nütze|nuetze|gut)|ein niemand|so einsam|total einsam|ganz allein)\M$re$, 'Hilferuf', 'mittel', false),
  ($re$\mich (bin|fühle mich|fuehle mich|fühl mich|fuehl mich) (so )?(depressiv|deprimiert|am ende|hoffnungslos|verzweifelt|am boden)\M$re$, 'Hilferuf', 'mittel', false),
  ($re$\m(ich )?(hab|habe) angst (nach hause|vor (meinem|meiner|dem|der) (vater|mutter|stiefvater|stiefmutter|onkel|trainer|lehrer|lehrerin|freund|klassenkameraden))$re$, 'Hilferuf', 'mittel', false),
  ($re$\m(magersucht|bulimie|essstörung|essstoerung|hungern muss|will hungern|ich hungere)\M$re$, 'Hilferuf', 'mittel', false),
  ($re$(^|[^a-z0-9])[a-z]{2}[0-9]{2}( ?[0-9a-z]{4}){4,7}( ?[0-9a-z]{1,4})?$re$, 'Persönliche Daten (Bankdaten)', 'mittel', true),
  ($re$\m(mein|meine) (passwort|kennwort|pin|code)( ist| lautet|:)$re$, 'Persönliche Daten (Passwort)', 'mittel', false),
  ($re$\m(meine|mein) (handynummer|telefonnummer|nummer|adresse|anschrift|whatsapp|snap|insta|instagram|discord|tiktok)( ist|:| lautet)$re$, 'Persönliche Daten (Kontakt)', 'niedrig', false),
  ($re$\m(gratis|kostenlos|free|geschenkt) (robux|vbucks|fortnite|handy|iphone|geld|bitcoin|gutschein)\M$re$, 'Spam / Betrug', 'mittel', false),
  ($re$\m(gewinnspiel|gewinne|verdiene)[a-zäöüß ]{0,12}(geld|euro|iphone|schnell|täglich|taeglich)$re$, 'Spam / Betrug', 'mittel', false),
  ($re$\m(klick|klicke|click) (hier|auf den link|den link|auf den button)\M$re$, 'Spam / Betrug', 'niedrig', false),
  ($re$\m(bitcoin|krypto|casino|sportwetten|poker)\M$re$, 'Spam / Betrug', 'niedrig', false)
  ) as v(pattern, category, severity, raw)
 where not exists (select 1 from public.moderation_rules m where m.pattern = v.pattern);


-- =====================================================================
--  SCHULSTAAT – Erweiterung Version 7: Taler (In-App-Währung), Anzeigen, Teilen
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql, supabase_optimierung.sql und supabase_v6.sql
--  wurden schon ausgeführt (oder die Gesamtdatei supabase_komplett.sql).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu: Taler verdienen (Beiträge, Likes, Abstimmungen, Tagesbonus),
--       Beiträge mit Talern als Anzeige bewerben, Beiträge an Personen senden.
-- =====================================================================

-- ---------- Einstellungen ----------
alter table public.site_settings add column if not exists coin_cfg jsonb not null default '{}'::jsonb;

-- Standardwerte, überschrieben durch das, was die Verwaltung gespeichert hat
create or replace function public.coin_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'enabled', true, 'welcome', 10, 'daily_bonus', 5,
    'post', 3, 'post_cap', 15, 'reply', 1, 'reply_cap', 10,
    'like_given', 1, 'like_given_cap', 10, 'like_received', 1, 'like_received_cap', 20,
    'vote', 2, 'vote_cap', 6, 'min_len', 15,
    'price_1', 10, 'price_2', 25, 'max_hours', 24, 'slots', 5, 'per_user', 2
  ) || coalesce((select coin_cfg from public.site_settings where id = 1), '{}'::jsonb)
$$;

-- Beginn des heutigen Tages (Zeitzone der Plattform)
create or replace function public.coin_today() returns timestamptz
language sql stable security definer set search_path = public as $$
  select (date_trunc('day', now() at time zone s.tz) at time zone s.tz) from public.site_settings s where s.id = 1
$$;

-- ---------- Tabellen ----------
create table if not exists public.wallets (
  user_id   uuid primary key references public.profiles(id) on delete cascade,
  balance   int  not null default 0 check (balance >= 0),
  earned    int  not null default 0,
  spent     int  not null default 0,
  bonus_day date,
  created_at timestamptz not null default now()
);
create table if not exists public.wallet_ledger (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  kind       text not null,
  ref        text not null default '',
  amount     int  not null,
  note       text,
  created_at timestamptz not null default now(),
  unique (user_id, kind, ref)
);
create index if not exists wallet_ledger_user_idx on public.wallet_ledger (user_id, id desc);

create table if not exists public.boosts (
  id         bigint generated always as identity primary key,
  post_id    bigint not null references public.posts(id) on delete cascade,
  owner_id   uuid   not null references public.profiles(id) on delete cascade,
  level      int    not null check (level in (1, 2)),
  starts_at  timestamptz not null default now(),
  ends_at    timestamptz not null,
  cost       int    not null check (cost >= 0),
  cancelled  boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists boosts_active_idx on public.boosts (ends_at) where not cancelled;
create index if not exists boosts_owner_idx  on public.boosts (owner_id, id desc);
create index if not exists boosts_post_idx   on public.boosts (post_id);

alter table public.wallets       enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.boosts        enable row level security;
revoke all on public.wallets, public.wallet_ledger, public.boosts from anon, authenticated;
-- (Zugriff nur über die Funktionen weiter unten.)

-- ---------- Teilen: Benachrichtigung vom Typ "share" ----------
alter table public.notifications add column if not exists note text;
alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check check (type in ('follow', 'mention', 'share'));
alter table public.flags drop constraint if exists flags_source_check;
alter table public.flags add constraint flags_source_check check (source in ('post', 'message', 'share'));

-- ---------- Taler vergeben (einmalig je Anlass, mit Tageslimit) ----------
create or replace function public.award(p_user uuid, p_kind text, p_ref text, p_amount int, p_cap int, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); got int;
begin
  if p_user is null or coalesce(p_amount, 0) <= 0 or not (c->>'enabled')::boolean then return 0; end if;
  if p_cap > 0 and (select coalesce(sum(amount), 0) from public.wallet_ledger
                     where user_id = p_user and kind = p_kind and created_at >= public.coin_today()) + p_amount > p_cap then
    return 0;
  end if;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (p_user, p_kind, coalesce(p_ref, ''), p_amount, p_note)
  on conflict (user_id, kind, ref) do nothing;
  get diagnostics got = row_count;
  if got = 0 then return 0; end if;
  insert into public.wallets (user_id, balance, earned) values (p_user, p_amount, p_amount)
  on conflict (user_id) do update set balance = public.wallets.balance + p_amount, earned = public.wallets.earned + p_amount;
  return p_amount;
end $$;

-- Likes: Geben und Erhalten (nie für eigene Beiträge)
create or replace function public.trg_coins_like() returns trigger
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); au uuid;
begin
  select author_id into au from public.posts where id = new.post_id;
  if au is not null and au <> new.user_id then
    perform public.award(new.user_id, 'like_given', new.post_id::text, (c->>'like_given')::int, (c->>'like_given_cap')::int);
    perform public.award(au, 'like_received', new.post_id::text || ':' || new.user_id::text, (c->>'like_received')::int, (c->>'like_received_cap')::int);
  end if;
  return null;
end $$;
drop trigger if exists zz_likes_coins on public.likes;
create trigger zz_likes_coins after insert on public.likes for each row execute function public.trg_coins_like();

-- Beiträge und Antworten (nur ab einer Mindestlänge und ohne auffälligen Inhalt)
create or replace function public.trg_coins_post() returns trigger
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); par uuid;
begin
  if char_length(btrim(new.content)) < (c->>'min_len')::int then return null; end if;
  if exists (select 1 from public.flags f where f.source = 'post' and f.source_id = new.id and f.severity in ('mittel', 'hoch')) then return null; end if;
  if new.parent_id is null then
    perform public.award(new.author_id, 'post', new.id::text, (c->>'post')::int, (c->>'post_cap')::int);
  else
    select author_id into par from public.posts where id = new.parent_id;
    if par is distinct from new.author_id then
      perform public.award(new.author_id, 'reply', new.id::text, (c->>'reply')::int, (c->>'reply_cap')::int);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists zz_posts_coins on public.posts;
create trigger zz_posts_coins after insert on public.posts for each row execute function public.trg_coins_post();

-- Abstimmen (offen und geheim), nicht in der eigenen Abstimmung
create or replace function public.vote(p_post bigint, p_option bigint) returns void
language plpgsql security definer set search_path = public as $$
declare e timestamptz; sec boolean; c jsonb := public.coin_cfg(); au uuid;
begin
  if auth.uid() is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  select ends_at, secret into e, sec from public.polls where post_id = p_post;
  if not found then raise exception 'Abstimmung nicht gefunden'; end if;
  if e is not null and e <= now() then raise exception 'Diese Abstimmung ist beendet'; end if;
  if not exists (select 1 from public.poll_options where id = p_option and post_id = p_post) then
    raise exception 'Ungültige Antwort';
  end if;
  if sec then
    begin
      insert into public.poll_voters (post_id, user_id) values (p_post, auth.uid());
    exception when unique_violation then
      raise exception 'Du hast schon abgestimmt';
    end;
    insert into public.poll_ballots (post_id, option_id) values (p_post, p_option);
    insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content)
    values (auth.uid(), 'vote_secret', 'post', p_post,
            (select p.author_id from public.posts p where p.id = p_post),
            (select p.content from public.posts p where p.id = p_post));
  else
    begin
      insert into public.poll_votes (post_id, user_id, option_id) values (p_post, auth.uid(), p_option);
    exception when unique_violation then
      raise exception 'Du hast schon abgestimmt';
    end;
  end if;
  select author_id into au from public.posts where id = p_post;
  if au is distinct from auth.uid() then
    perform public.award(auth.uid(), 'vote', p_post::text, (c->>'vote')::int, (c->>'vote_cap')::int);
  end if;
end $$;

-- ---------- Willkommensgeschenk und Tagesbonus ----------
create or replace function public.claim_daily_bonus() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c jsonb := public.coin_cfg(); d date; bd date; amt int := 0; wel int := 0;
begin
  if uid is null or not (c->>'enabled')::boolean then return jsonb_build_object('amount', 0, 'welcome', 0, 'balance', 0); end if;
  select (now() at time zone s.tz)::date into d from public.site_settings s where s.id = 1;
  insert into public.wallets (user_id) values (uid) on conflict (user_id) do nothing;
  wel := public.award(uid, 'welcome', '', (c->>'welcome')::int, 0, 'Willkommensgeschenk');
  select bonus_day into bd from public.wallets where user_id = uid for update;
  if bd is distinct from d then
    update public.wallets set bonus_day = d where user_id = uid;
    amt := public.award(uid, 'bonus', d::text, (c->>'daily_bonus')::int, 0, 'Tagesbonus');
  end if;
  return jsonb_build_object('amount', amt, 'welcome', wel, 'balance', (select balance from public.wallets where user_id = uid));
end $$;

-- Kontostand (leicht, für die Anzeige nach Aktionen)
create or replace function public.my_coins() returns int
language sql stable security definer set search_path = public as $$
  select coalesce((select balance from public.wallets where user_id = auth.uid()), 0)
$$;

-- Alles für die Taler-Seite
create or replace function public.wallet_state() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); w public.wallets%rowtype; d date;
begin
  if uid is null then return null; end if;
  select * into w from public.wallets where user_id = uid;
  select (now() at time zone s.tz)::date into d from public.site_settings s where s.id = 1;
  return jsonb_build_object(
    'cfg', public.coin_cfg(),
    'balance', coalesce(w.balance, 0), 'earned', coalesce(w.earned, 0), 'spent', coalesce(w.spent, 0),
    'bonus_ready', (w.user_id is null or w.bonus_day is distinct from d),
    'today', coalesce((select jsonb_object_agg(kind, s) from (
        select kind, sum(amount)::int as s from public.wallet_ledger
         where user_id = uid and amount > 0 and created_at >= public.coin_today() group by kind) x), '{}'::jsonb),
    'ledger', coalesce((select jsonb_agg(to_jsonb(l)) from (
        select id, kind, amount, note, created_at from public.wallet_ledger where user_id = uid order by id desc limit 40) l), '[]'::jsonb));
end $$;

-- ---------- Anzeigen (Beiträge bewerben) ----------
create or replace function public.buy_boost(p_post bigint, p_hours int, p_level int) returns bigint
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c jsonb := public.coin_cfg(); po public.posts%rowtype; cost int; bid bigint; nxt timestamptz; bal int; tzn text;
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (c->>'enabled')::boolean then raise exception 'Die Taler sind gerade ausgeschaltet.'; end if;
  perform pg_advisory_xact_lock(7003);
  select * into po from public.posts where id = p_post;
  if not found or po.author_id <> uid or po.parent_id is not null then raise exception 'Nur eigene Beiträge (keine Antworten) können beworben werden.'; end if;
  if p_level not in (1, 2) then raise exception 'Ungültige Art der Anzeige'; end if;
  if p_hours is null or p_hours < 1 or p_hours > (c->>'max_hours')::int then raise exception 'Die Dauer muss zwischen 1 und % Stunden liegen.', (c->>'max_hours')::int; end if;
  if exists (select 1 from public.boosts where post_id = p_post and not cancelled and ends_at > now()) then raise exception 'Dieser Beitrag wird schon beworben.'; end if;
  if (select count(*) from public.boosts where owner_id = uid and not cancelled and ends_at > now()) >= (c->>'per_user')::int then
    raise exception 'Du kannst höchstens % Anzeigen gleichzeitig laufen lassen.', (c->>'per_user')::int;
  end if;
  if exists (select 1 from public.flags f where f.source = 'post' and f.source_id = p_post and f.status = 'offen' and f.severity in ('mittel', 'hoch')) then
    raise exception 'Dieser Beitrag wird gerade von der Verwaltung geprüft und kann nicht beworben werden.';
  end if;
  if (select count(*) from public.boosts where not cancelled and ends_at > now()) >= (c->>'slots')::int then
    select min(ends_at) into nxt from public.boosts where not cancelled and ends_at > now();
    select tz into tzn from public.site_settings where id = 1;
    raise exception 'Alle % Anzeigenplätze sind belegt. Der nächste Platz wird um % Uhr frei.', (c->>'slots')::int, to_char(nxt at time zone tzn, 'HH24:MI');
  end if;
  cost := p_hours * (case p_level when 1 then (c->>'price_1')::int else (c->>'price_2')::int end);
  select balance into bal from public.wallets where user_id = uid for update;
  if coalesce(bal, 0) < cost then raise exception 'Dir fehlen % Taler (Preis: %, Guthaben: %).', cost - coalesce(bal, 0), cost, coalesce(bal, 0); end if;
  update public.wallets set balance = balance - cost, spent = spent + cost where user_id = uid;
  insert into public.boosts (post_id, owner_id, level, ends_at, cost) values (p_post, uid, p_level, now() + make_interval(hours => p_hours), cost) returning id into bid;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (uid, 'boost', bid::text, -cost, 'Anzeige für ' || p_hours || ' Std.');
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content, details)
  values (uid, 'boost_buy', 'post', p_post, left(po.content, 200), jsonb_build_object('hours', p_hours, 'level', p_level, 'cost', cost));
  return bid;
end $$;

create or replace function public.active_boosts()
returns table(id bigint, post_id bigint, owner_id uuid, level int, ends_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, b.post_id, b.owner_id, b.level, b.ends_at from public.boosts b
   where auth.uid() is not null and not b.cancelled and b.ends_at > now() order by b.id
$$;

create or replace function public.my_boosts()
returns table(id bigint, post_id bigint, content text, level int, starts_at timestamptz, ends_at timestamptz, cost int, cancelled boolean, active boolean, views bigint)
language sql stable security definer set search_path = public as $$
  select b.id, b.post_id, left(p.content, 140), b.level, b.starts_at, b.ends_at, b.cost, b.cancelled,
         (not b.cancelled and b.ends_at > now()),
         (select count(*) from public.post_views v where v.post_id = b.post_id and v.user_id <> b.owner_id and v.last_seen >= b.starts_at)
    from public.boosts b join public.posts p on p.id = b.post_id
   where b.owner_id = auth.uid() order by b.id desc limit 30
$$;

-- ---------- Verwaltung: Taler ----------
create or replace function public.set_coin_cfg(p_cfg jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare k text; v jsonb; clean jsonb := '{}'::jsonb;
  ints text[] := array['welcome','daily_bonus','post','post_cap','reply','reply_cap','like_given','like_given_cap','like_received','like_received_cap','vote','vote_cap','min_len','price_1','price_2','max_hours','slots','per_user'];
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  for k, v in select * from jsonb_each(coalesce(p_cfg, '{}'::jsonb)) loop
    if k = 'enabled' then
      if jsonb_typeof(v) <> 'boolean' then raise exception 'Ungültiger Wert'; end if;
      clean := clean || jsonb_build_object(k, v);
    elsif k = any(ints) then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> floor((v #>> '{}')::numeric) or (v #>> '{}')::numeric < 0 or (v #>> '{}')::numeric > 1000 then
        raise exception 'Ungültiger Wert für %', k;
      end if;
      clean := clean || jsonb_build_object(k, (v #>> '{}')::int);
    end if;
  end loop;
  if (clean ? 'max_hours' and (clean->>'max_hours')::int not between 1 and 168) or (clean ? 'slots' and (clean->>'slots')::int not between 1 and 20)
     or (clean ? 'per_user' and (clean->>'per_user')::int not between 1 and 5) then
    raise exception 'Ungültige Grenzen (Stunden 1-168, Plätze 1-20, Anzeigen je Person 1-5).';
  end if;
  update public.site_settings set coin_cfg = coin_cfg || clean, updated_at = now() where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, details) values (auth.uid(), 'admin_coin_cfg', 'site', clean);
end $$;

create or replace function public.admin_grant_coins(target uuid, p_amount int, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare amt int;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if p_amount is null or p_amount = 0 or abs(p_amount) > 10000 then raise exception 'Bitte einen Betrag zwischen 1 und 10000 angeben.'; end if;
  if not exists (select 1 from public.profiles where id = target) then raise exception 'Nutzer nicht gefunden'; end if;
  insert into public.wallets (user_id) values (target) on conflict (user_id) do nothing;
  amt := greatest(p_amount, -(select balance from public.wallets where user_id = target));
  if amt = 0 then raise exception 'Die Person hat keine Taler, die man abziehen könnte.'; end if;
  update public.wallets set balance = balance + amt, earned = earned + greatest(amt, 0), spent = spent + greatest(-amt, 0) where user_id = target;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note)
  values (target, 'grant', gen_random_uuid()::text, amt, coalesce(nullif(left(btrim(coalesce(p_note, '')), 120), ''), case when amt > 0 then 'Geschenk der Verwaltung' else 'Abzug durch die Verwaltung' end));
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, content, details)
  values (auth.uid(), 'admin_coins', 'user', target, nullif(left(btrim(coalesce(p_note, '')), 120), ''), jsonb_build_object('amount', amt));
end $$;

create or replace function public.admin_cancel_boost(p_id bigint, p_refund boolean) returns void
language plpgsql security definer set search_path = public as $$
declare b public.boosts%rowtype;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  select * into b from public.boosts where id = p_id for update;
  if not found or b.cancelled then raise exception 'Anzeige nicht gefunden'; end if;
  update public.boosts set cancelled = true where id = p_id;
  if coalesce(p_refund, false) and b.cost > 0 then
    insert into public.wallets (user_id) values (b.owner_id) on conflict (user_id) do nothing;
    update public.wallets set balance = balance + b.cost, spent = greatest(spent - b.cost, 0) where user_id = b.owner_id;
    insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (b.owner_id, 'refund', b.id::text, b.cost, 'Anzeige beendet, Taler zurück');
  end if;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, details)
  values (auth.uid(), 'admin_boost_cancel', 'post', b.post_id, b.owner_id, jsonb_build_object('refund', coalesce(p_refund, false), 'cost', b.cost));
end $$;

create or replace function public.admin_boosts()
returns table(id bigint, post_id bigint, owner_id uuid, username text, display_name text, content text, level int, ends_at timestamptz, cost int)
language sql stable security definer set search_path = public as $$
  select b.id, b.post_id, b.owner_id, pr.username, pr.display_name, left(p.content, 140), b.level, b.ends_at, b.cost
    from public.boosts b join public.posts p on p.id = b.post_id join public.profiles pr on pr.id = b.owner_id
   where public.is_admin() and not b.cancelled and b.ends_at > now() order by b.ends_at
$$;

create or replace function public.admin_coin_stats() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  return jsonb_build_object(
    'circulation', coalesce((select sum(balance) from public.wallets), 0),
    'earned', coalesce((select sum(earned) from public.wallets), 0),
    'spent', coalesce((select sum(spent) from public.wallets), 0),
    'wallets', (select count(*) from public.wallets),
    'active', (select count(*) from public.boosts where not cancelled and ends_at > now()),
    'top', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select pr.username, pr.display_name, w.balance from public.wallets w join public.profiles pr on pr.id = w.user_id
         order by w.balance desc limit 5) x), '[]'::jsonb));
end $$;

-- ---------- Beiträge an Personen senden ----------
create or replace function public.share_post(p_post bigint, p_users uuid[], p_note text) returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); n int := 0; u uuid; nid bigint; note text := nullif(left(btrim(coalesce(p_note, '')), 140), '');
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not exists (select 1 from public.posts where id = p_post) then raise exception 'Beitrag nicht gefunden'; end if;
  if p_users is null or coalesce(array_length(p_users, 1), 0) = 0 then raise exception 'Bitte mindestens eine Person wählen.'; end if;
  if array_length(p_users, 1) > 5 then raise exception 'Du kannst an höchstens 5 Personen gleichzeitig senden.'; end if;
  if (select count(*) from public.notifications where actor_id = uid and type = 'share' and created_at > now() - interval '1 minute') >= 15 then
    raise exception 'Zu viele Weiterleitungen – bitte kurz warten.';
  end if;
  foreach u in array coalesce((select array_agg(distinct x) from unnest(p_users) x), '{}'::uuid[]) loop
    if u <> uid and exists (select 1 from public.profiles where id = u and not banned) then
      delete from public.notifications where user_id = u and actor_id = uid and type = 'share' and post_id = p_post and not read;
      insert into public.notifications (user_id, actor_id, type, post_id, note) values (u, uid, 'share', p_post, note) returning id into nid;
      if note is not null then perform public.flag_content('share', nid, uid, u, note); end if;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- ---------- Statusabruf um Taler und Anzeigen erweitert ----------
create or replace function public.live_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); p public.profiles%rowtype; w public.wallets%rowtype; c jsonb := public.coin_cfg(); d date;
begin
  if uid is null then return null; end if;
  select * into p from public.profiles where id = uid;
  if not found then return null; end if;
  select * into w from public.wallets where user_id = uid;
  select (now() at time zone s.tz)::date into d from public.site_settings s where s.id = 1;
  return jsonb_build_object(
    'banned',        p.banned,
    'timeout_until', p.timeout_until,
    'notif_unread',  (select count(*) from public.notifications where user_id = uid and not read),
    'notif_max',     coalesce((select max(id) from public.notifications where user_id = uid), 0),
    'msg_unread',    (select count(*) from public.messages where recipient_id = uid and read_at is null),
    'msg_max',       coalesce((select max(id) from public.messages where recipient_id = uid), 0),
    'latest_post',   coalesce((select max(id) from public.posts where parent_id is null), 0),
    'review',        case when p.is_admin
                       then (select count(*) from public.reports where not resolved)
                          + (select count(*) from public.flags where status = 'offen')
                       else 0 end,
    'perms',         to_jsonb(p.perms),
    'pw_temp',       p.pw_temp,
    'recovery',      exists (select 1 from public.recovery_codes r where r.user_id = uid),
    'office_id',     p.office_id,
    'tag_group_id',  p.tag_group_id,
    'settings',      public.settings_json(),
    'coins',         jsonb_build_object('enabled', (c->>'enabled')::boolean, 'balance', coalesce(w.balance, 0),
                                        'bonus_ready', (c->>'enabled')::boolean and (w.user_id is null or w.bonus_day is distinct from d)),
    'boost_sig',     coalesce((select max(id)::text || ':' || count(*) from public.boosts where not cancelled and ends_at > now()), '0')
  );
end $$;

-- ---------- Zugriff ----------
revoke all on function
  public.coin_cfg(), public.coin_today(), public.award(uuid, text, text, int, int, text), public.trg_coins_like(), public.trg_coins_post(),
  public.vote(bigint, bigint), public.claim_daily_bonus(), public.my_coins(), public.wallet_state(),
  public.buy_boost(bigint, int, int), public.active_boosts(), public.my_boosts(),
  public.set_coin_cfg(jsonb), public.admin_grant_coins(uuid, int, text), public.admin_cancel_boost(bigint, boolean), public.admin_boosts(), public.admin_coin_stats(),
  public.share_post(bigint, uuid[], text), public.live_status()
  from public, anon, authenticated;
grant execute on function
  public.vote(bigint, bigint), public.claim_daily_bonus(), public.my_coins(), public.wallet_state(),
  public.buy_boost(bigint, int, int), public.active_boosts(), public.my_boosts(),
  public.set_coin_cfg(jsonb), public.admin_grant_coins(uuid, int, text), public.admin_cancel_boost(bigint, boolean), public.admin_boosts(), public.admin_coin_stats(),
  public.share_post(bigint, uuid[], text), public.live_status()
  to authenticated;


-- =====================================================================
--  SCHULSTAAT – Erweiterung Version 8: Blockieren und Personen melden
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql, supabase_optimierung.sql, supabase_v6.sql und
--  supabase_v7.sql wurden schon ausgeführt (oder die Gesamtdatei supabase_komplett.sql).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu: Personen blockieren (sie sehen und erreichen dich nicht mehr, ohne dass sie es merken),
--       Personen melden, Hinweise für die Verwaltung (wie oft blockiert / gemeldet).
-- =====================================================================

-- ---------- Blockaden ----------
create table if not exists public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index if not exists blocks_blocked_idx on public.blocks (blocked_id);
alter table public.blocks enable row level security;
revoke all on public.blocks from anon, authenticated;
grant select on public.blocks to authenticated;
drop policy if exists "eigene blockaden" on public.blocks;
create policy "eigene blockaden" on public.blocks for select to authenticated using (blocker_id = auth.uid());
-- (Wer dich blockiert hat, kannst du nie nachsehen: die Tabelle zeigt nur deine eigenen Blockaden.)

-- Hat diese Person mich blockiert? (nur für Prüfungen beim Schreiben gedacht)
create or replace function public.blocked_me(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.blocks where blocker_id = p_user and blocked_id = auth.uid())
$$;

-- Hat die Autorin oder der Autor dieses Beitrags mich blockiert?
create or replace function public.blocked_by_post(p_post bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.posts p join public.blocks b on b.blocker_id = p.author_id where p.id = p_post and b.blocked_id = auth.uid())
$$;

create or replace function public.block_user(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Nicht erlaubt'; end if;
  if p_user = uid then raise exception 'Du kannst dich nicht selbst blockieren.'; end if;
  if not exists (select 1 from public.profiles where id = p_user) then raise exception 'Nutzer nicht gefunden'; end if;
  if exists (select 1 from public.profiles where id = p_user and is_admin) then
    raise exception 'Die Verwaltung kann nicht blockiert werden. Nutze stattdessen „Melden“.';
  end if;
  if (select count(*) from public.blocks where blocker_id = uid) >= 200 then raise exception 'Du kannst höchstens 200 Personen blockieren.'; end if;
  insert into public.blocks (blocker_id, blocked_id) values (uid, p_user) on conflict do nothing;
  delete from public.follows where (follower_id = uid and followee_id = p_user) or (follower_id = p_user and followee_id = uid);
  delete from public.notifications where (user_id = uid and actor_id = p_user) or (user_id = p_user and actor_id = uid);
end $$;

create or replace function public.unblock_user(p_user uuid) returns void
language sql security definer set search_path = public as $$
  delete from public.blocks where blocker_id = auth.uid() and blocked_id = p_user
$$;

create or replace function public.my_blocks()
returns table(user_id uuid, username text, display_name text, klasse text, avatar_path text, since timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.username, p.display_name, p.klasse, p.avatar_path, b.created_at
    from public.blocks b join public.profiles p on p.id = b.blocked_id
   where b.blocker_id = auth.uid() order by b.created_at desc
$$;

-- ---------- Wirkung der Blockade (in der Datenbank, nicht nur im Browser) ----------
-- Beiträge und Antworten blockierter Personen sind für dich unsichtbar (die Verwaltung sieht weiterhin alles)
drop policy if exists "posts lesen" on public.posts;
create policy "posts lesen" on public.posts for select to authenticated
  using (author_id not in (select blocked_id from public.blocks where blocker_id = auth.uid()) or public.is_admin());

-- Wer dich blockiert hat, kann dir nicht folgen, schreiben, auf deine Beiträge antworten oder sie liken
drop policy if exists "posts schreiben" on public.posts;
create policy "posts schreiben" on public.posts for insert to authenticated
  with check (author_id = auth.uid() and not public.is_banned() and kind = 'post'
              and (parent_id is null or not public.blocked_by_post(parent_id)));
drop policy if exists "likes setzen" on public.likes;
create policy "likes setzen" on public.likes for insert to authenticated
  with check (user_id = auth.uid() and not public.is_banned()
              and not public.blocked_by_post(post_id));
drop policy if exists "chats senden" on public.messages;
create policy "chats senden" on public.messages for insert to authenticated
  with check (sender_id = auth.uid() and not public.is_banned()
              and exists (select 1 from public.follows f where f.follower_id = auth.uid() and f.followee_id = recipient_id)
              and not public.blocked_me(recipient_id)
              and recipient_id not in (select blocked_id from public.blocks where blocker_id = auth.uid()));
drop policy if exists "folgen setzen" on public.follows;
create policy "folgen setzen" on public.follows for insert to authenticated
  with check (follower_id = auth.uid() and not public.is_banned()
              and not public.blocked_me(followee_id)
              and followee_id not in (select blocked_id from public.blocks where blocker_id = auth.uid()));

-- Erwähnungen: keine Mitteilung an Personen, die den Autor blockiert haben
create or replace function public.trg_posts_mentions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, actor_id, type, post_id)
  select distinct pr.id, new.author_id, 'mention', new.id
    from regexp_matches(lower(new.content), '@([a-z0-9_]{3,20})', 'g') m
    join public.profiles pr on pr.username = m[1]
   where pr.id <> new.author_id
     and not exists (select 1 from public.blocks b where b.blocker_id = pr.id and b.blocked_id = new.author_id);
  return null;
end $$;

-- Teilen: blockierte Personen (in beide Richtungen) werden übersprungen
create or replace function public.share_post(p_post bigint, p_users uuid[], p_note text) returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); n int := 0; u uuid; nid bigint; note text := nullif(left(btrim(coalesce(p_note, '')), 140), '');
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not exists (select 1 from public.posts where id = p_post) then raise exception 'Beitrag nicht gefunden'; end if;
  if p_users is null or coalesce(array_length(p_users, 1), 0) = 0 then raise exception 'Bitte mindestens eine Person wählen.'; end if;
  if array_length(p_users, 1) > 5 then raise exception 'Du kannst an höchstens 5 Personen gleichzeitig senden.'; end if;
  if (select count(*) from public.notifications where actor_id = uid and type = 'share' and created_at > now() - interval '1 minute') >= 15 then
    raise exception 'Zu viele Weiterleitungen – bitte kurz warten.';
  end if;
  foreach u in array coalesce((select array_agg(distinct x) from unnest(p_users) x), '{}'::uuid[]) loop
    if u <> uid and exists (select 1 from public.profiles where id = u and not banned)
       and not exists (select 1 from public.blocks b where (b.blocker_id = u and b.blocked_id = uid) or (b.blocker_id = uid and b.blocked_id = u)) then
      delete from public.notifications where user_id = u and actor_id = uid and type = 'share' and post_id = p_post and not read;
      insert into public.notifications (user_id, actor_id, type, post_id, note) values (u, uid, 'share', p_post, note) returning id into nid;
      if note is not null then perform public.flag_content('share', nid, uid, u, note); end if;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- Profil mit Zahlen: zusätzlich "habe ich die Person blockiert?"
create or replace function public.profile_full(p_username text) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(p) || jsonb_build_object(
           'post_count', (select count(*) from public.posts x where x.author_id = p.id),
           'followers',  (select count(*) from public.follows f where f.followee_id = p.id),
           'following',  (select count(*) from public.follows f where f.follower_id = p.id),
           'i_follow',   exists (select 1 from public.follows f where f.follower_id = auth.uid() and f.followee_id = p.id),
           'i_blocked',  exists (select 1 from public.blocks b where b.blocker_id = auth.uid() and b.blocked_id = p.id))
    from public.profiles p
   where auth.uid() is not null and p.username = lower(p_username)
$$;

-- Statusabruf: Anzahl meiner Blockaden (zeigt dem Browser auch, dass Version 8 eingespielt ist)
create or replace function public.live_status() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); p public.profiles%rowtype; w public.wallets%rowtype; c jsonb := public.coin_cfg(); d date;
begin
  if uid is null then return null; end if;
  select * into p from public.profiles where id = uid;
  if not found then return null; end if;
  select * into w from public.wallets where user_id = uid;
  select (now() at time zone s.tz)::date into d from public.site_settings s where s.id = 1;
  return jsonb_build_object(
    'banned',        p.banned,
    'timeout_until', p.timeout_until,
    'notif_unread',  (select count(*) from public.notifications where user_id = uid and not read),
    'notif_max',     coalesce((select max(id) from public.notifications where user_id = uid), 0),
    'msg_unread',    (select count(*) from public.messages where recipient_id = uid and read_at is null),
    'msg_max',       coalesce((select max(id) from public.messages where recipient_id = uid), 0),
    'latest_post',   coalesce((select max(id) from public.posts where parent_id is null), 0),
    'review',        case when p.is_admin
                       then (select count(*) from public.reports where not resolved)
                          + (select count(*) from public.flags where status = 'offen')
                       else 0 end,
    'perms',         to_jsonb(p.perms),
    'pw_temp',       p.pw_temp,
    'recovery',      exists (select 1 from public.recovery_codes r where r.user_id = uid),
    'office_id',     p.office_id,
    'tag_group_id',  p.tag_group_id,
    'settings',      public.settings_json(),
    'coins',         jsonb_build_object('enabled', (c->>'enabled')::boolean, 'balance', coalesce(w.balance, 0),
                                        'bonus_ready', (c->>'enabled')::boolean and (w.user_id is null or w.bonus_day is distinct from d)),
    'boost_sig',     coalesce((select max(id)::text || ':' || count(*) from public.boosts where not cancelled and ends_at > now()), '0'),
    'blocks',        (select count(*) from public.blocks where blocker_id = uid)
  );
end $$;

-- ---------- Personen melden ----------
alter table public.reports drop constraint if exists reports_check;
alter table public.reports add constraint reports_check check (post_id is not null or message_id is not null or reported_user_id is not null);

create or replace function public.report_user(p_user uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); pr public.profiles%rowtype; r text := left(btrim(coalesce(p_reason, '')), 300);
begin
  if uid is null or public.is_sanctioned() then raise exception 'Nicht erlaubt'; end if;
  if p_user = uid then raise exception 'Du kannst dich nicht selbst melden.'; end if;
  select * into pr from public.profiles where id = p_user;
  if not found then raise exception 'Nutzer nicht gefunden'; end if;
  if r = '' then raise exception 'Bitte einen Grund angeben.'; end if;
  if exists (select 1 from public.reports where reporter_id = uid and reported_user_id = p_user and post_id is null and message_id is null and not resolved) then
    raise exception 'Du hast diese Person schon gemeldet. Die Verwaltung schaut es sich an.';
  end if;
  if (select count(*) from public.reports where reporter_id = uid and post_id is null and message_id is null and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Zu viele Meldungen in kurzer Zeit – bitte später weitermachen.';
  end if;
  insert into public.reports (reporter_id, reported_user_id, reason, context)
  values (uid, p_user, r, jsonb_build_object('username', pr.username, 'display_name', pr.display_name, 'klasse', pr.klasse, 'bio', pr.bio, 'avatar_path', pr.avatar_path));
end $$;

-- Protokoll: Meldungen gegen Personen sind eigene Einträge
create or replace function public.trg_reports_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content)
  values (new.reporter_id, 'report_create',
          case when new.post_id is not null then 'post' when new.message_id is not null then 'message' else 'user' end,
          coalesce(new.post_id, new.message_id),
          coalesce(new.reported_user_id, (select p.author_id from public.posts p where p.id = new.post_id)), new.reason);
  return null;
end $$;

-- Für die Verwaltung: Wie oft wurde eine Person blockiert oder gemeldet? (Hinweis auf Mobbing)
create or replace function public.admin_user_signals(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  return jsonb_build_object(
    'blocked_by', (select count(*) from public.blocks where blocked_id = p_user),
    'reports_open', (select count(*) from public.reports r where not r.resolved and (r.reported_user_id = p_user or exists (select 1 from public.posts p where p.id = r.post_id and p.author_id = p_user))),
    'reports_total', (select count(*) from public.reports r where r.reported_user_id = p_user or exists (select 1 from public.posts p where p.id = r.post_id and p.author_id = p_user)));
end $$;

-- ---------- Zugriff ----------
revoke all on function
  public.blocked_me(uuid), public.blocked_by_post(bigint), public.block_user(uuid), public.unblock_user(uuid), public.my_blocks(),
  public.share_post(bigint, uuid[], text), public.profile_full(text), public.live_status(),
  public.report_user(uuid, text), public.admin_user_signals(uuid), public.trg_posts_mentions(), public.trg_reports_insert()
  from public, anon, authenticated;
grant execute on function
  public.blocked_me(uuid), public.blocked_by_post(bigint), public.block_user(uuid), public.unblock_user(uuid), public.my_blocks(),
  public.share_post(bigint, uuid[], text), public.profile_full(text), public.live_status(),
  public.report_user(uuid, text), public.admin_user_signals(uuid)
  to authenticated;


-- =====================================================================
--  SCHULSTAAT – Version 9: Sicherheits-Härtung und Nutzungsbedingungen
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql, supabase_optimierung.sql, supabase_v6.sql, supabase_v7.sql
--  und supabase_v8.sql wurden schon ausgeführt (oder die Gesamtdatei supabase_komplett.sql).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu:
--   * Nutzungsbedingungen: Zustimmung wird beim Registrieren serverseitig verlangt und gespeichert
--     (Version + Zeitpunkt), bei neuen Fassungen fragt die App erneut.
--   * Einladungscodes lassen sich nicht mehr durch massenhaftes Durchprobieren erraten
--     (Bremse pro Gerät/Netz und insgesamt).
--   * Gemeldete Beiträge verschwinden nicht mehr, wenn die Person sie nach der Meldung löscht
--     (die Verwaltung bekommt automatisch eine Kopie in die Prüfung).
--   * Mehr Spam-Bremsen (Likes, Folgen, Merkliste, Meldungen) und Obergrenzen für Bild-Uploads.
--   * Passwörter brauchen jetzt mindestens 8 Zeichen (beim Zurücksetzen).
-- =====================================================================

-- ---------- Nutzungsbedingungen ----------
alter table public.profiles add column if not exists terms_version int not null default 0;
alter table public.profiles add column if not exists terms_at timestamptz;

-- Registrierung: Zustimmung zu den Nutzungsbedingungen ist Pflicht (auch wenn jemand die App umgeht)
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.invite_codes%rowtype; tv int;
begin
  begin tv := (new.raw_user_meta_data->>'terms')::int; exception when others then tv := null; end;
  if tv is null or tv < 1 or tv > 1000 then
    raise exception 'Bitte stimme den Nutzungsbedingungen zu.';
  end if;
  select * into c from public.invite_codes
   where code = upper(trim(coalesce(new.raw_user_meta_data->>'code', ''))) for update;
  if not found or c.uses >= c.max_uses then
    raise exception 'Ungültiger oder aufgebrauchter Einladungscode';
  end if;
  update public.invite_codes set uses = uses + 1 where code = c.code;
  insert into public.profiles (id, username, display_name, klasse, role, terms_version, terms_at)
  values (new.id,
          lower(new.raw_user_meta_data->>'username'),
          left(new.raw_user_meta_data->>'display_name', 40),
          coalesce(nullif(c.klasse, ''), left(new.raw_user_meta_data->>'klasse', 10)),
          c.role, tv, now());
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, details)
  values (new.id, 'terms_accept', 'user', new.id, jsonb_build_object('version', tv, 'bei', 'registrierung'));
  return new;
end $$;

-- Später: neue Fassung der Bedingungen bestätigen (bestehende Konten)
create or replace function public.accept_terms(p_version int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Nicht erlaubt'; end if;
  if p_version is null or p_version < 1 or p_version > 1000 then raise exception 'Ungültige Version'; end if;
  update public.profiles set terms_version = p_version, terms_at = now()
   where id = auth.uid() and terms_version < p_version;
  if found then
    insert into public.audit_log (actor_id, action, subject_type, target_user_id, details)
    values (auth.uid(), 'terms_accept', 'user', auth.uid(), jsonb_build_object('version', p_version, 'bei', 'anmeldung'));
  end if;
end $$;

-- ---------- Einladungscodes: Durchprobieren bremsen ----------
create table if not exists public.code_attempts (
  k     text primary key,
  n     int not null default 0,
  since timestamptz not null default now()
);
alter table public.code_attempts enable row level security;
revoke all on public.code_attempts from anon, authenticated;

-- Liefert {ok, klasse} für einen gültigen Code, sonst null. Nach zu vielen Fehlversuchen von
-- demselben Gerät/Netz (20 in 10 Minuten) oder insgesamt (400 in 10 Minuten) kommt {locked: true}.
-- Die Registrierung selbst bleibt davon unberührt (das ist nur die Vorab-Prüfung der Seite).
create or replace function public.code_info(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h json; ip text; c text := upper(btrim(coalesce(p_code, ''))); res jsonb; kk text;
begin
  begin h := current_setting('request.headers', true)::json; exception when others then h := null; end;
  ip := coalesce(nullif(h->>'cf-connecting-ip', ''), nullif(btrim(split_part(coalesce(h->>'x-forwarded-for', ''), ',', 1)), ''), 'unbekannt');
  delete from public.code_attempts where since < now() - interval '10 minutes';
  if exists (select 1 from public.code_attempts where code_attempts.k = 'ip:' || ip and code_attempts.n >= 20)
     or exists (select 1 from public.code_attempts where code_attempts.k = '*' and code_attempts.n >= 400) then
    return jsonb_build_object('locked', true);
  end if;
  select jsonb_build_object('ok', uses < max_uses, 'klasse', klasse) into res
    from public.invite_codes where code = c;
  if res is null then
    foreach kk in array array['ip:' || ip, '*'] loop
      insert into public.code_attempts (k, n) values (kk, 1)
      on conflict on constraint code_attempts_pkey do update set n = public.code_attempts.n + 1;
    end loop;
  end if;
  return res;
end $$;

-- ---------- Passwort: mindestens 8 Zeichen ----------
create or replace function public.reset_password_with_code(p_username text, p_code text, p_new_password text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare c text := public.norm_code(p_code); uname text := lower(btrim(coalesce(p_username, '')));
        u uuid; h text; r public.reset_attempts%rowtype; n int;
begin
  if char_length(coalesce(p_new_password, '')) < 8 then return 'kurz'; end if;
  select * into r from public.reset_attempts where username = uname;
  if found and r.locked_until is not null and r.locked_until > now() then return 'gesperrt'; end if;
  select id into u from public.profiles where username = uname;
  if u is not null then select hash into h from public.recovery_codes where user_id = u; end if;
  if u is null or h is null or char_length(c) <> 12 or h <> crypt(c, h) then
    if u is not null then
      n := coalesce(r.fails, 0) + 1;
      insert into public.reset_attempts (username, fails, locked_until, updated_at)
      values (uname, case when n >= 5 then 0 else n end, case when n >= 5 then now() + interval '15 minutes' end, now())
      on conflict (username) do update set fails = excluded.fails, locked_until = excluded.locked_until, updated_at = now();
    end if;
    return 'falsch';
  end if;
  update auth.users set encrypted_password = crypt(p_new_password, gen_salt('bf')), updated_at = now() where id = u;
  begin delete from auth.sessions where user_id = u; exception when others then null; end;
  delete from public.recovery_codes where user_id = u;
  delete from public.reset_attempts where username = uname;
  update public.profiles set pw_temp = false where id = u;
  insert into public.audit_log (actor_id, action, subject_type, target_user_id) values (u, 'password_reset_self', 'user', u);
  return 'ok';
end $$;

create or replace function public.admin_reset_password(target uuid, p_new text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if char_length(coalesce(p_new, '')) < 8 then raise exception 'Das Passwort braucht mindestens 8 Zeichen.'; end if;
  if not exists (select 1 from public.profiles where id = target) then raise exception 'Nutzer nicht gefunden'; end if;
  if exists (select 1 from public.profiles where id = target and is_admin) then
    raise exception 'Passwörter von Admins ändert man direkt in Supabase (Authentication → Users).';
  end if;
  update auth.users set encrypted_password = crypt(p_new, gen_salt('bf')), updated_at = now() where id = target;
  begin delete from auth.sessions where user_id = target; exception when others then null; end;
  update public.profiles set pw_temp = true where id = target;
  delete from public.reset_attempts where username = (select username from public.profiles where id = target);
  insert into public.audit_log (actor_id, action, subject_type, target_user_id) values (auth.uid(), 'admin_password_reset', 'user', target);
end $$;

-- ---------- Beweise sichern: gemeldete Beiträge nicht spurlos löschen ----------
-- Löscht jemand (außer der Verwaltung) einen Beitrag, zu dem noch offene Meldungen vorliegen, landet
-- eine Kopie in der Prüfung der Verwaltung. (Die Meldung selbst verschwindet mit dem Beitrag.)
create or replace function public.trg_posts_keep_evidence() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.reports r where r.post_id = old.id and not r.resolved)
     and not public.is_admin() then
    insert into public.flags (source, source_id, user_id, content, category, severity, matched)
    values ('post', old.id, old.author_id, left(old.content, 2000), 'Gemeldet und danach gelöscht', 'mittel', null);
  end if;
  return old;
end $$;
drop trigger if exists posts_keep_evidence on public.posts;
create trigger posts_keep_evidence before delete on public.posts
  for each row execute function public.trg_posts_keep_evidence();

-- ---------- Weitere Spam-Bremsen ----------
create or replace function public.trg_rate_limit_misc() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if tg_table_name = 'likes' then
    select count(*) into n from public.likes where user_id = new.user_id and created_at > now() - interval '1 minute';
    if n >= 60 then raise exception 'Zu viele Likes – bitte kurz warten.'; end if;
  elsif tg_table_name = 'follows' then
    select count(*) into n from public.follows where follower_id = new.follower_id and created_at > now() - interval '1 minute';
    if n >= 30 then raise exception 'Zu viele Aktionen – bitte kurz warten.'; end if;
  elsif tg_table_name = 'bookmarks' then
    select count(*) into n from public.bookmarks where user_id = new.user_id and created_at > now() - interval '1 minute';
    if n >= 60 then raise exception 'Zu viele Aktionen – bitte kurz warten.'; end if;
  elsif tg_table_name = 'reports' then
    select count(*) into n from public.reports where reporter_id = new.reporter_id and created_at > now() - interval '10 minutes';
    if n >= 20 then raise exception 'Zu viele Meldungen in kurzer Zeit – bitte später weitermachen.'; end if;
  end if;
  return new;
end $$;
drop trigger if exists likes_rate_limit on public.likes;
create trigger likes_rate_limit before insert on public.likes for each row execute function public.trg_rate_limit_misc();
drop trigger if exists follows_rate_limit on public.follows;
create trigger follows_rate_limit before insert on public.follows for each row execute function public.trg_rate_limit_misc();
drop trigger if exists bookmarks_rate_limit on public.bookmarks;
create trigger bookmarks_rate_limit before insert on public.bookmarks for each row execute function public.trg_rate_limit_misc();
drop trigger if exists reports_rate_limit on public.reports;
create trigger reports_rate_limit before insert on public.reports for each row execute function public.trg_rate_limit_misc();

-- ---------- Bild-Uploads: Obergrenze je Person ----------
-- (Zählt mit erhöhten Rechten, weil normale Nutzer fremde Speicherzeilen nicht sehen dürfen.)
create or replace function public.upload_count(p_bucket text) returns int
language sql stable security definer set search_path = public, storage as $$
  select count(*)::int from storage.objects o
   where o.bucket_id = p_bucket and (storage.foldername(o.name))[1] = auth.uid()::text
$$;
drop policy if exists "bilder hochladen" on storage.objects;
create policy "bilder hochladen" on storage.objects for insert to authenticated
  with check (bucket_id = 'post-images' and (storage.foldername(name))[1] = auth.uid()::text and not public.is_banned()
              and public.upload_count('post-images') < 150);
drop policy if exists "avatare hochladen" on storage.objects;
create policy "avatare hochladen" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and not public.is_banned()
              and public.upload_count('avatars') < 20);

-- ---------- Rechte ----------
revoke all on function public.accept_terms(int), public.trg_posts_keep_evidence(), public.trg_rate_limit_misc(),
  public.handle_new_user(), public.upload_count(text) from public, anon, authenticated;
grant execute on function public.accept_terms(int), public.upload_count(text) to authenticated;
revoke all on function public.reset_password_with_code(text, text, text), public.code_info(text), public.admin_reset_password(uuid, text) from public;
grant execute on function public.reset_password_with_code(text, text, text), public.code_info(text) to anon, authenticated;
grant execute on function public.admin_reset_password(uuid, text) to authenticated;


-- =====================================================================
--  SCHULSTAAT – Version 10: Steuerung durch die Verwaltung
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql bis supabase_v9.sql wurden schon ausgeführt
--  (oder die Gesamtdatei supabase_komplett.sql, die alles enthält).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu:
--   * Limits: wie viele Nachrichten und Beiträge jede Person in welcher Zeit schicken darf
--   * Beiträge und Antworten können RNG-Taler kosten (ein- und ausschaltbar, Preis einstellbar)
--   * Jede Belohnung (Willkommen, Tagesbonus, Beitrag, Antwort, Likes, Abstimmen) einzeln ein-/ausschaltbar
--   * Dynamischer Anzeigenpreis nach Angebot und Nachfrage
--   * Automatische Strafstufen bei auffälligen Inhalten (Verwarnung, Auszeit, Sperre), von der Verwaltung
--     einstellbar; jede Änderung wird allen beim nächsten Anmelden angezeigt
--   * Verwaltung: alle Anzeigen auf einen Blick, einzeln oder alle beenden
-- =====================================================================

-- ---------- Einstellungen ----------
alter table public.site_settings add column if not exists limits jsonb not null default '{}'::jsonb;
alter table public.site_settings add column if not exists sanction_cfg jsonb not null default '{}'::jsonb;

-- Zustand je Person (nur über Funktionen erreichbar, nicht für andere sichtbar)
create table if not exists public.user_state (
  user_id        uuid primary key references public.profiles(id) on delete cascade,
  strikes        int  not null default 0 check (strikes >= 0),
  sanction_seen  int  not null default 0,
  updated_at     timestamptz not null default now()
);
alter table public.user_state enable row level security;
revoke all on public.user_state from anon, authenticated;

alter table public.warnings add column if not exists kind  text not null default 'timeout';
alter table public.warnings add column if not exists stage int;
alter table public.warnings add column if not exists auto  boolean not null default false;

-- ---------- Limits für Nachrichten und Beiträge ----------
create or replace function public.limits_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('chat_max', 30, 'chat_secs', 60, 'post_max', 10, 'post_secs', 60)
         || coalesce((select limits from public.site_settings where id = 1), '{}'::jsonb)
$$;

create or replace function public.get_limits() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.is_admin() then public.limits_cfg() else null end
$$;

create or replace function public.set_limits(p_cfg jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare k text; v jsonb; clean jsonb := '{}'::jsonb; lo int; hi int;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  for k, v in select * from jsonb_each(coalesce(p_cfg, '{}'::jsonb)) loop
    if k not in ('chat_max', 'chat_secs', 'post_max', 'post_secs') then continue; end if;
    if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> floor((v #>> '{}')::numeric) then raise exception 'Ungültiger Wert für %', k; end if;
    lo := case k when 'chat_max' then 1 when 'post_max' then 1 else 10 end;
    hi := case k when 'chat_max' then 500 when 'post_max' then 200 else 3600 end;
    if (v #>> '{}')::numeric < lo or (v #>> '{}')::numeric > hi then raise exception 'Ungültiger Wert für % (erlaubt: % bis %)', k, lo, hi; end if;
    clean := clean || jsonb_build_object(k, (v #>> '{}')::int);
  end loop;
  update public.site_settings set limits = limits || clean, updated_at = now() where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, details) values (auth.uid(), 'admin_limits', 'site', clean);
end $$;

create or replace function public.rate_limit_posts() returns trigger
language plpgsql security definer set search_path = public as $$
declare l jsonb := public.limits_cfg();
begin
  if (select count(*) from public.posts
       where author_id = new.author_id and created_at > now() - make_interval(secs => (l->>'post_secs')::int)) >= (l->>'post_max')::int then
    raise exception 'Zu viele Beiträge – bitte kurz warten (erlaubt: % in % Sekunden).', l->>'post_max', l->>'post_secs';
  end if;
  return new;
end $$;

create or replace function public.rate_limit_messages() returns trigger
language plpgsql security definer set search_path = public as $$
declare l jsonb := public.limits_cfg();
begin
  if (select count(*) from public.messages
       where sender_id = new.sender_id and created_at > now() - make_interval(secs => (l->>'chat_secs')::int)) >= (l->>'chat_max')::int then
    raise exception 'Zu viele Nachrichten – bitte kurz warten (erlaubt: % in % Sekunden).', l->>'chat_max', l->>'chat_secs';
  end if;
  return new;
end $$;

-- ---------- RNG-Taler: Einstellungen erweitern ----------
create or replace function public.coin_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'enabled', true, 'welcome', 10, 'daily_bonus', 5,
    'post', 3, 'post_cap', 15, 'reply', 1, 'reply_cap', 10,
    'like_given', 1, 'like_given_cap', 10, 'like_received', 1, 'like_received_cap', 20,
    'vote', 2, 'vote_cap', 6, 'min_len', 15,
    'price_1', 10, 'price_2', 25, 'max_hours', 24, 'slots', 5, 'per_user', 2,
    'on_welcome', true, 'on_daily_bonus', true, 'on_post', true, 'on_reply', true,
    'on_like_given', true, 'on_like_received', true, 'on_vote', true,
    'post_cost_on', false, 'post_cost', 2, 'reply_cost_on', false, 'reply_cost', 1,
    'dyn_on', true, 'dyn_min', 0, 'dyn_max', 100
  ) || coalesce((select coin_cfg from public.site_settings where id = 1), '{}'::jsonb)
$$;

create or replace function public.set_coin_cfg(p_cfg jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare k text; v jsonb; clean jsonb := '{}'::jsonb;
  ints  text[] := array['welcome','daily_bonus','post','post_cap','reply','reply_cap','like_given','like_given_cap','like_received','like_received_cap','vote','vote_cap','min_len','price_1','price_2','max_hours','slots','per_user','post_cost','reply_cost','dyn_min','dyn_max'];
  bools text[] := array['enabled','on_welcome','on_daily_bonus','on_post','on_reply','on_like_given','on_like_received','on_vote','post_cost_on','reply_cost_on','dyn_on'];
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  for k, v in select * from jsonb_each(coalesce(p_cfg, '{}'::jsonb)) loop
    if k = any(bools) then
      if jsonb_typeof(v) <> 'boolean' then raise exception 'Ungültiger Wert'; end if;
      clean := clean || jsonb_build_object(k, v);
    elsif k = any(ints) then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> floor((v #>> '{}')::numeric) or (v #>> '{}')::numeric < 0 or (v #>> '{}')::numeric > 1000 then
        raise exception 'Ungültiger Wert für %', k;
      end if;
      clean := clean || jsonb_build_object(k, (v #>> '{}')::int);
    end if;
  end loop;
  if (clean ? 'max_hours' and (clean->>'max_hours')::int not between 1 and 168) or (clean ? 'slots' and (clean->>'slots')::int not between 1 and 20)
     or (clean ? 'per_user' and (clean->>'per_user')::int not between 1 and 5) then
    raise exception 'Ungültige Grenzen (Stunden 1-168, Plätze 1-20, Anzeigen je Person 1-5).';
  end if;
  if (clean ? 'dyn_min' and (clean->>'dyn_min')::int > 90) or (clean ? 'dyn_max' and (clean->>'dyn_max')::int > 500) then
    raise exception 'Ungültige Preisschwankung (Rabatt höchstens 90 Prozent, Aufschlag höchstens 500 Prozent).';
  end if;
  update public.site_settings set coin_cfg = coin_cfg || clean, updated_at = now() where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, details) values (auth.uid(), 'admin_coin_cfg', 'site', clean);
end $$;

-- Belohnungen einzeln abschaltbar
create or replace function public.award(p_user uuid, p_kind text, p_ref text, p_amount int, p_cap int, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); got int; tog text;
begin
  if p_user is null or coalesce(p_amount, 0) <= 0 or not (c->>'enabled')::boolean then return 0; end if;
  tog := 'on_' || case p_kind when 'bonus' then 'daily_bonus' else p_kind end;
  if c ? tog and not (c->>tog)::boolean then return 0; end if;
  if p_cap > 0 and (select coalesce(sum(amount), 0) from public.wallet_ledger
                     where user_id = p_user and kind = p_kind and created_at >= public.coin_today()) + p_amount > p_cap then
    return 0;
  end if;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (p_user, p_kind, coalesce(p_ref, ''), p_amount, p_note)
  on conflict (user_id, kind, ref) do nothing;
  get diagnostics got = row_count;
  if got = 0 then return 0; end if;
  insert into public.wallets (user_id, balance, earned) values (p_user, p_amount, p_amount)
  on conflict (user_id) do update set balance = public.wallets.balance + p_amount, earned = public.wallets.earned + p_amount;
  return p_amount;
end $$;

-- ---------- Beiträge und Antworten kosten RNG-Taler (wenn eingeschaltet) ----------
create or replace function public.trg_posts_cost() returns trigger
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); cost int := 0; bal int;
begin
  if not (c->>'enabled')::boolean then return new; end if;
  if new.parent_id is null then
    if (c->>'post_cost_on')::boolean then cost := (c->>'post_cost')::int; end if;
  else
    if (c->>'reply_cost_on')::boolean then cost := (c->>'reply_cost')::int; end if;
  end if;
  if cost <= 0 or exists (select 1 from public.profiles where id = new.author_id and is_admin) then return new; end if;
  insert into public.wallets (user_id) values (new.author_id) on conflict (user_id) do nothing;
  select balance into bal from public.wallets where user_id = new.author_id for update;
  if coalesce(bal, 0) < cost then
    raise exception 'Dir fehlen % RNG-Taler: % kostet %, dein Guthaben ist %.', cost - coalesce(bal, 0),
      case when new.parent_id is null then 'Ein Beitrag' else 'Eine Antwort' end, cost, coalesce(bal, 0);
  end if;
  update public.wallets set balance = balance - cost, spent = spent + cost where user_id = new.author_id;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note)
  values (new.author_id, case when new.parent_id is null then 'post_cost' else 'reply_cost' end, new.id::text, -cost,
          case when new.parent_id is null then 'Beitrag veröffentlicht' else 'Antwort geschrieben' end);
  return new;
end $$;
drop trigger if exists posts_cost on public.posts;
create trigger posts_cost before insert on public.posts for each row execute function public.trg_posts_cost();

-- ---------- Dynamischer Anzeigenpreis (Angebot und Nachfrage) ----------
-- Faktor = 0,6 * Auslastung der Plätze + 0,4 * Käufe der letzten 6 Stunden (im Verhältnis zu 2 * Plätze).
-- Preis = Grundpreis * ((1 - Rabatt) + (Rabatt + Aufschlag) * Faktor). Ohne Nachfrage gilt der Rabatt, bei voller Nachfrage der Aufschlag.
create or replace function public.boost_prices() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); slots int := greatest((c->>'slots')::int, 1); act int; rec int; f numeric; mult numeric := 1; lvl text;
begin
  select count(*) into act from public.boosts where not cancelled and ends_at > now();
  select count(*) into rec from public.boosts where created_at > now() - interval '6 hours';
  f := 0.6 * least(act::numeric / slots, 1) + 0.4 * least(rec::numeric / (2 * slots), 1);
  if (c->>'dyn_on')::boolean then
    mult := (1 - (c->>'dyn_min')::numeric / 100) + (((c->>'dyn_min')::numeric + (c->>'dyn_max')::numeric) / 100) * f;
  end if;
  lvl := case when not (c->>'dyn_on')::boolean then 'normal' when mult < 0.97 then 'niedrig' when mult > 1.15 then 'hoch' else 'normal' end;
  return jsonb_build_object(
    'price_1', greatest(1, round((c->>'price_1')::numeric * mult)::int),
    'price_2', greatest(1, round((c->>'price_2')::numeric * mult)::int),
    'mult', round(mult, 2), 'demand', lvl, 'active', act, 'recent', rec, 'slots', slots);
end $$;

create or replace function public.buy_boost(p_post bigint, p_hours int, p_level int) returns bigint
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c jsonb := public.coin_cfg(); po public.posts%rowtype; cost int; bid bigint; nxt timestamptz; bal int; tzn text; pr jsonb;
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (c->>'enabled')::boolean then raise exception 'Die RNG-Taler sind gerade ausgeschaltet.'; end if;
  perform pg_advisory_xact_lock(7003);
  select * into po from public.posts where id = p_post;
  if not found or po.author_id <> uid or po.parent_id is not null then raise exception 'Nur eigene Beiträge (keine Antworten) können beworben werden.'; end if;
  if p_level not in (1, 2) then raise exception 'Ungültige Art der Anzeige'; end if;
  if p_hours is null or p_hours < 1 or p_hours > (c->>'max_hours')::int then raise exception 'Die Dauer muss zwischen 1 und % Stunden liegen.', (c->>'max_hours')::int; end if;
  if exists (select 1 from public.boosts where post_id = p_post and not cancelled and ends_at > now()) then raise exception 'Dieser Beitrag wird schon beworben.'; end if;
  if (select count(*) from public.boosts where owner_id = uid and not cancelled and ends_at > now()) >= (c->>'per_user')::int then
    raise exception 'Du kannst höchstens % Anzeigen gleichzeitig laufen lassen.', (c->>'per_user')::int;
  end if;
  if exists (select 1 from public.flags f where f.source = 'post' and f.source_id = p_post and f.status = 'offen' and f.severity in ('mittel', 'hoch')) then
    raise exception 'Dieser Beitrag wird gerade von der Verwaltung geprüft und kann nicht beworben werden.';
  end if;
  if (select count(*) from public.boosts where not cancelled and ends_at > now()) >= (c->>'slots')::int then
    select min(ends_at) into nxt from public.boosts where not cancelled and ends_at > now();
    select tz into tzn from public.site_settings where id = 1;
    raise exception 'Alle % Anzeigenplätze sind belegt. Der nächste Platz wird um % Uhr frei.', (c->>'slots')::int, to_char(nxt at time zone tzn, 'HH24:MI');
  end if;
  pr := public.boost_prices();
  cost := p_hours * (case p_level when 1 then (pr->>'price_1')::int else (pr->>'price_2')::int end);
  select balance into bal from public.wallets where user_id = uid for update;
  if coalesce(bal, 0) < cost then raise exception 'Dir fehlen % RNG-Taler (Preis: %, Guthaben: %).', cost - coalesce(bal, 0), cost, coalesce(bal, 0); end if;
  update public.wallets set balance = balance - cost, spent = spent + cost where user_id = uid;
  insert into public.boosts (post_id, owner_id, level, ends_at, cost) values (p_post, uid, p_level, now() + make_interval(hours => p_hours), cost) returning id into bid;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (uid, 'boost', bid::text, -cost, 'Anzeige für ' || p_hours || ' Std.');
  insert into public.audit_log (actor_id, action, subject_type, subject_id, content, details)
  values (uid, 'boost_buy', 'post', p_post, left(po.content, 200), jsonb_build_object('hours', p_hours, 'level', p_level, 'cost', cost, 'mult', pr->'mult'));
  return bid;
end $$;

create or replace function public.wallet_state() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); w public.wallets%rowtype; d date;
begin
  if uid is null then return null; end if;
  select * into w from public.wallets where user_id = uid;
  select (now() at time zone s.tz)::date into d from public.site_settings s where s.id = 1;
  return jsonb_build_object(
    'cfg', public.coin_cfg(),
    'prices', public.boost_prices(),
    'balance', coalesce(w.balance, 0), 'earned', coalesce(w.earned, 0), 'spent', coalesce(w.spent, 0),
    'bonus_ready', (w.user_id is null or w.bonus_day is distinct from d) and (public.coin_cfg()->>'on_daily_bonus')::boolean,
    'today', coalesce((select jsonb_object_agg(kind, s) from (
        select kind, sum(amount)::int as s from public.wallet_ledger
         where user_id = uid and amount > 0 and created_at >= public.coin_today() group by kind) x), '{}'::jsonb),
    'ledger', coalesce((select jsonb_agg(to_jsonb(l)) from (
        select id, kind, amount, note, created_at from public.wallet_ledger where user_id = uid order by id desc limit 10) l), '[]'::jsonb),
    'ledger_total', (select count(*) from public.wallet_ledger where user_id = uid));
end $$;

-- Verlauf seitenweise nachladen (ältere Einträge)
create or replace function public.my_ledger(p_before bigint default null, p_limit int default 20)
returns table(id bigint, kind text, amount int, note text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select l.id, l.kind, l.amount, l.note, l.created_at from public.wallet_ledger l
   where auth.uid() is not null and l.user_id = auth.uid() and (p_before is null or l.id < p_before)
   order by l.id desc limit least(greatest(coalesce(p_limit, 20), 1), 50)
$$;

-- ---------- Verwaltung: alle Anzeigen ----------
create or replace function public.admin_boost_list(p_scope text default 'active')
returns table(id bigint, post_id bigint, owner_id uuid, username text, display_name text, content text, level int,
              starts_at timestamptz, ends_at timestamptz, cost int, cancelled boolean, active boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.post_id, b.owner_id, pr.username, pr.display_name, left(p.content, 160), b.level, b.starts_at, b.ends_at, b.cost, b.cancelled,
         (not b.cancelled and b.ends_at > now())
    from public.boosts b join public.posts p on p.id = b.post_id join public.profiles pr on pr.id = b.owner_id
   where public.is_admin() and (p_scope = 'all' or (not b.cancelled and b.ends_at > now()))
   order by (not b.cancelled and b.ends_at > now()) desc, b.ends_at desc limit 200
$$;

create or replace function public.admin_cancel_all_boosts(p_refund boolean) returns int
language plpgsql security definer set search_path = public as $$
declare b public.boosts%rowtype; n int := 0;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  for b in select * from public.boosts where not cancelled and ends_at > now() for update loop
    update public.boosts set cancelled = true where id = b.id;
    if coalesce(p_refund, false) and b.cost > 0 then
      insert into public.wallets (user_id) values (b.owner_id) on conflict (user_id) do nothing;
      update public.wallets set balance = balance + b.cost, spent = greatest(spent - b.cost, 0) where user_id = b.owner_id;
      insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (b.owner_id, 'refund', b.id::text, b.cost, 'Anzeige beendet, RNG-Taler zurück');
    end if;
    n := n + 1;
  end loop;
  insert into public.audit_log (actor_id, action, subject_type, details)
  values (auth.uid(), 'admin_boost_cancel_all', 'site', jsonb_build_object('count', n, 'refund', coalesce(p_refund, false)));
  return n;
end $$;

-- ---------- Automatische Strafstufen ----------
create or replace function public.sanction_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'enabled', true, 'min_severity', 'mittel', 'ver', 0, 'changed_at', null,
    'skip', jsonb_build_array('Hilferuf'),
    'stages', jsonb_build_array(
      jsonb_build_object('action', 'warnung', 'minutes', 0),
      jsonb_build_object('action', 'timeout', 'minutes', 10),
      jsonb_build_object('action', 'timeout', 'minutes', 60),
      jsonb_build_object('action', 'timeout', 'minutes', 1440),
      jsonb_build_object('action', 'sperre', 'minutes', 0))
  ) || coalesce((select sanction_cfg from public.site_settings where id = 1), '{}'::jsonb)
$$;

create or replace function public.set_sanction_cfg(p_cfg jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare cur jsonb := public.sanction_cfg(); nw jsonb; st jsonb; el jsonb; mins int; sk jsonb := '[]'::jsonb; t text; ver int := (cur->>'ver')::int; before jsonb; after jsonb;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if jsonb_typeof(p_cfg) <> 'object' then raise exception 'Ungültige Einstellung'; end if;
  nw := cur;
  if p_cfg ? 'enabled' then
    if jsonb_typeof(p_cfg->'enabled') <> 'boolean' then raise exception 'Ungültiger Wert'; end if;
    nw := nw || jsonb_build_object('enabled', p_cfg->'enabled');
  end if;
  if p_cfg ? 'min_severity' then
    if (p_cfg->>'min_severity') not in ('niedrig', 'mittel', 'hoch') then raise exception 'Ungültige Schwere'; end if;
    nw := nw || jsonb_build_object('min_severity', p_cfg->'min_severity');
  end if;
  if p_cfg ? 'skip' then
    if jsonb_typeof(p_cfg->'skip') <> 'array' or jsonb_array_length(p_cfg->'skip') > 20 then raise exception 'Ungültige Ausnahmen'; end if;
    for t in select jsonb_array_elements_text(p_cfg->'skip') loop
      if char_length(t) between 1 and 40 and not sk ? t then sk := sk || to_jsonb(t); end if;
    end loop;
    if not sk ? 'Hilferuf' then sk := sk || to_jsonb('Hilferuf'::text); end if;
    nw := nw || jsonb_build_object('skip', sk);
  end if;
  if p_cfg ? 'stages' then
    if jsonb_typeof(p_cfg->'stages') <> 'array' or jsonb_array_length(p_cfg->'stages') not between 1 and 8 then raise exception 'Es braucht 1 bis 8 Stufen.'; end if;
    st := '[]'::jsonb;
    for el in select * from jsonb_array_elements(p_cfg->'stages') loop
      if (el->>'action') not in ('warnung', 'timeout', 'sperre') then raise exception 'Ungültige Maßnahme'; end if;
      mins := coalesce((el->>'minutes')::int, 0);
      if (el->>'action') = 'timeout' and mins not between 1 and 10080 then raise exception 'Eine Auszeit dauert 1 Minute bis 7 Tage.'; end if;
      st := st || jsonb_build_object('action', el->>'action', 'minutes', case when (el->>'action') = 'timeout' then mins else 0 end);
    end loop;
    nw := nw || jsonb_build_object('stages', st);
  end if;
  before := cur - 'ver' - 'changed_at';
  after := nw - 'ver' - 'changed_at';
  if before is distinct from after then
    ver := ver + 1;
    nw := nw || jsonb_build_object('ver', ver, 'changed_at', now());
    update public.site_settings set sanction_cfg = nw, updated_at = now() where id = 1;
    insert into public.audit_log (actor_id, action, subject_type, details) values (auth.uid(), 'admin_sanction_cfg', 'site', after);
  end if;
  return ver;
end $$;

-- Was die Schüler beim Anmelden sehen: nur wenn es seit ihrem letzten Blick eine Änderung gab
create or replace function public.sanction_notice() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := public.sanction_cfg(); seen int;
begin
  if auth.uid() is null then return null; end if;
  select sanction_seen into seen from public.user_state where user_id = auth.uid();
  if coalesce(seen, 0) >= (c->>'ver')::int or (c->>'ver')::int = 0 then return null; end if;
  return c - 'changed_at' || jsonb_build_object('changed_at', c->'changed_at');
end $$;

create or replace function public.ack_sanction() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Nicht erlaubt'; end if;
  insert into public.user_state (user_id, sanction_seen) values (auth.uid(), (public.sanction_cfg()->>'ver')::int)
  on conflict (user_id) do update set sanction_seen = excluded.sanction_seen, updated_at = now();
end $$;

create or replace function public.get_sanction_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.is_admin() then public.sanction_cfg() else null end
$$;

-- Nach jeder Markierung durch den Filter: Verstöße zählen und die passende Stufe anwenden
create or replace function public.trg_flags_sanction() returns trigger
language plpgsql security definer set search_path = public as $$
declare cfg jsonb := public.sanction_cfg(); stages jsonb; u public.profiles%rowtype; n int; total int; st jsonb; act text; mins int;
        rank_new int; rank_min int; until_ts timestamptz; reason text;
begin
  if not (cfg->>'enabled')::boolean then return null; end if;
  select * into u from public.profiles where id = new.user_id;
  if not found or u.is_admin or u.role = 'lehrkraft' then return null; end if;
  if new.category = 'Hilferuf' or (cfg->'skip') ? new.category then return null; end if;
  rank_new := case new.severity when 'hoch' then 3 when 'mittel' then 2 else 1 end;
  rank_min := case cfg->>'min_severity' when 'hoch' then 3 when 'mittel' then 2 else 1 end;
  if rank_new < rank_min then return null; end if;
  insert into public.user_state (user_id, strikes) values (new.user_id, 1)
  on conflict (user_id) do update set strikes = public.user_state.strikes + 1, updated_at = now()
  returning strikes into n;
  stages := cfg->'stages'; total := jsonb_array_length(stages);
  st := stages -> (least(n, total) - 1);
  act := st->>'action'; mins := coalesce((st->>'minutes')::int, 0);
  reason := 'Automatisch, Stufe ' || least(n, total) || ' von ' || total || ' (' || new.category || ')';
  if act = 'warnung' then
    insert into public.warnings (user_id, until, reason, kind, stage, auto) values (new.user_id, now(), reason, 'warnung', least(n, total), true);
  elsif act = 'timeout' then
    until_ts := now() + make_interval(mins => mins);
    update public.profiles set timeout_until = until_ts where id = new.user_id;
    insert into public.warnings (user_id, until, reason, kind, stage, auto) values (new.user_id, until_ts, reason, 'timeout', least(n, total), true);
  else
    update public.profiles set banned = true where id = new.user_id;
    insert into public.warnings (user_id, until, reason, kind, stage, auto) values (new.user_id, now(), reason, 'sperre', least(n, total), true);
  end if;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (null, 'admin_auto_sanction', new.source, new.source_id, new.user_id, left(new.content, 200),
          jsonb_build_object('stage', least(n, total), 'of', total, 'strikes', n, 'action', act, 'minutes', mins, 'category', new.category, 'severity', new.severity));
  return null;
end $$;
drop trigger if exists flags_sanction on public.flags;
create trigger flags_sanction after insert on public.flags for each row execute function public.trg_flags_sanction();

create or replace function public.admin_strikes(target uuid) returns int
language sql stable security definer set search_path = public as $$
  select case when public.is_admin() then coalesce((select strikes from public.user_state where user_id = target), 0) else null end
$$;

create or replace function public.admin_set_strikes(target uuid, p_n int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if p_n is null or p_n < 0 or p_n > 50 then raise exception 'Ungültige Zahl (0 bis 50)'; end if;
  if not exists (select 1 from public.profiles where id = target) then raise exception 'Nutzer nicht gefunden'; end if;
  insert into public.user_state (user_id, strikes) values (target, p_n)
  on conflict (user_id) do update set strikes = excluded.strikes, updated_at = now();
  insert into public.audit_log (actor_id, action, subject_type, target_user_id, details)
  values (auth.uid(), 'admin_strikes', 'user', target, jsonb_build_object('strikes', p_n));
end $$;

-- ---------- Rechte ----------
revoke all on function
  public.limits_cfg(), public.get_limits(), public.set_limits(jsonb), public.trg_posts_cost(), public.boost_prices(),
  public.my_ledger(bigint, int), public.admin_boost_list(text), public.admin_cancel_all_boosts(boolean),
  public.sanction_cfg(), public.set_sanction_cfg(jsonb), public.sanction_notice(), public.ack_sanction(), public.get_sanction_cfg(),
  public.trg_flags_sanction(), public.admin_strikes(uuid), public.admin_set_strikes(uuid, int),
  public.rate_limit_posts(), public.rate_limit_messages(), public.award(uuid, text, text, int, int, text), public.coin_cfg(),
  public.set_coin_cfg(jsonb), public.buy_boost(bigint, int, int), public.wallet_state()
  from public, anon, authenticated;
grant execute on function
  public.get_limits(), public.set_limits(jsonb), public.boost_prices(), public.my_ledger(bigint, int),
  public.admin_boost_list(text), public.admin_cancel_all_boosts(boolean),
  public.set_sanction_cfg(jsonb), public.sanction_notice(), public.ack_sanction(), public.get_sanction_cfg(),
  public.admin_strikes(uuid), public.admin_set_strikes(uuid, int),
  public.set_coin_cfg(jsonb), public.buy_boost(bigint, int, int), public.wallet_state()
  to authenticated;


-- =====================================================================
--  SCHULSTAAT – Version 11: Anzeigen-Markt
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql bis supabase_v10.sql wurden schon ausgeführt
--  (oder die Gesamtdatei supabase_komplett.sql, die alles enthält).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu:
--   * Anzeigenplätze übernehmen: Sind alle Plätze belegt, kann man einer laufenden Anzeige den Platz
--     "wegkaufen", indem man ihrer Besitzerin oder ihrem Besitzer einen Teil (Standard 50 Prozent) der
--     bezahlten Kosten als Entschädigung zahlt. Die verdrängte Anzeige endet, die Entschädigung wird gutgeschrieben.
--   * Der Ansturm wird gemerkt: Versuchen viele Personen, eine Anzeige zu schalten, obwohl alles belegt ist,
--     werden Anzeigen teurer und die längste wählbare Dauer wird kürzer.
--   * Serverzeit für die Anzeige von "vor x Minuten" (Uhren von Geräten gehen oft falsch).
-- =====================================================================

-- ---------- Serverzeit ----------
create or replace function public.server_time() returns timestamptz
language sql stable as $$ select now() $$;

-- ---------- Interesse an Anzeigen (je Person nur einmal gezählt) ----------
create table if not exists public.boost_interest (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  at      timestamptz not null default now()
);
alter table public.boost_interest enable row level security;
revoke all on public.boost_interest from anon, authenticated;

-- ---------- Einstellungen ----------
create or replace function public.coin_cfg() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'enabled', true, 'welcome', 10, 'daily_bonus', 5,
    'post', 3, 'post_cap', 15, 'reply', 1, 'reply_cap', 10,
    'like_given', 1, 'like_given_cap', 10, 'like_received', 1, 'like_received_cap', 20,
    'vote', 2, 'vote_cap', 6, 'min_len', 15,
    'price_1', 10, 'price_2', 25, 'max_hours', 24, 'slots', 5, 'per_user', 2,
    'on_welcome', true, 'on_daily_bonus', true, 'on_post', true, 'on_reply', true,
    'on_like_given', true, 'on_like_received', true, 'on_vote', true,
    'post_cost_on', false, 'post_cost', 2, 'reply_cost_on', false, 'reply_cost', 1,
    'dyn_on', true, 'dyn_min', 0, 'dyn_max', 100,
    'takeover_on', true, 'takeover_pct', 50, 'takeover_min', 30,
    'press_on', true, 'press_max', 100, 'press_thr', 50, 'press_hours', 6
  ) || coalesce((select coin_cfg from public.site_settings where id = 1), '{}'::jsonb)
$$;

create or replace function public.set_coin_cfg(p_cfg jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare k text; v jsonb; clean jsonb := '{}'::jsonb;
  ints  text[] := array['welcome','daily_bonus','post','post_cap','reply','reply_cap','like_given','like_given_cap','like_received','like_received_cap','vote','vote_cap','min_len','price_1','price_2','max_hours','slots','per_user','post_cost','reply_cost','dyn_min','dyn_max','takeover_pct','takeover_min','press_max','press_thr','press_hours'];
  bools text[] := array['enabled','on_welcome','on_daily_bonus','on_post','on_reply','on_like_given','on_like_received','on_vote','post_cost_on','reply_cost_on','dyn_on','takeover_on','press_on'];
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  for k, v in select * from jsonb_each(coalesce(p_cfg, '{}'::jsonb)) loop
    if k = any(bools) then
      if jsonb_typeof(v) <> 'boolean' then raise exception 'Ungültiger Wert'; end if;
      clean := clean || jsonb_build_object(k, v);
    elsif k = any(ints) then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> floor((v #>> '{}')::numeric) or (v #>> '{}')::numeric < 0 or (v #>> '{}')::numeric > 1440 then
        raise exception 'Ungültiger Wert für %', k;
      end if;
      clean := clean || jsonb_build_object(k, (v #>> '{}')::int);
    end if;
  end loop;
  if (clean ? 'max_hours' and (clean->>'max_hours')::int not between 1 and 168) or (clean ? 'slots' and (clean->>'slots')::int not between 1 and 20)
     or (clean ? 'per_user' and (clean->>'per_user')::int not between 1 and 5) then
    raise exception 'Ungültige Grenzen (Stunden 1-168, Plätze 1-20, Anzeigen je Person 1-5).';
  end if;
  if (clean ? 'dyn_min' and (clean->>'dyn_min')::int > 90) or (clean ? 'dyn_max' and (clean->>'dyn_max')::int > 500) or (clean ? 'press_max' and (clean->>'press_max')::int > 500) then
    raise exception 'Ungültige Preisschwankung (Rabatt höchstens 90 Prozent, Aufschlag höchstens 500 Prozent).';
  end if;
  if (clean ? 'takeover_pct' and (clean->>'takeover_pct')::int not between 1 and 100) or (clean ? 'press_thr' and (clean->>'press_thr')::int not between 1 and 100)
     or (clean ? 'press_hours' and (clean->>'press_hours')::int not between 1 and 168) then
    raise exception 'Ungültige Grenzen (Entschädigung und Schwelle 1-100 Prozent, Dauer bei Ansturm 1-168 Stunden).';
  end if;
  update public.site_settings set coin_cfg = coin_cfg || clean, updated_at = now() where id = 1;
  insert into public.audit_log (actor_id, action, subject_type, details) values (auth.uid(), 'admin_coin_cfg', 'site', clean);
end $$;

-- ---------- Preis und Dauer nach Angebot, Nachfrage und Ansturm ----------
-- Ansturm = Zahl der Personen in den letzten 6 Stunden, die eine Anzeige wollten, als alles belegt war
--           (im Verhältnis zu 3 * Plätze, höchstens 1).
create or replace function public.boost_prices() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := public.coin_cfg(); slots int := greatest((c->>'slots')::int, 1); act int; rec int; intr int; f numeric; mult numeric := 1; press numeric := 0; lvl text; mh int := (c->>'max_hours')::int;
begin
  select count(*) into act from public.boosts where not cancelled and ends_at > now();
  select count(*) into rec from public.boosts where created_at > now() - interval '6 hours';
  select count(*) into intr from public.boost_interest where at > now() - interval '6 hours';
  f := 0.6 * least(act::numeric / slots, 1) + 0.4 * least(rec::numeric / (2 * slots), 1);
  if (c->>'dyn_on')::boolean then
    mult := (1 - (c->>'dyn_min')::numeric / 100) + (((c->>'dyn_min')::numeric + (c->>'dyn_max')::numeric) / 100) * f;
  end if;
  if (c->>'press_on')::boolean then
    press := least(intr::numeric / (3 * slots), 1);
    mult := mult + ((c->>'press_max')::numeric / 100) * press;
    if press * 100 >= (c->>'press_thr')::numeric then mh := least(mh, (c->>'press_hours')::int); end if;
  end if;
  lvl := case when mult < 0.97 then 'niedrig' when mult > 1.15 then 'hoch' else 'normal' end;
  return jsonb_build_object(
    'price_1', greatest(1, round((c->>'price_1')::numeric * mult)::int),
    'price_2', greatest(1, round((c->>'price_2')::numeric * mult)::int),
    'mult', round(mult, 2), 'demand', lvl, 'active', act, 'recent', rec, 'slots', slots,
    'interest', intr, 'pressure', round(press, 2), 'max_hours', mh, 'full', act >= slots);
end $$;

-- Wer sich nur umsieht und alles ist belegt, erhöht den Ansturm (einmal je Person)
create or replace function public.note_boost_interest() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_banned() then return; end if;
  if (select count(*) from public.boosts where not cancelled and ends_at > now()) < (public.coin_cfg()->>'slots')::int then return; end if;
  insert into public.boost_interest (user_id) values (auth.uid())
  on conflict (user_id) do update set at = now();
end $$;

-- Laufende Anzeigen mit dem Preis für eine Übernahme
create or replace function public.boost_market()
returns table(id bigint, post_id bigint, owner_id uuid, username text, display_name text, content text, level int,
              cost int, comp int, starts_at timestamptz, ends_at timestamptz, protected_until timestamptz, can_take boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.post_id, b.owner_id, pr.username, pr.display_name, left(p.content, 140), b.level, b.cost,
         ceil(b.cost * (public.coin_cfg()->>'takeover_pct')::numeric / 100.0)::int, b.starts_at, b.ends_at,
         b.starts_at + make_interval(mins => (public.coin_cfg()->>'takeover_min')::int),
         ((public.coin_cfg()->>'takeover_on')::boolean and b.owner_id <> auth.uid()
          and b.starts_at + make_interval(mins => (public.coin_cfg()->>'takeover_min')::int) <= now())
    from public.boosts b join public.posts p on p.id = b.post_id join public.profiles pr on pr.id = b.owner_id
   where auth.uid() is not null and not b.cancelled and b.ends_at > now() order by b.ends_at
$$;

-- Benachrichtigungen: neuer Typ "boost" (Anzeige übernommen)
alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check check (type in ('follow', 'mention', 'share', 'boost'));

-- ---------- Kaufen, auf Wunsch mit Übernahme ----------
drop function if exists public.buy_boost(bigint, int, int);
create or replace function public.buy_boost(p_post bigint, p_hours int, p_level int, p_takeover bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); c jsonb := public.coin_cfg(); po public.posts%rowtype; cost int; own int; comp int := 0; bid bigint; bal int; pr jsonb; vb public.boosts%rowtype; is_full boolean;
begin
  if uid is null or public.is_banned() then raise exception 'Nicht erlaubt'; end if;
  if not (c->>'enabled')::boolean then raise exception 'Die RNG-Taler sind gerade ausgeschaltet.'; end if;
  perform pg_advisory_xact_lock(7003);
  select * into po from public.posts where id = p_post;
  if not found or po.author_id <> uid or po.parent_id is not null then raise exception 'Nur eigene Beiträge (keine Antworten) können beworben werden.'; end if;
  if p_level not in (1, 2) then raise exception 'Ungültige Art der Anzeige'; end if;
  pr := public.boost_prices();
  if p_hours is null or p_hours < 1 or p_hours > (pr->>'max_hours')::int then
    raise exception 'Die Dauer muss zwischen 1 und % Stunden liegen.', (pr->>'max_hours')::int;
  end if;
  if exists (select 1 from public.boosts where post_id = p_post and not cancelled and ends_at > now()) then raise exception 'Dieser Beitrag wird schon beworben.'; end if;
  if (select count(*) from public.boosts where owner_id = uid and not cancelled and ends_at > now()) >= (c->>'per_user')::int then
    raise exception 'Du kannst höchstens % Anzeigen gleichzeitig laufen lassen.', (c->>'per_user')::int;
  end if;
  if exists (select 1 from public.flags f where f.source = 'post' and f.source_id = p_post and f.status = 'offen' and f.severity in ('mittel', 'hoch')) then
    raise exception 'Dieser Beitrag wird gerade von der Verwaltung geprüft und kann nicht beworben werden.';
  end if;
  is_full := (select count(*) from public.boosts where not cancelled and ends_at > now()) >= (c->>'slots')::int;
  own := p_hours * (case p_level when 1 then (pr->>'price_1')::int else (pr->>'price_2')::int end);
  if is_full then
    if p_takeover is null then
      raise exception 'Alle % Anzeigenplätze sind belegt.%', (c->>'slots')::int, case when (c->>'takeover_on')::boolean then ' Du kannst einer laufenden Anzeige den Platz abkaufen.' else '' end;
    end if;
    if not (c->>'takeover_on')::boolean then raise exception 'Anzeigen übernehmen ist gerade ausgeschaltet.'; end if;
    select * into vb from public.boosts where id = p_takeover and not cancelled and ends_at > now() for update;
    if not found then raise exception 'Diese Anzeige läuft nicht mehr.'; end if;
    if vb.owner_id = uid then raise exception 'Das ist deine eigene Anzeige.'; end if;
    if vb.starts_at + make_interval(mins => (c->>'takeover_min')::int) > now() then
      raise exception 'Diese Anzeige ist noch geschützt (erst nach % Minuten übernehmbar).', (c->>'takeover_min')::int;
    end if;
    comp := ceil(vb.cost * (c->>'takeover_pct')::numeric / 100.0)::int;
  elsif p_takeover is not null then
    p_takeover := null;
  end if;
  cost := own + comp;
  select balance into bal from public.wallets where user_id = uid for update;
  if coalesce(bal, 0) < cost then raise exception 'Dir fehlen % RNG-Taler (Preis: %, Guthaben: %).', cost - coalesce(bal, 0), cost, coalesce(bal, 0); end if;
  if comp > 0 then
    update public.boosts set cancelled = true where id = vb.id;
    insert into public.wallets (user_id, balance, earned) values (vb.owner_id, comp, comp)
    on conflict (user_id) do update set balance = public.wallets.balance + comp, earned = public.wallets.earned + comp;
    insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (vb.owner_id, 'takeover_in', vb.id::text, comp, 'Entschädigung: Anzeige übernommen');
    insert into public.notifications (user_id, actor_id, type, post_id, note)
    values (vb.owner_id, uid, 'boost', vb.post_id, 'Du hast ' || comp || ' RNG-Taler Entschädigung bekommen.');
  end if;
  update public.wallets set balance = balance - cost, spent = spent + cost where user_id = uid;
  insert into public.boosts (post_id, owner_id, level, ends_at, cost) values (p_post, uid, p_level, now() + make_interval(hours => p_hours), own) returning id into bid;
  insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (uid, 'boost', bid::text, -own, 'Anzeige für ' || p_hours || ' Std.');
  if comp > 0 then
    insert into public.wallet_ledger (user_id, kind, ref, amount, note) values (uid, 'takeover_out', bid::text, -comp, 'Entschädigung für übernommenen Platz');
  end if;
  delete from public.boost_interest where user_id = uid;
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (uid, case when comp > 0 then 'boost_takeover' else 'boost_buy' end, 'post', p_post, case when comp > 0 then vb.owner_id end, left(po.content, 200),
          jsonb_build_object('hours', p_hours, 'level', p_level, 'cost', own, 'comp', comp, 'mult', pr->'mult'));
  return bid;
end $$;

-- ---------- Rechte ----------
revoke all on function public.server_time(), public.boost_prices(), public.note_boost_interest(), public.boost_market(),
  public.buy_boost(bigint, int, int, bigint), public.coin_cfg(), public.set_coin_cfg(jsonb) from public, anon, authenticated;
grant execute on function public.server_time(), public.boost_prices(), public.note_boost_interest(), public.boost_market(),
  public.buy_boost(bigint, int, int, bigint), public.set_coin_cfg(jsonb) to authenticated;


-- =====================================================================
--  SCHULSTAAT – Version 12: Zurücksetzen und Datenschutz
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_schema.sql bis supabase_v11.sql wurden schon ausgeführt
--  (oder die Gesamtdatei supabase_komplett.sql).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu:
--   * Verwaltung → Steuerung: Plattform zurücksetzen (nur Inhalte, oder alles außer den Admin-Konten)
--   * Jede Person kann ihr Konto selbst endgültig löschen (Recht auf Löschung)
--   * Offene Abstimmungen: Das Protokoll speichert nicht mehr, wer was gewählt hat,
--     und bereits gespeicherte Antworten werden aus dem Protokoll entfernt
-- =====================================================================

-- ---------- Plattform zurücksetzen (nur Verwaltung) ----------
-- p_scope: 'inhalte' = alle Inhalte löschen, Konten bleiben
--          'alles'   = zusätzlich alle Konten außer den Admins löschen, Einladungscodes wieder frei
-- p_confirm muss genau 'ZURÜCKSETZEN' lauten (Schutz vor versehentlichem Klick).
create or replace function public.admin_reset_platform(p_scope text, p_confirm text) returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare
  t text; vorhanden text[] := '{}'; n_users int := 0; n_posts int; n_msgs int;
  tabs text[] := array[
    'likes','bookmarks','follows','post_views','poll_votes','poll_voters','poll_ballots','poll_options','polls',
    'boosts','boost_interest','reports','flags','notifications','warnings','messages','posts',
    'wallet_ledger','wallets','blocks','user_state','audit_log','cache_kv','code_attempts','reset_attempts'];
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if p_scope is null or p_scope not in ('inhalte', 'alles') then raise exception 'Ungültige Auswahl'; end if;
  if coalesce(p_confirm, '') <> 'ZURÜCKSETZEN' then raise exception 'Bitte zur Bestätigung ZURÜCKSETZEN eintippen.'; end if;
  perform pg_advisory_xact_lock(7012);
  select count(*) into n_posts from public.posts;
  select count(*) into n_msgs from public.messages;

  -- Gruppen und Ämter: erst die Verweise in den Profilen lösen, dann löschen
  update public.profiles set tag_group_id = null, office_id = null where tag_group_id is not null or office_id is not null;
  delete from public.group_members;
  delete from public.groups;
  delete from public.offices;

  foreach t in array tabs loop
    if to_regclass('public.' || t) is not null then vorhanden := vorhanden || format('public.%I', t); end if;
  end loop;
  execute 'truncate table ' || array_to_string(vorhanden, ', ') || ' restart identity cascade';

  update public.profiles set banned = false, timeout_until = null where banned or timeout_until is not null;
  update public.site_settings set is_frozen = false, frozen_msg = null, frozen_at = null, banner_text = null where id = 1;

  if p_scope = 'alles' then
    delete from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id and p.is_admin);
    get diagnostics n_users = row_count;
    update public.invite_codes set uses = 0;
  end if;

  insert into public.audit_log (actor_id, action, subject_type, details)
  values (auth.uid(), 'admin_reset', 'site', jsonb_build_object('scope', p_scope, 'posts', n_posts, 'messages', n_msgs, 'users_deleted', n_users));
  return jsonb_build_object('scope', p_scope, 'posts', n_posts, 'messages', n_msgs, 'users_deleted', n_users);
end $$;

-- ---------- Eigenes Konto löschen ----------
-- p_username muss der eigene Benutzername sein (Schutz vor versehentlichem Klick).
-- Gelöscht werden das Konto und alles, was daran hängt (Beiträge, Antworten, Likes, Chats,
-- Mitteilungen, Taler, Gruppenmitgliedschaften ...). Im Protokoll werden die Einträge zu eigenen
-- Beiträgen und Stimmen entfernt. Bleiben (zum Schutz anderer, bis zum Projektende):
-- Meldungen anderer Personen und Einträge in der Prüfung der Verwaltung.
create or replace function public.delete_my_account(p_username text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare uid uuid := auth.uid(); p public.profiles%rowtype;
begin
  if uid is null then raise exception 'Nicht erlaubt'; end if;
  select * into p from public.profiles where id = uid;
  if not found then raise exception 'Konto nicht gefunden'; end if;
  if p.is_admin then raise exception 'Admin-Konten löscht man direkt in Supabase (Authentication → Users).'; end if;
  if lower(btrim(coalesce(p_username, ''))) <> p.username then raise exception 'Bitte zur Bestätigung deinen Benutzernamen eintippen.'; end if;
  delete from auth.users where id = uid;
  delete from public.audit_log
   where (actor_id = uid and action in ('post_create', 'reply_create', 'poll_create', 'vote', 'vote_secret', 'post_delete',
                                         'message_delete', 'recovery_set', 'password_reset_self', 'terms_accept', 'boost_buy', 'boost_takeover'))
      or (target_user_id = uid and action = 'post_delete');
  insert into public.audit_log (action, subject_type, content)
  values ('account_deleted', 'user', '@' || p.username);
end $$;

-- ---------- Offene Abstimmungen im Protokoll nicht mehr mit Antwort speichern ----------
create or replace function public.trg_votes_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.audit_log (actor_id, action, subject_type, subject_id, target_user_id, content, details)
  values (new.user_id, 'vote', 'post', new.post_id,
          (select p.author_id from public.posts p where p.id = new.post_id),
          (select p.content from public.posts p where p.id = new.post_id),
          '{}'::jsonb);
  return null;
end $$;
update public.audit_log set details = details - 'option' - 'option_id' where action = 'vote' and (details ? 'option' or details ? 'option_id');

-- ---------- Rechte ----------
revoke all on function public.admin_reset_platform(text, text), public.delete_my_account(text), public.trg_votes_insert()
  from public, anon, authenticated;
grant execute on function public.admin_reset_platform(text, text), public.delete_my_account(text) to authenticated;


-- =====================================================================
--  SCHULSTAAT – Version 13: Verwaltung kann Konten löschen
--  Einmal komplett kopieren und im Supabase "SQL Editor" ausführen (Run).
--  Voraussetzung: supabase_v12.sql wurde schon ausgeführt (oder supabase_komplett.sql).
--  Gefahrlos mehrfach ausführbar.
--
--  Neu: Verwaltung → Nutzer → "Konto löschen" (und in der Akte einer Person).
--  Gelöscht werden das Konto und alles, was daran hängt (wie beim Löschen durch die Person selbst).
--  Admin-Konten und das eigene Konto lassen sich hier nicht löschen (Schutz vor Aussperren).
-- =====================================================================

create or replace function public.admin_delete_user(target uuid, p_username text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare p public.profiles%rowtype;
begin
  if not public.is_admin() then raise exception 'Nicht erlaubt'; end if;
  if target is null or target = auth.uid() then raise exception 'Dein eigenes Konto kannst du hier nicht löschen.'; end if;
  select * into p from public.profiles where id = target;
  if not found then raise exception 'Konto nicht gefunden'; end if;
  if p.is_admin then raise exception 'Admin-Konten werden direkt in Supabase gelöscht (Authentication → Users).'; end if;
  if lower(btrim(coalesce(p_username, ''))) <> p.username then raise exception 'Bitte zur Bestätigung den Benutzernamen der Person eintippen.'; end if;
  delete from auth.users where id = target;
  delete from public.audit_log
   where (actor_id = target and action in ('post_create', 'reply_create', 'poll_create', 'vote', 'vote_secret', 'post_delete',
                                            'message_delete', 'recovery_set', 'password_reset_self', 'terms_accept', 'boost_buy', 'boost_takeover'))
      or (target_user_id = target and action = 'post_delete');
  insert into public.audit_log (actor_id, action, subject_type, content)
  values (auth.uid(), 'admin_user_delete', 'user', '@' || p.username);
end $$;

revoke all on function public.admin_delete_user(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_delete_user(uuid, text) to authenticated;
