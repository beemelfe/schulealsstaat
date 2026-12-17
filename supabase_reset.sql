-- =====================================================================
--  SCHULSTAAT – Alles zurücksetzen (z. B. vor einer Vorführung)
--  Im Supabase "SQL Editor" einfügen und auf "Run" klicken.
--
--  TEIL A (immer): löscht alle INHALTE
--    Beiträge, Antworten, Bilder-Verweise, Abstimmungen, Likes, Merkliste, Ansichten,
--    Chats, Mitteilungen, Meldungen, Prüfung, Verwarnungen, Protokoll, RNG-Taler,
--    Anzeigen, Blockaden, Gruppen/Parteien, Ämter, Verstöße.
--    Sperren und Auszeiten werden aufgehoben, Notbremse und Banner ausgeschaltet.
--  BLEIBT ERHALTEN: alle Konten, Einladungscodes, Filterwörter, Einstellungen
--    (Taler-Werte, Limits, Strafstufen, Nachtruhe).
--
--  TEIL B (optional, ganz unten): löscht zusätzlich alle Konten außer den Admins
--    und setzt die Einladungscodes wieder auf 0 benutzte Plätze.
--
--  ACHTUNG: Das lässt sich nicht rückgängig machen.
-- =====================================================================

-- ---------- TEIL A: Inhalte löschen ----------
do $$
declare
  t text;
  tabs text[] := array[
    'likes','bookmarks','follows','post_views','poll_votes','poll_voters','poll_ballots','poll_options','polls',
    'boosts','boost_interest','reports','flags','notifications','warnings','messages','posts',
    'wallet_ledger','wallets','blocks','user_state','audit_log','cache_kv','code_attempts','reset_attempts'];
  vorhanden text[] := '{}';
begin
  -- Gruppen und Ämter: erst die Verweise in den Profilen lösen, dann löschen
  if to_regclass('public.groups') is not null or to_regclass('public.offices') is not null then
    update public.profiles set tag_group_id = null, office_id = null;
  end if;
  if to_regclass('public.group_members') is not null then delete from public.group_members; end if;
  if to_regclass('public.groups') is not null then delete from public.groups; end if;
  if to_regclass('public.offices') is not null then delete from public.offices; end if;

  -- alle übrigen Inhaltstabellen in einem Schritt leeren
  foreach t in array tabs loop
    if to_regclass('public.' || t) is not null then
      vorhanden := vorhanden || format('public.%I', t);
    end if;
  end loop;
  if array_length(vorhanden, 1) > 0 then
    execute 'truncate table ' || array_to_string(vorhanden, ', ') || ' restart identity cascade';
  end if;

  -- Sperren, Auszeiten, Notbremse und Banner zurücksetzen
  update public.profiles set banned = false, timeout_until = null;
  update public.site_settings set is_frozen = false, frozen_msg = null, banner_text = null where id = 1;

  raise notice 'Inhalte gelöscht: % Tabellen geleert.', array_length(vorhanden, 1);
end $$;

-- Kontrolle: sollte überall 0 zeigen
select (select count(*) from public.posts) as beitraege,
       (select count(*) from public.messages) as nachrichten,
       (select count(*) from public.audit_log) as protokoll,
       (select count(*) from public.profiles) as konten_noch_da;


-- ---------- TEIL B (optional): alle Konten außer Admins löschen ----------
-- Zum Ausführen die beiden Zeilen unten markieren (ohne die "--" am Anfang) und Run drücken,
-- oder die "--" vor den beiden Zeilen entfernen.
-- delete from auth.users where id not in (select id from public.profiles where is_admin);
-- update public.invite_codes set uses = 0;
