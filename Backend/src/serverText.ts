// The server's own texts in English. The code is written with the German text; it doubles as the key.
// Which language a person gets: apps send Accept-Language with the language chosen in the app. Web pages behind
// e-mail links also carry it in the link (l=en), because the browser may be set to another language.
import type { FastifyRequest } from "fastify";

export type Lang = "de" | "en";

const EN: Record<string, string> = {
  // Account
  "Ungültige Eingabe.": "Invalid input.",
  "Konto nicht gefunden.": "Account not found.",
  "Für dein eigenes Konto nutze Einstellungen › Konto.": "For your own account, use Settings › Account.",
  "Dieses Konto hat keine Zwei-Faktor-Anmeldung.": "This account does not use two-factor sign-in.",
  "Die E-Mail-Adresse ist schon bestätigt.": "The e-mail address is already confirmed.",
  "Diesen Link kannst du nur direkt weitergeben.": "You can only hand over this link yourself.",
  "E-Mail-Versand ist auf dem Server noch nicht eingerichtet.": "Sending e-mail is not set up on the server yet.",
  "Gerade wurde schon eine E-Mail gesendet. Bitte warte kurz.": "An e-mail was just sent. Please wait a moment.",
  "Bitte gib eine gültige E-Mail-Adresse ein.": "Please enter a valid e-mail address.",
  "Die Adressen stimmen nicht überein.": "The addresses do not match.",
  "Das ist bereits die Adresse dieses Kontos.": "This is already the address of this account.",
  "Diese E-Mail-Adresse gehört bereits zu einem Konto.": "This e-mail address already belongs to an account.",
  "Die E-Mail konnte gerade nicht gesendet werden. Bitte versuche es in einer Minute noch einmal.": "The e-mail could not be sent. Please try again in a minute.",
  "Die E-Mail konnte gerade nicht gesendet werden. Bitte versuche es gleich noch einmal.": "The e-mail could not be sent. Please try again in a moment.",
  "Zu viele Fehlversuche. Bitte warte ein paar Minuten.": "Too many failed attempts. Please wait a few minutes.",
  "Zu viele Fehlversuche. Bitte warte ein paar Minuten oder setze dein Passwort zurück.": "Too many failed attempts. Please wait a few minutes or reset your password.",
  "Das Passwort ist falsch.": "The password is incorrect.",
  "Das Passwort muss mindestens 10 Zeichen lang sein.": "The password must be at least 10 characters long.",
  "Das Passwort darf höchstens 200 Zeichen lang sein.": "The password can be at most 200 characters long.",
  "Das Passwort darf nicht nur aus einem Zeichen bestehen.": "The password cannot consist of a single repeated character.",
  "Dieses Passwort ist zu leicht zu erraten.": "This password is too easy to guess.",
  "Nutze mindestens zwei Zeichenarten (z. B. Buchstaben und Zahlen) oder 16 Zeichen.": "Use at least two kinds of characters (for example letters and numbers) or 16 characters.",
  "Das Passwort darf deinen Benutzernamen oder deine E-Mail nicht enthalten.": "The password cannot contain your user name or e-mail address.",
  "Der Benutzername braucht mindestens 3 Zeichen.": "The user name needs at least 3 characters.",
  "Der Benutzername darf höchstens 30 Zeichen haben.": "The user name can be at most 30 characters long.",
  "Erlaubt sind Buchstaben, Zahlen, Punkt, Unterstrich und Bindestrich.": "Letters, numbers, periods, underscores and hyphens are allowed.",
  "Bitte stimme den Datenschutzhinweisen und Nutzungsbedingungen zu.": "Please agree to the privacy notice and the terms of use.",
  "Der Code hat 6 Ziffern.": "The code has 6 digits.",
  "Registrierung ist auf diesem Server derzeit geschlossen.": "Registration is currently closed on this server.",
  "Für diese E-Mail-Adresse gibt es bereits ein Konto. Melde dich an oder setze dein Passwort zurück.": "There is already an account for this e-mail address. Sign in or reset your password.",
  "Dieser Benutzername ist schon vergeben.": "This user name is already taken.",
  "Der Code ist falsch.": "The code is incorrect.",
  "Der Code ist abgelaufen.": "The code has expired.",
  "Der Code ist abgelaufen. Fordere einen neuen an.": "The code has expired. Request a new one.",
  "Zu viele falsche Versuche. Fordere einen neuen Code an.": "Too many incorrect attempts. Request a new code.",
  "Bitte warte kurz, bevor du einen neuen Code anforderst.": "Please wait a moment before requesting a new code.",
  "Die E-Mail-Adresse oder das Passwort ist falsch.": "The e-mail address or password is incorrect.",
  "Bitte gib den 6-stelligen Code ein.": "Please enter the 6-digit code.",
  "Die Anmeldung ist abgelaufen. Bitte melde dich erneut an.": "The sign-in has expired. Please sign in again.",
  "Dieser Wiederherstellungscode ist ungültig oder wurde schon benutzt.": "This recovery code is invalid or has already been used.",
  "Aktiviere zuerst die Zwei-Faktor-Authentifizierung (Einstellungen › Konto › Sicherheit). Ohne sie bleibt die Verwaltung gesperrt.": "Turn on two-factor authentication first (Settings › Account › Security). Administration stays locked without it.",
  "Wenn ein Konto mit dieser Adresse existiert, ist eine E-Mail unterwegs.": "If an account with this address exists, an e-mail is on its way.",
  "Bitte gib den 6-stelligen Code und ein neues Passwort ein.": "Please enter the 6-digit code and a new password.",
  "Der Link ist ungültig oder abgelaufen. Fordere einen neuen an.": "The link is invalid or has expired. Request a new one.",
  "Die Passwörter stimmen nicht überein.": "The passwords do not match.",
  "Bitte ein PNG- oder JPEG-Bild bis 1 MB.": "Please choose a PNG or JPEG image up to 1 MB.",
  "Das aktuelle Passwort ist falsch.": "The current password is incorrect.",
  "Lege zuerst über „Passwort vergessen“ ein Passwort für dein Konto fest.": "First set a password for your account with “Forgot password”.",
  "Zwei-Faktor-Authentifizierung ist bereits aktiv.": "Two-factor authentication is already on.",
  "Bitte starte die Einrichtung neu.": "Please start the setup again.",
  "Der Code passt nicht. Prüfe die Uhrzeit deines Geräts und versuche es erneut.": "The code does not match. Check the time on your device and try again.",
  "Das ist bereits deine E-Mail-Adresse.": "This is already your e-mail address.",
  "Bitte warte kurz, bevor du es erneut versuchst.": "Please wait a moment before trying again.",
  "Zum Löschen des Kontos bitte dein Passwort eingeben.": "Please enter your password to delete the account.",
  "Bitte bestätige zuerst deine E-Mail-Adresse.": "Please confirm your e-mail address first.",
  "Dein Cloud-Speicher ist voll. Lösche alte Projekte oder Dateien, damit wieder synchronisiert werden kann.": "Your cloud storage is full. Delete old projects or files to sync again.",
  "Dein Cloud-Speicher ist voll. Lösche alte Chats, Projekte oder Dateien, damit wieder synchronisiert werden kann.": "Your cloud storage is full. Delete old chats, projects or files to sync again.",
  // Web pages behind the links
  "Link ungültig": "Link not valid",
  "Der Link ist ungültig, abgelaufen oder wurde schon benutzt.": "The link is invalid, has expired or has already been used.",
  "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Bitte frage nach einem neuen.": "The link is invalid, has expired or has already been used. Please ask for a new one.",
  "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Fordere in der App einen neuen an.": "The link is invalid, has expired or has already been used. Request a new one in the app.",
  "Der Link ist ungültig, abgelaufen oder wurde schon benutzt. Fordere in der App einen neuen Code an.": "The link is invalid, has expired or has already been used. Request a new code in the app.",
  "Fast fertig": "Almost done",
  "Zwei-Faktor-Anmeldung aus": "Two-factor sign-in is off",
  "Du kannst dich jetzt nur mit deinem Passwort anmelden. Schalte sie in der App unter Einstellungen › Konto wieder ein, sobald du dein neues Gerät eingerichtet hast.": "You can now sign in with just your password. Turn it on again in the app under Settings › Account once your new device is set up.",
  "E-Mail bestätigt": "E-mail confirmed",
  "Deine E-Mail-Adresse ist bestätigt. Du kannst zur SmartCode-App zurückkehren – sie meldet dich automatisch an.": "Your e-mail address is confirmed. You can return to the SmartCode app; it signs you in automatically.",
  "Adresse vergeben": "Address already in use",
  "Diese E-Mail-Adresse gehört inzwischen zu einem anderen Konto.": "This e-mail address now belongs to another account.",
  "E-Mail geändert": "E-mail changed",
  "Deine neue E-Mail-Adresse ist bestätigt und aktiv.": "Your new e-mail address is confirmed and active.",
  "Nicht möglich": "Not possible",
  "Passwort geändert": "Password changed",
  "Dein neues Passwort ist aktiv. Alle Geräte wurden abgemeldet – melde dich in der App mit dem neuen Passwort an.": "Your new password is active. All devices were signed out. Sign in to the app with the new password.",
  "Anmeldung abgelaufen": "Sign-in expired",
  "E-Mail-Adresse bestätigen": "Confirm e-mail address",
  "Neue E-Mail-Adresse bestätigen": "Confirm new e-mail address",
  "Tippe auf den Button, um die Bestätigung abzuschließen.": "Tap the button to finish confirming.",
  "Bestätigen": "Confirm",
  "Neue E-Mail-Adresse": "New e-mail address",
  "Wir schicken dir an die neue Adresse eine E-Mail zur Bestätigung. Erst danach wird sie geändert.": "We will send a confirmation e-mail to the new address. It only changes after that.",
  "Adresse wiederholen": "Repeat address",
  "Weiter": "Continue",
  "Zwei-Faktor-Anmeldung": "Two-factor sign-in",
  "Zwei-Faktor-Anmeldung ausschalten": "Turn off two-factor sign-in",
  "Bestätige mit deinem SmartCode-Passwort. Danach brauchst du bei der Anmeldung keinen Code mehr.": "Confirm with your SmartCode password. After that you no longer need a code to sign in.",
  "Passwort": "Password",
  "Ausschalten": "Turn off",
  "Neues Passwort": "New password",
  "Neues Passwort festlegen": "Set a new password",
  "Mindestens 10 Zeichen, nicht leicht zu erraten.": "At least 10 characters, not easy to guess.",
  "Passwort wiederholen": "Repeat password",
  "Passwort speichern": "Save password",
  // Beta
  "Dieser Code ist ungültig. Prüfe die Schreibweise – Groß- und Kleinschreibung spielt keine Rolle.": "This code is not valid. Check the spelling; upper and lower case do not matter.",
  "Dieser Einladungscode ist abgelaufen. Bitte frage nach einem neuen Code.": "This invitation code has expired. Please ask for a new one.",
  "Dieser Einladungscode wurde bereits vollständig verwendet.": "This invitation code has already been used up.",
  "Dieser Einladungscode ist nicht mehr gültig.": "This invitation code is no longer valid.",
  "Die Beta ist gerade voll. Bitte versuche es später noch einmal.": "The beta is full right now. Please try again later.",
  "Die Beta-Phase ist beendet.": "The beta has ended.",
  "Dein Beta-Zugang wurde gesperrt oder widerrufen. Bitte wende dich an das SmartCode-Team.": "Your beta access was suspended or revoked. Please contact the SmartCode team.",
  "Zu viele falsche Versuche. Bitte warte eine Stunde und versuche es dann erneut.": "Too many incorrect attempts. Please wait an hour and try again.",
  "Bitte aktualisiere SmartCode auf die neueste Version.": "Please update SmartCode to the latest version.",
  "Für diese Funktion brauchst du einen Beta-Zugang.": "You need beta access for this feature.",
  "Diese Funktion ist in der Beta gerade deaktiviert.": "This feature is currently turned off in the beta.",
  "Tageslimit für Aufgaben erreicht.": "Daily limit for tasks reached.",
  "Zu viele gleichzeitige Aufgaben – warte, bis eine fertig ist.": "Too many tasks at once. Wait until one has finished.",
  "Bitte bestätige dich mit deinem Zwei-Faktor-Code.": "Please confirm with your two-factor code.",
  "Die Bedingungen wurden aktualisiert. Bitte lade sie neu.": "The terms were updated. Please reload them.",
  "Bitte beschreibe dein Anliegen (mindestens 3 Zeichen).": "Please describe your issue (at least 3 characters).",
  "Der Screenshot muss ein Bild (JPEG/PNG, max. 2 MB) sein.": "The screenshot must be an image (JPEG/PNG, max. 2 MB).",
  "Danke für das viele Feedback! Für heute ist die Grenze erreicht – bitte versuche es morgen wieder.": "Thank you for all the feedback! Today's limit is reached. Please try again tomorrow.",
  "Dieser Server hat bereits einen Inhaber.": "This server already has an owner.",
  "Der Aktivierungscode ist ungültig oder abgelaufen.": "The activation code is invalid or has expired.",
  "Die Beta-Phase ist beendet – nur Inhaber und Admins haben Zugriff.": "The beta has ended. Only the owner and admins have access.",
  "Neue Registrierungen sind gerade geschlossen.": "New registrations are closed right now.",
  "SmartCode wird gerade gewartet.": "SmartCode is being serviced right now.",
  "Der Wartungsmodus ist aktiv.": "Maintenance mode is on.",
  "Weniger als 10 % Speicherplatz frei.": "Less than 10% of storage left.",
  "Diesen Code gibt es nicht.": "This code does not exist.",
  "Code nicht gefunden (oder widerrufen – widerrufene Codes lassen sich nicht mehr ändern).": "Code not found (or revoked; revoked codes can no longer be changed).",
  "Ungültige ID.": "Invalid ID.",
  "Code nicht gefunden.": "Code not found.",
  "Dieses Konto kann hier nicht geändert werden.": "This account cannot be changed here.",
  "Nicht für das Inhaber-Konto.": "Not for the owner's account.",
  "Ungültige Einstellungen.": "Invalid settings.",
  "Ungültiger Status.": "Invalid status.",
  "Meldung nicht gefunden.": "Report not found.",
  // Sign-in providers
  "Die Verknüpfung ist abgelaufen oder gehört zu einem anderen Konto. Bitte starte sie neu.": "The link request has expired or belongs to another account. Please start again.",
  "Apple ist gerade nicht erreichbar. Bitte versuche es gleich noch einmal.": "Apple cannot be reached right now. Please try again in a moment.",
  "Die Anmeldung mit Apple konnte nicht bestätigt werden. Bitte versuche es noch einmal.": "The sign-in with Apple could not be confirmed. Please try again.",
  "Dieser Anbieter ist auf dem Server nicht eingerichtet.": "This provider is not set up on the server.",
  "Diese Verknüpfung besteht nicht.": "This link does not exist.",
  "Das ist deine letzte Anmeldemethode. Verknüpfe zuerst einen anderen Anbieter oder lege ein Passwort fest – sonst kämst du nicht mehr in dein Konto.": "This is your last way to sign in. Link another provider or set a password first, otherwise you could no longer get into your account.",
  "Der Anbieter meldet ein anderes Konto.": "The provider reports a different account.",
  "Diese Anmeldemethode ist nicht eingerichtet.": "This sign-in method is not set up.",
  "Verknüpfe zuerst dein GitHub-Konto.": "Link your GitHub account first.",
  "Bitte melde dich bei GitHub erneut an.": "Please sign in to GitHub again.",
  "Erlaube SmartCode zuerst den Zugriff auf deine Repositories.": "Allow SmartCode to access your repositories first.",
  "Nicht gefunden.": "Not found.",
  "Verknüpfe zuerst dein Discord-Konto.": "Link your Discord account first.",
  "Bitte melde dich bei Discord erneut an.": "Please sign in to Discord again.",
  "Erlaube SmartCode zuerst, deine Server anzuzeigen.": "Allow SmartCode to show your servers first.",
  "Nur der Inhaber dieses Servers kann Anmeldeanbieter einrichten.": "Only the owner of this server can set up sign-in providers.",
  "Ungültige Client-ID.": "Invalid client ID.",
  "Ungültiges Client-Secret.": "Invalid client secret.",
  "Der Secure Vault ist auf dem Server nicht aktiv.": "The Secure Vault is not active on the server.",
  "Für Apple wird die Bundle-ID der App eingetragen (z. B. app.smartcode.ios).": "For Apple, enter the bundle ID of the app (for example app.smartcode.ios).",
  "Neue Konten können auf diesem Server gerade nicht erstellt werden.": "New accounts cannot be created on this server right now.",
  // Security Center
  "Geschützte Schnittstellen": "Protected interfaces",
  "34 Abrufe ohne Anmeldung wurden alle abgelehnt.": "All 34 requests without signing in were rejected.",
  "Datenbank-Stand": "Database schema",
  "Betriebsart": "Mode",
  "HTTPS-Adresse": "HTTPS address",
  "Proxy-Erkennung": "Proxy detection",
  "Anfragelimits gelten pro echter Adresse.": "Request limits apply per real address.",
  "Warteschlange": "Queue",
  "Interne Adressen sind gesperrt.": "Internal addresses are blocked.",
  "Interne Adressen sind erlaubt.": "Internal addresses are allowed.",
  "Tresor-Schlüssel": "Vault key",
  "Nur für den Dienst lesbar.": "Readable only by the service.",
  "Die Schlüsseldatei ist für andere Benutzer lesbar.": "The key file is readable by other users.",
  "Code-Ausführung": "Code execution",
  "Auf diesem Server ausgeschaltet.": "Turned off on this server.",
  "Eingeschaltet: Der Dienst braucht dafür Zugriff auf Docker.": "Turned on: the service needs access to Docker for this.",
  "nicht gesetzt": "not set",
  "TRUST_PROXY fehlt: Limits gelten für alle gemeinsam.": "TRUST_PROXY is missing: limits apply to everyone together.",
  "Mit Passwort geschützt.": "Protected with a password.",
  "Redis läuft ohne Passwort (nur im internen Netz erreichbar).": "Redis runs without a password (only reachable in the internal network).",
  "Zwei-Faktor für die Verwaltung": "Two-factor for administration",
  "Alle Verwaltungskonten sind geschützt.": "All administration accounts are protected.",
  // Server Connect
  "Zu viele Anfragen. Bitte warte eine Minute.": "Too many requests. Please wait a minute.",
  "Das Ausgangsmodell wurde nicht gefunden.": "The original model was not found.",
  "Der Server hat nicht rechtzeitig geantwortet.": "The server did not answer in time.",
  "Ungültige IP-Adresse oder Domain.": "Invalid IP address or domain.",
  "Ungültiger Benutzername.": "Invalid user name.",
  "Server Connect braucht den Worker-Dienst (Redis-Warteschlange), der auf diesem Server nicht läuft.": "Server Connect needs the worker service (Redis queue), which is not running on this server.",
  "Server Connect braucht den Worker-Dienst, der auf diesem Server nicht läuft.": "Server Connect needs the worker service, which is not running on this server.",
  "Zu viele gleichzeitige Serverabfragen. Bitte warte kurz.": "Too many server requests at once. Please wait a moment.",
  "Dieser Server ist in deinem Konto nicht hinterlegt.": "This server is not saved in your account.",
  "Das Passwort fehlt.": "The password is missing.",
  "Der private SSH-Schlüssel fehlt.": "The private SSH key is missing.",
  "Der Schlüssel ist mit einer Passphrase geschützt. Bitte verwende einen Schlüssel ohne Passphrase oder die Option „SmartCode-Schlüssel“.": "The key is protected with a passphrase. Please use a key without a passphrase or the option “SmartCode key”.",
  "Das ist kein gültiger privater SSH-Schlüssel.": "This is not a valid private SSH key.",
  "Höchstens 20 Server pro Konto.": "At most 20 servers per account.",
  "Die Prüfung läuft noch.": "The check is still running.",
  "Bitte teste die Verbindung zuerst erfolgreich – erst dann kann der Server gespeichert werden.": "Please test the connection successfully first. Only then can the server be saved.",
  "Ungültiger Name.": "Invalid name.",
  "Der Server ist noch nicht gespeichert.": "The server is not saved yet.",
  "Ungültige Abfrage.": "Invalid request.",
  "Ungültige Aktion.": "Invalid action.",
  "Die Datei ist zu groß (höchstens 512 KB).": "The file is too large (at most 512 KB).",
  "Aktion nicht gefunden.": "Action not found.",
  "Diese Aktion kann nicht mehr genehmigt werden (abgelaufen, schon entschieden oder nicht deine).": "This action can no longer be approved (expired, already decided or not yours).",
  "Diese Aktion ist nicht mehr offen.": "This action is no longer open.",
  "Interne, private und lokale Adressen sind für Server Connect gesperrt. Verwende die öffentliche Adresse des Servers.": "Internal, private and local addresses are blocked for Server Connect. Use the public address of the server.",
  "Der SmartCode-Server selbst kann hier nicht verbunden werden.": "The SmartCode server itself cannot be connected here.",
  "Anmeldung abgelehnt: Benutzername, Passwort oder SSH-Schlüssel stimmen nicht.": "Sign-in rejected: user name, password or SSH key is incorrect.",
  "Der Server ist nicht erreichbar.": "The server cannot be reached.",
  "Ungültiger Dienst- oder Containername.": "Invalid service or container name.",
  "Kein Zugriff auf Docker: Der Server-Benutzer braucht die Gruppe „docker“ (sudo usermod -aG docker BENUTZER).": "No access to Docker: the server user needs the group “docker” (sudo usermod -aG docker USER).",
  "Docker ist auf diesem Server nicht installiert.": "Docker is not installed on this server.",
  // Secure Vault
  "Wert fehlt oder ist zu lang.": "The value is missing or too long.",
  "Der Wert enthält Steuerzeichen.": "The value contains control characters.",
  "Ungültige URL.": "Invalid URL.",
  "Nur http(s)-Adressen sind erlaubt.": "Only http(s) addresses are allowed.",
  "Zugangsdaten gehören nicht in die URL.": "Credentials do not belong in the URL.",
  "Dieser Eintrag kann nicht im Tresor gespeichert werden.": "This entry cannot be stored in the vault.",
  "Ungültige Daten.": "Invalid data.",
};

