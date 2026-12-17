# Roth Vegas

Soziale Plattform für das Schulprojekt „Schule als Staat“: Beiträge, Abstimmungen und Wahlen, Chats, Gruppen und Parteien, Ämter, eine eigene Währung (RNG-Taler), Anzeigen und eine Verwaltung mit Moderation.

## Name, Logo und Farben

- Name: `STAATSNAME` in `CONFIG` (aktuell „Roth Vegas“).
- Logo: die Flagge von Roth Vegas ist eingebettet (`FLAG_IMG`, über `LOGO_IMG` in `CONFIG`). Sie erscheint in der Seitenleiste, auf der Anmeldeseite, oben in der Handy-Ansicht und das Wappen als Symbol im Browser-Tab. `LOGO_IMG: ""` zeigt stattdessen das schlichte Symbol.
- Farben: Grün und Weiß aus der Flagge, im hellen und im dunklen Design. Die Werte stehen ganz oben im `<style>`-Block (`--accent`, `--fill`, `--flag`).
- Die internen Speicher-Schlüssel (`schulstaat_…`) und die Konto-Domain `schulstaat.app` bleiben absichtlich gleich, damit bestehende Konten und Einstellungen weiter funktionieren.

## Dateien

| Datei | Wofür |
|---|---|
| `index.html` | Die komplette Plattform. Ganz oben im Block `CONFIG` stehen Name, Supabase-Zugang, Regeln, Nutzungsbedingungen (`TERMS`) und Datenschutzhinweise (`PRIVACY`). |
| `supabase_komplett.sql` | Das komplette Datenbank-Setup (Version 5 bis 13) für ein **neues** Supabase-Projekt. Einmal im SQL Editor ausführen. |
| `supabase_v12.sql` | Nur die neueste Erweiterung (Zurücksetzen, Konto löschen, anonyme Abstimmungen im Protokoll). Für ein Projekt, das schon bis Version 11 eingerichtet ist. |
| `supabase_v13.sql` | Verwaltung kann einzelne Konten löschen. Nach `supabase_v12.sql` ausführen. |
| `supabase_reset.sql` | Alles zurücksetzen per SQL Editor (falls die Verwaltung nicht erreichbar ist). |

Ohne Supabase-Adresse in `CONFIG` läuft `index.html` im Demo-Modus mit simulierten Nutzern.

## Einrichten

1. Supabase-Projekt anlegen (Region Frankfurt).
2. Neues Projekt: `supabase_komplett.sql` im SQL Editor einfügen und einmal **Run**. Ein bestehendes Projekt mit Version 11: `supabase_v12.sql` und danach `supabase_v13.sql` ausführen. Beide Dateien lassen sich gefahrlos mehrfach ausführen.
3. Project URL und anon key in `index.html` eintragen (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).
4. In Supabase: Authentication → Email → „Confirm email“ **aus**, Mindestlänge für Passwörter **8**. Captcha nicht einschalten.
5. `index.html` hochladen (zum Beispiel per Drag & Drop bei Netlify).
6. Erstes Admin-Konto: mit einem Einladungscode registrieren, dann im SQL Editor
   `update profiles set is_admin = true where username = 'DEINNAME';`

Gratis-Projekte bei Supabase werden nach etwa einer Woche ohne Nutzung pausiert („Restore project“ im Dashboard weckt sie wieder auf, die Daten bleiben).

## Zurücksetzen (z. B. vor einer Vorführung)

**Verwaltung → Steuerung → Plattform zurücksetzen**

- **Nur Inhalte löschen:** Beiträge, Bilder, Abstimmungen, Chats, Mitteilungen, Meldungen, Protokoll, RNG-Taler, Anzeigen, Gruppen, Ämter, Verwarnungen und Folgen werden gelöscht. Alle Konten bleiben.
- **Alles löschen, auch die Konten:** zusätzlich werden alle Konten außer den Admin-Konten gelöscht und die Einladungscodes werden wieder frei.

Erhalten bleiben immer: Einstellungen (Taler, Limits, Strafstufen, Nachtruhe), Filterwörter, Einladungscodes und die Admin-Konten. Zur Bestätigung muss man `ZURÜCKSETZEN` eintippen. Hochgeladene Bilder werden dabei mit gelöscht. Falls einzelne übrig bleiben: Supabase → Storage → `post-images` / `avatars`.

## Konten löschen

- **Durch die Verwaltung:** Verwaltung → Nutzer → „Konto löschen“, oder in der Akte einer Person. Zur Bestätigung den Benutzernamen eintippen. Gelöscht werden das Konto und alle Inhalte der Person; im Protokoll steht, wer das Konto gelöscht hat. Admin-Konten und das eigene Konto lassen sich dort nicht löschen (Schutz vor Aussperren), das geht in Supabase unter Authentication → Users.
- **Alle Konten auf einmal:** Verwaltung → Steuerung → Plattform zurücksetzen → „Alles löschen, auch die Konten“.
- **Durch die Person selbst:** Kontomenü → „Konto löschen“.

## Datenschutz

- **Datenschutzhinweise und Impressum** sind in der App erreichbar (Anmeldeseite unten, Kontomenü, Kasten „Regeln“). Die Angaben in `CONFIG → PRIVACY` müssen mit Schulleitung und Datenschutzbeauftragten ausgefüllt werden; offene Stellen sind in der App markiert.
- **Konto löschen:** Jede Person kann ihr Konto im Kontomenü selbst endgültig löschen (Profil und alle eigenen Inhalte). Meldungen über die Person und Einträge in der Prüfung bleiben bis zum Projektende.
- **Abstimmungen:** Das Protokoll speichert nur noch, dass jemand abgestimmt hat, nicht was. Ältere Einträge werden beim Einspielen von Version 12 bereinigt.
- **Profilbilder** lassen sich mit `PROFILE_PICTURES: false` in `CONFIG` abschalten.
- Vor dem echten Einsatz klären: Rechtsgrundlage (Einwilligung oder Schulgesetz), Auftragsverarbeitungsverträge mit Supabase und Netlify, Datenschutz-Folgenabschätzung, Information der Eltern, Löschdatum nach dem Projekt.
