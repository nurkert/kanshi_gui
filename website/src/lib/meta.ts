/** Eine Stelle für die Zahlen und Adressen, die auf mehreren Seiten stehen. */

/**
 * Die drei Werte, die erst beim Bauen feststehen. next.config.js setzt sie
 * ein: die Version aus ../pubspec.yaml, Adresse und Basispfad aus der
 * Umgebung (im Workflow: aus `actions/configure-pages`).
 */

/** Version der App, z. B. `2.4.1` — ohne die Buildnummer hinter dem Plus. */
export const VERSION = process.env.NEXT_PUBLIC_APP_VERSION as string

/**
 * Öffentliche Adresse der Seite, mit Basispfad, ohne Slash am Ende:
 * `https://nurkert.github.io/kanshi_gui` oder die eigene Domain.
 */
export const SITE = process.env.NEXT_PUBLIC_SITE_URL as string

/**
 * `/kanshi_gui` oder leer. Nur für Pfade, die Next nicht selbst umschreibt:
 * das Manifest und die Sprungmarken in der Kopfleiste. `<Link>`, die
 * Schriften, die Icons aus src/app und alles unter `_next/` bekommen den
 * Basispfad von Next.
 */
export const BASE_PATH = process.env.NEXT_PUBLIC_BASE_PATH ?? ''

export const GITHUB = 'https://github.com/nurkert/kanshi_gui'
export const RELEASES = `${GITHUB}/releases/latest`
/**
 * Der eine Befehl für jede Distribution. Das Skript ist ../install.sh aus der
 * Wurzel des Repositorys; scripts/copy-install.mjs legt es vor dem Bauen als
 * /install und /install.sh in den Export.
 */
export const INSTALL = `curl -fsSL ${SITE}/install | sh`
export const INSTALL_SCRIPT = `${SITE}/install.sh`
export const INSTALL_SOURCE = `${GITHUB}/blob/main/install.sh`
export const KANSHI = 'https://sr.ht/~emersion/kanshi/'
export const LICENSE = `${GITHUB}/blob/main/LICENSE`

/** Der Nachfolger für sway und SwayFX. */
export const SWAY_THINGS = 'https://sway-things.org'
export const SWAY_THINGS_SOURCE = 'https://github.com/mowi12/sway-things'
