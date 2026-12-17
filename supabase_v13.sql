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
