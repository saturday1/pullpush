// Identifies the native iOS side (Swift code, bundled sounds, Info.plist, native plugins).
// The app only accepts a web update built against the same native code, so web code can
// never call something in Swift that the installed build doesn't have.
import { createHash } from 'node:crypto'
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('..', import.meta.url))

export function nativeFingerprint() {
  const hash = createHash('sha256')
  for (const dir of ['ios/App/App', 'ios/App/RestTimerWidget']) {
    const files = readdirSync(join(root, dir)).filter(f => /\.(swift|mp3|wav|plist)$/.test(f)).sort()
    for (const f of files) hash.update(`${dir}/${f}\0`).update(readFileSync(join(root, dir, f)))
  }
  const { packages } = JSON.parse(readFileSync(join(root, 'package-lock.json'), 'utf8'))
  const plugins = Object.keys(packages)
    .filter(p => /^node_modules\/@(capacitor|capgo)\//.test(p) && !/\/(cli|assets|android)$/.test(p) && !packages[p].dev)
    .sort()
  for (const p of plugins) hash.update(`${p}@${packages[p].version}\0`)
  return hash.digest('hex').slice(0, 16)
}
