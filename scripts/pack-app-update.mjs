// Packs dist/ into dist/app/ so the iOS app can fetch the same version as the web.
// Run after `npm run build`; the deploy workflow publishes the result with the site.
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'

rmSync('dist/app', { recursive: true, force: true })
const { version, native } = JSON.parse(readFileSync('dist/build.json', 'utf8'))
const file = `${version}.zip`
execFileSync('zip', ['-rqX', `../${file}`, '.', '-x', 'CNAME', '-x', '*.DS_Store'], { cwd: 'dist' })
mkdirSync('dist/app')
renameSync(file, `dist/app/${file}`)
const checksum = createHash('sha256').update(readFileSync(`dist/app/${file}`)).digest('hex')
writeFileSync('dist/app/latest.json', JSON.stringify({ version, native, file, checksum }))
console.log(`App update ${version} (native ${native}) packed`)