/** Texts with names or numbers in them: {} stands for the changing part, in the same order in both languages. */
const PATTERNS: [string, string][] = [
  ["Wir haben eine E-Mail an {} geschickt. Tippe dort auf „Adresse bestätigen“, dann gilt die neue Adresse.", "We sent an e-mail to {}. Tap “Confirm address” there and the new address becomes active."],
  ["Bitte starte die Anmeldung mit {} noch einmal.", "Please start signing in with {} again."],
  ["Die Anmeldung mit {} ist abgelaufen. Bitte versuche es noch einmal.", "The sign-in with {} has expired. Please try again."],
  ["Die Anmeldung mit {} hat nicht geklappt. Bitte versuche es noch einmal.", "Signing in with {} did not work. Please try again."],
  ["{} antwortet mit HTTP {}.", "{} answers with HTTP {}."],
  ["{} ist gerade nicht erreichbar.", "{} cannot be reached right now."],
  ["Es gibt schon ein SmartCode-Konto mit der E-Mail-Adresse deines {}-Kontos. Melde dich wie gewohnt an und verknüpfe {} unter Einstellungen › Verknüpfungen.", "There is already a SmartCode account with the e-mail address of your {} account. Sign in as usual and link {} under Settings › Linked Accounts."],
  ["Dieses {}-Konto ist bereits mit einem anderen SmartCode-Konto verknüpft.", "This {} account is already linked to another SmartCode account."],
  ["Mit deinem SmartCode-Konto ist schon ein anderes {}-Konto verknüpft. Entferne zuerst diese Verknüpfung.", "Another {} account is already linked to your SmartCode account. Remove that link first."],
  ["Dein {}-Konto hat keine bestätigte E-Mail-Adresse. Bestätige sie bei {} oder melde dich anders an.", "Your {} account has no confirmed e-mail address. Confirm it at {} or sign in another way."],
  ["Hohe Fehlerquote bei Aufgaben ({} % in 24 h).", "High error rate for tasks ({}% in 24 h)."],
  ["{} fehlgeschlagene Anmeldungen in 24 Stunden.", "{} failed sign-ins in 24 hours."],
  ["Ohne Anmeldung erreichbar: {}", "Reachable without signing in: {}"],
  ["{} ohne Zwei-Faktor-Schutz.", "{} without two-factor protection."],
  ["{}× wurde ein alter Sitzungsschlüssel wiederverwendet. Die Sitzungen wurden beendet.", "An old session key was reused {} times. The sessions were ended."],
  ["{} abgelehnte Zugriffe auf die Verwaltung in 24 Stunden.", "{} rejected requests to the administration in 24 hours."],
  ["{} Konto/Konten mit Verwaltungsrolle ohne Zwei-Faktor-Schutz.", "{} account(s) with an administration role without two-factor protection."],
  ["{} von {} Schritten angewendet.", "{} of {} steps applied."],
  ["Die Adresse {} wurde nicht gefunden.", "The address {} was not found."],
  ["Der Host-Schlüssel des Servers hat sich geändert (jetzt {}). Aus Sicherheitsgründen wurde die Verbindung abgebrochen.", "The host key of the server has changed (now {}). The connection was stopped for security reasons."],
  ["Der Server lehnt Verbindungen auf Port {} ab.", "The server refuses connections on port {}."],
  ["Der SSH-Schlüssel ist ungültig: {}", "The SSH key is invalid: {}"],
  ["Der Befehl konnte nicht gestartet werden: {}", "The command could not be started: {}"],
  ["SFTP ist auf diesem Server nicht verfügbar: {}", "SFTP is not available on this server: {}"],
  ["Ordner nicht lesbar: {}", "Folder not readable: {}"],
  ["Die Datei ist zu groß ({} Bytes, höchstens {}).", "The file is too large ({} bytes, at most {})."],
  ["Datei nicht lesbar: {}", "File not readable: {}"],
  ["Datei konnte nicht geschrieben werden: {}", "The file could not be written: {}"],
  ["Höchstens {} Einträge pro Konto.", "At most {} entries per account."],
];

