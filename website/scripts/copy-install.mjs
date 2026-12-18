// Legt ../install.sh als /install und /install.sh in den Export.
//
// Der Installer liegt genau einmal im Repository, in dessen Wurzel, wo er
// auch gelesen und getestet wird. Die Seite liefert eine Kopie davon aus:
// `curl -fsSL <Seite>/install | sh`. Die beiden Kopien unter public/ sind
// Bauprodukte und stehen in .gitignore; der Workflow vergleicht sie nach dem
// Bau Byte für Byte mit dem Original.
import { copyFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const source = join(here, '..', '..', 'install.sh')
const target = join(here, '..', 'public')
mkdirSync(target, { recursive: true })
for (const name of ['install', 'install.sh']) {
  copyFileSync(source, join(target, name))
}
console.log('install.sh → public/install, public/install.sh')
