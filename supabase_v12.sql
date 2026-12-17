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