/** Splits by plain text, no regular expressions: the changing part can come from outside. */
function match(text: string, pattern: string): string[] | null {
  const parts = pattern.split("{}"), values: string[] = [];
  if (!text.startsWith(parts[0]!)) return null;
  let at = parts[0]!.length;
  for (let i = 1; i < parts.length; i++) {
    const last = i === parts.length - 1, part = parts[i]!;
    const next = last ? (text.endsWith(part) && text.length - part.length >= at ? text.length - part.length : -1) : text.indexOf(part, at);
    if (next < 0) return null;
    values.push(text.slice(at, next));
    at = next + part.length;
  }
  return values;
}

/** The text in the person's language; unknown texts stay as they are. */
export function serverText(lang: Lang, text: string): string {
  if (lang === "de") return text;
  const exact = Object.hasOwn(EN, text) ? EN[text] : undefined;
  if (exact) return exact;
  if (text.length > 2_000) return text;
  // "Title: detail" put together from two known texts (warnings of the Security Center).
  const at = text.indexOf(": ");
  const title = at > 0 ? EN[text.slice(0, at)] : undefined;
  if (title) return `${title}: ${serverText(lang, text.slice(at + 2))}`;
  for (const [de, en] of PATTERNS) {
    const values = match(text, de);
    if (values) return en.split("{}").reduce((out, part, i) => out + values[i - 1]! + part);
  }
  return text;
}

