# Die Projektseite von kanshi_gui

Ein One-Pager, der die Flutter-App nicht beschreibt, sondern ein Stück davon
im Browser laufen lässt. Next.js baut ihn als statischen Export, GitHub Pages
liefert ihn aus: <https://nurkert.github.io/kanshi_gui/>.

Bis Dezember 2026 lief die Seite als Next-Container hinter Caddy auf einem
eigenen Server (kanshi-gui.nurkert.de). Sie war dort schon vollständig
vorgerendert; der Server hat nur Dateien gereicht. Das macht jetzt Pages.

## Was hier liegt

```
website/
├── src/app/                Next.js App Router: /, /impressum, /datenschutz
├── src/components/         LayoutCanvas, SafetyNetDemo, Header/Footer, Icons
├── src/fonts/              Inter + JetBrains Mono, latin-Subset, ~91 KB
├── src/lib/content.ts      Was die Seite über die App sagt: Zusagen, Features,
│                           Compositor-Matrix, Installationswege, Statushinweis
├── src/lib/seo.ts          FAQ-Texte + JSON-LD-Graph (beides aus einer Quelle)
├── src/lib/meta.ts         Version, Adresse der Seite, Basispfad, Repo-URLs
├── src/lib/layout-math.ts  Portierung von layout_math.dart (s. u.)
├── public/og.png           Vorschaubild für Social Previews
├── public/.nojekyll        damit Pages `_next/` nicht wegfiltert (s. u.)
└── next.config.js          statischer Export, Basispfad, Version aus pubspec
```

Der Workflow liegt außerhalb: `.github/workflows/pages.yml`.

Wer einen Text ändern will, braucht fast immer nur `src/lib/content.ts` oder,
für die Fragen, `src/lib/seo.ts`.

## Lokal

```bash
cd website
npm ci
npm run dev          # http://localhost:3000, Basispfad leer
npm run typecheck
npm run build        # schreibt den Export nach out/
```

`npm start` gibt es nicht mehr: ein Export hat keinen Server. Um `out/` so zu
prüfen, wie Pages es ausliefert — unter `/kanshi_gui/` —, genügt jeder
statische Server:

```bash
PAGES_BASE_PATH=/kanshi_gui npm run build
mkdir -p /tmp/kg && ln -sfn "$PWD/out" /tmp/kg/kanshi_gui
python3 -m http.server 8080 --bind 127.0.0.1 --directory /tmp/kg
# http://127.0.0.1:8080/kanshi_gui/
```

### Die drei Werte, die erst beim Bauen feststehen

| Wert | Quelle | Ohne Angabe |
| --- | --- | --- |
| Version der App | `../pubspec.yaml`, `version: 2.4.1+63` → `2.4.1` | Build bricht ab |
| Basispfad | `PAGES_BASE_PATH` | leer (Seite liegt auf `/`) |
| Adresse der Seite | `SITE_URL`, mit Basispfad, ohne Slash am Ende | `https://nurkert.github.io/kanshi_gui` |

`next.config.js` liest alle drei und setzt sie in den Code ein; gelesen werden
sie nur in `src/lib/meta.ts`. Die Version steht deshalb nirgends in diesem
Verzeichnis: wer `pubspec.yaml` hochzählt, hat die Seite mit hochgezählt.

Die Adresse wird für alles gebraucht, was absolut sein muss — Canonical,
Sitemap, `robots.txt`, Open Graph, JSON-LD. Der Basispfad für alles andere,
und das meiste davon erledigt Next selbst (`<Link>`, Schriften, Icons,
`_next/`). Von Hand steht er nur an zwei Stellen: im Manifest und vor den
Sprungmarken der Kopfleiste.

## Ausliefern

Ein Push auf `main`, der `website/**`, `pubspec.yaml` oder den Workflow selbst
ändert, baut und veröffentlicht die Seite. Von Hand geht es über
*Actions → Website → Run workflow*.

Der Workflow fragt mit `actions/configure-pages` ab, wo die Seite liegt, und
reicht `base_path` und `base_url` als `PAGES_BASE_PATH` und `SITE_URL` in den
Build. Danach prüft er den Export auf Links, die den Basispfad übergehen, und
lädt `out/` als Pages-Artefakt hoch.

### Einmalig einzurichten

