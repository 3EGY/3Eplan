// The app's own translations (ThreeEPlan/Localizable.xcstrings) and version (project.yml), as files the site imports
import { createHash } from 'node:crypto'
import { copyFileSync, cpSync, existsSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const root = join(here, '../../..')
const out = join(here, '../src/generated')
mkdirSync(out, { recursive: true })

const catalog = JSON.parse(readFileSync(join(root, 'ThreeEPlan/Localizable.xcstrings'), 'utf8'))
const tables = { en: {}, ar: {} }
for (const [key, entry] of Object.entries(catalog.strings)) {
  for (const lang of ['en', 'ar']) {
    const value = entry.localizations?.[lang]?.stringUnit?.value
    if (value && value !== key) tables[lang][key] = value
  }
}
for (const lang of ['en', 'ar']) writeFileSync(join(out, `strings.${lang}.json`), JSON.stringify(tables[lang]))

// Files that go in the full package
for (const f of ['AI_README_ar.md', 'AI_README_en.md', 'build_whitebox.py']) copyFileSync(join(root, 'ThreeEPlan/Resources', f), join(out, f))

// What reading PDF pages needs: picture decoders and the fonts of pages read as pictures
const pdfjs = join(here, '../node_modules/pdfjs-dist')
for (const f of ['wasm', 'cmaps', 'standard_fonts']) {
  const to = join(here, '../public/pdfjs', f)
  if (!existsSync(to) && existsSync(join(pdfjs, f))) cpSync(join(pdfjs, f), to, { recursive: true, filter: (x) => !/quickjs|fallback/.test(x) })
}

const version = /MARKETING_VERSION:\s*"([^"]+)"/.exec(readFileSync(join(root, 'project.yml'), 'utf8'))?.[1] ?? '0'
// The core's fingerprint goes in its address, so a browser never mixes a new page with an old core
const core = join(here, '../public/core.bin')
const coreHash = existsSync(core) ? createHash('sha256').update(readFileSync(core)).digest('hex').slice(0, 10) : 'none'
writeFileSync(join(out, 'version.json'), JSON.stringify({ version, core: coreHash }))
console.log(`strings: ${Object.keys(tables.ar).length} Arabic, app version ${version}`)