const preferred = (req: FastifyRequest): Lang | null => {
  const first = String(req.headers["accept-language"] ?? "").split(",")[0]!.trim().toLowerCase();
  return first.startsWith("de") ? "de" : first && first !== "*" ? "en" : null;
};

/** Answers for the app. Without the header: German, as before. */
export const apiLang = (req: FastifyRequest): Lang => preferred(req) ?? "de";

/** Web pages: the language of the link, then of the browser, then English. */
export function pageLang(req: FastifyRequest): Lang {
  const l = (req.query as { l?: string } | undefined)?.l ?? (req.body as { l?: string } | undefined)?.l;
  return l === "de" || l === "en" ? l : preferred(req) ?? "en";
}

const TEXT_KEYS = new Set(["error", "message", "detail", "title", "text"]);

/** Translates the server's own messages in an answer. `deep`: also in nested lists (Security Center, Server Connect). */
export function localizeAnswer(lang: Lang, payload: unknown, deep: boolean, depth = 0): unknown {
  if (lang === "de" || !payload || typeof payload !== "object" || Buffer.isBuffer(payload) || depth > 6) return payload;
  if (Array.isArray(payload)) return deep ? payload.map((v) => localizeAnswer(lang, v, deep, depth + 1)) : payload;
  if (Object.getPrototypeOf(payload) !== Object.prototype) return payload;
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(payload)) {
    out[k] = k === "warnings" && Array.isArray(v) && v.every((w) => typeof w === "string") ? v.map((w) => serverText(lang, w as string))
      : typeof v === "string" && (depth === 0 ? k === "error" || k === "message" || (deep && TEXT_KEYS.has(k)) : TEXT_KEYS.has(k))
      ? serverText(lang, v)
      : deep && v && typeof v === "object" ? localizeAnswer(lang, v, deep, depth + 1) : v;
  }
  return out;
}