**Settings → Pages → Build and deployment → Source: „GitHub Actions".** Ohne
diese Einstellung schlägt schon der Schritt „Read the Pages settings" fehl.

### Eigene Domain (optional)

Die Domain unter **Settings → Pages → Custom domain** eintragen und beim
DNS-Anbieter einen `CNAME` auf `nurkert.github.io` setzen. Mehr ist nicht
nötig: beim nächsten Lauf liefert `configure-pages` die Domain als `base_url`
und einen leeren `base_path`, und die Seite baut sich für die Wurzel. Eine
`CNAME`-Datei im Repo braucht es bei der Auslieferung über Actions nicht.

Nach dem Eintragen den Workflow einmal von Hand starten — die Einstellung
allein löst keinen Build aus, und bis dahin zeigen Canonical und Sitemap noch
auf die alte Adresse. „Enforce HTTPS" einschalten, sobald GitHub das
Zertifikat ausgestellt hat; vorher kann `configure-pages` die Adresse mit
`http://` melden, und dann steht sie so in Canonical und Sitemap.

Steht in der Datenschutzerklärung etwas, das nur für `github.io` stimmt, muss
es dann mit geändert werden (siehe „Sicherheit und Datenschutz").

## Das Corporate Design

Es ist keins — es ist eine Portierung. `lib/design/tokens.dart` der App ist
die Quelle, `src/app/globals.css` die Übersetzung: dieselben Hex-Werte,
dieselbe 2px-Fase, dieselbe 4pt-Skala, dieselben acht Bewegungsdauern. Wenn in
der App eine Farbe wandert, wandert sie in `globals.css` mit — und nur dort.

Der Akzent `#3FBF7F` stammt aus dem README-Screenshot der App. In der App
selbst kommt er aus sways `client.focused`, ist also je nach Konfiguration
anders; das Grün ist die Farbe, unter der die Leute die App kennen.

## Die Demo im Hero

`src/lib/layout-math.ts` ist eine Portierung von
`lib/services/layout_math.dart` und der `resizeByGrip`-Funktion aus
`monitor_tile.dart` — nicht eine Nachempfindung. Drei Verhaltensweisen hängen
daran, und alle drei sind das, was das Anordnen überhaupt benutzbar macht:

* **Kantenfang.** Auf jeder Achse gibt es genau zwei Kandidaten: meine linke
  Kante an deine rechte, oder meine rechte an deine linke. Kein Mitte-auf-Mitte
  auf derselben Achse. Genau daraus folgt die No-Overlap-/No-Gap-Garantie.
  Ausrichtung (oben/unten/mittig) greift erst, *nachdem* eine Achse gefangen
  hat.
* **Keine Überlappung.** Beim Loslassen wird geprüft; überlappt das Ergebnis,
  springt die Kachel dorthin zurück, wo die Geste angefangen hat — wie
  `KanshiController` es mit `rollbackTo` macht. Bündige Kanten überlappen
  dabei nicht (strikt wie Flutters `Rect.overlaps`).
* **Der Eckgriff skaliert.** Uniform, über die Projektion der Zeigerbewegung
  auf die Diagonale der Kachel: entlang der Diagonale folgt sie dem Cursor
  1:1, quer dazu passiert nichts, weil das eine Formänderung wäre und ein
  uniformer Scale die nicht ausdrücken kann. Beim Loslassen wird auf
  `[1.0, 1.25, 1.333, 1.5, 1.75, 2.0, 2.5, 3.0]` gerastert, aber nur innerhalb
  von 0.03 — sonst wäre jeder dieser Werte ein Magnet, von dem man nicht mehr
  wegkommt.

Bewusst abweichend ist einzig die Fangdistanz: die App leitet sie über
`Derived.snapDistance` aus der Canvas-Diagonale ab, hier sind es 12
Canvas-Pixel, in Monitor-Einheiten umgelegt. Dieselbe Absicht — die Distanz
soll sich bei jeder Fenstergröße gleich anfühlen —, aber auf einer Webseite
mit sehr kleinen Canvas-Höhen das ruhigere Ergebnis.

## Inhalte

`src/lib/content.ts` ist die eine Stelle für das, was die Seite über die App
behauptet: der Statushinweis (Wartungsmodus, Verweis auf Sway Things), die
drei Zusagen, die Feature-Karten, die Compositor-Matrix und die
Installationswege. `page.tsx` und `InstallTabs.tsx` legen nur fest, wie es
aussieht.

Zwei Regeln, die sich aus dem Aufbau ergeben:

* **Zwölf Feature-Karten** — oder eine andere Zahl, die durch vier teilbar
  ist. Das Raster hat vier Spalten, und eine angebrochene Zeile hinterlässt
  ein leeres Feld in der Farbe der Haarlinie.
* **Keine Dateinamen mit Versionsnummer** in den Installationsbefehlen. Sie
  nennen `kanshi-gui-*.rpm` und verlinken `releases/latest`; ein
  ausgeschriebener Name ist nach der nächsten Veröffentlichung falsch.

## Suchmaschinen

`src/lib/seo.ts` ist die einzige Quelle für beides: die FAQ-Einträge, die
der Abschnitt `#faq` sichtbar rendert, und den JSON-LD-Graphen, der dieselben
Fragen als `FAQPage` auszeichnet. Getrennte Kopien wären zwei Wahrheiten, und
eine Auszeichnung, die etwas anderes behauptet als der sichtbare Text, ist bei
Google ein Verstoß und keine Schlamperei. Ein Eintrag kann `links` tragen; die
stehen unter der Antwort und gehen nicht in die Auszeichnung ein.

Der Graph enthält `WebSite`, `Person` und `SoftwareApplication` (Kategorie,
unterstützte Compositor, Version, Lizenz, `offers` mit Preis 0, `featureList`).
Bewusst **ohne** `aggregateRating`: es gibt keine Bewertungen, also wird auch
keine ausgewiesen.

Weitere Festlegungen:

* Die FAQ sind `<details>`-Elemente. Der Antworttext steht auch zugeklappt im
  HTML, ist also crawlbar, per Strg+F auffindbar und ohne JavaScript bedienbar.
* `robots.txt` sperrt nichts. `/impressum` und `/datenschutz` tragen ein
  `noindex` im Kopf — ein Crawler, der die Seite nicht abrufen darf, könnte
  dieses `noindex` gar nicht lesen, und die Seite landete trotzdem im Index,
  nur ohne Beschreibung.
* **Als Projektseite ist `robots.txt` wirkungslos.** Crawler lesen die Datei
  nur an der Wurzel des Hosts, und `nurkert.github.io/robots.txt` gehört nicht
  diesem Repo. Das schadet nicht, weil sie ohnehin alles erlaubt; aber die
  Sitemap wird dann nicht über sie gefunden und muss, wenn es darauf ankommt,
  in der Search Console eingetragen werden. Unter einer eigenen Domain liegt
  die Datei an der Wurzel und gilt.
* Die Sitemap führt nur `/`, weil die beiden anderen Seiten nicht indexiert
  werden sollen.
* Überschriften brechen mit zwei Block-`<span>`s statt mit `<br>`: optisch
  identisch, aber beim Auslesen ohne Markup steht dort „Drag a monitor. It is
  already applied." und nicht „monitor.It".
* Die Beschreibung ist auf 145 Zeichen gehalten. Google schneidet ab etwa 155
  ab, und abgeschnitten wird immer der Teil, der sagt, was das Programm kann.

## Sicherheit und Datenschutz

Die Seite ist vollständig vorgerendert und hat keinen Zustand: keine
Datenbank, keine Secrets, kein Formular, kein Cookie, kein Local Storage. Sie
lädt nichts von fremden Hosts. Deshalb liegen die Schriften im Repo statt bei
einem CDN, und deshalb sind die Icons handgezeichnete Inline-SVGs statt eines
Icon-Pakets.

### Was aus den Antwort-Headern geworden ist

Auf dem eigenen Server kamen die Security-Header aus `headers()` in
`next.config.js`. Mit `output: 'export'` gibt es `headers()` nicht, und GitHub
Pages lässt keine eigenen Antwort-Header zu. Was sich als `<meta>` ausdrücken
lässt, steht jetzt in `src/app/layout.tsx`:

| Früher als Header | Jetzt | |
| --- | --- | --- |
| `Content-Security-Policy` | `<meta http-equiv>` | dieselbe Policy, ohne `frame-ancestors` |
| `Referrer-Policy` | `<meta name="referrer">` | gleichwertig |
| `X-DNS-Prefetch-Control: off` | `<meta http-equiv>` | gleichwertig |
| `frame-ancestors` (nur nurkert.de) | **entfällt** | in einer Meta-CSP ignorieren Browser die Direktive |
| `X-Content-Type-Options: nosniff` | **entfällt** | kein Meta-Gegenstück |
| `Permissions-Policy` | **entfällt** | kein Meta-Gegenstück |
| `Cross-Origin-Opener-Policy` | **entfällt** | kein Meta-Gegenstück |
| `Cache-Control: immutable` für `_next/static` | **entfällt** | Pages setzt seine eigenen Cache-Header |
| HSTS (kam von Caddy) | Sache von GitHub | „Enforce HTTPS" in den Pages-Einstellungen |

Was das praktisch heißt:

* **Die Seite lässt sich jetzt von jeder fremden Seite einbetten.** Vorher
  durfte das nur nurkert.de. Hinnehmbar, weil es hier nichts gibt, wozu man
  jemanden per Clickjacking verleiten könnte — kein Login, kein Formular, kein
  Zustand. Wer so etwas je einbaut, braucht wieder einen Hoster mit Headern.
* **Die Meta-CSP gilt erst ab der Stelle, an der sie im Dokument steht.** Next
  setzt seine eigenen Stylesheet- und Skript-Verweise davor in den `<head>`;
  die sind alle von derselben Herkunft, werden von der Policy also ohnehin
  erlaubt. Für alles danach — und für alles, was Skripte später nachladen —
  gilt sie.
* `'unsafe-inline'` für Skripte und Styles ist geblieben, wie vorher: Next
  bettet kritische Styles inline ein und übergibt die Hydrationsdaten in
  Inline-Skripten. In `next dev` kommt `'unsafe-eval'` dazu, im Export nicht.

### Datenschutzerklärung

`/datenschutz` beschreibt den Zustand, in dem die Seite ausgeliefert wird:
statische Dateien bei GitHub Pages, GitHub verarbeitet die IP-Adresse und kann
Zugriffe protokollieren, die Seite selbst setzt nichts und lädt nichts nach.
Wer daran etwas ändert — ein anderer Hoster, ein CDN oder Proxy vor einer
eigenen Domain, ein Analysewerkzeug, eine Schrift von einem fremden Server —,
macht Aussagen dort falsch und muss die Seite mit ändern. Dasselbe gilt für
den einen Satz zum Hosting im Impressum.

### Impressum

Die Angaben des Impressums stehen nicht in diesem Repository. Der Bau holt sie
von der Adresse in `IMPRINT_URL` (`src/lib/imprint.ts`): alles nach der
Überschrift `<h1>` der Seite dort, reduziert auf wenige Tags ohne Attribute.
Der offizielle Bau setzt `https://nurkert.de/impressum`, ein Fork die
Repository-Variable `IMPRINT_URL`. Ohne die Variable zeigt `/impressum` einen
Hinweis statt eines Impressums; antwortet die Adresse nicht oder ist die Seite
leer, bricht der Bau ab. Ein wöchentlicher Lauf des Workflows übernimmt
Änderungen. Lokal: `IMPRINT_URL=https://… npm run build`.

### Abhängigkeiten

`npm audit --omit=dev` meldet PostCSS-Advisories gegen die Version, die Next
15 fest mitbringt (`node_modules/next/node_modules/postcss`); beheben lässt
sich das nur mit Next 16. Betroffen ist allein der Build, und der verarbeitet
nur das eigene CSS aus diesem Verzeichnis — im Export selbst steckt kein
PostCSS. `images.unoptimized` steht auf `true`, weil der Export keinen
Bildoptimierer hat; `sharp` läuft damit nie.

## Abbauen des alten Hostings

Nicht Teil dieses Repos, aber damit es nicht vergessen wird: der Container
der Seite, das Docker-Netz `kanshi_gui_net` und der Caddyfile-Block
`kanshi-gui.nurkert.de` auf dem Server werden erst abgebaut, wenn die Seite
hier läuft — und die alte Adresse sollte danach auf die neue weiterleiten
oder als eigene Domain in den Pages-Einstellungen eingetragen werden, damit
bestehende Links nicht ins Leere gehen.
