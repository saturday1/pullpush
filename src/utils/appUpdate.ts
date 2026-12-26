import { Capacitor } from '@capacitor/core'
import { CapacitorUpdater } from '@capgo/capacitor-updater'
import { STORAGE } from '../constants/storage'

// The iOS app carries its own copy of the web version, so it works offline. This fetches
// newer copies published with the site and switches to them the next time the app starts.
// The plugin's own next() is deliberately not used: it swaps when the app is backgrounded,
// which would restart a set as soon as the phone is locked.

const UPDATE_URL: string = import.meta.env.VITE_APP_UPDATE_URL ?? 'https://pullpush.jborg.se/app/'
const CHECK_INTERVAL_MS = 10 * 60 * 1000
const ENABLED = import.meta.env.PROD && Capacitor.getPlatform() === 'ios'

interface LatestVersion { version: string; native: string; file: string; checksum: string }
interface ReadyUpdate { id: string; version: string; native: string }

function isNewer(version: string): boolean {
  return Number(version) > Number(__BUILD_VERSION__)
}

/** Call before the first render. Resolves true if the app is restarting into a new version. */
export async function applyDownloadedUpdate(): Promise<boolean> {
  if (!ENABLED) return false
  try {
    const stored = localStorage.getItem(STORAGE.UPDATE_READY)
    // A set in progress always wins; the update waits for the next start
    if (!stored || localStorage.getItem(STORAGE.ACTIVE_FLOW)) return false
    localStorage.removeItem(STORAGE.UPDATE_READY)
    const ready: ReadyUpdate = JSON.parse(stored)
    if (!isNewer(ready.version) || ready.native !== __NATIVE_FINGERPRINT__) return false
    // If this version fails to start the plugin rolls back; remember it so it isn't retried
    localStorage.setItem(STORAGE.UPDATE_TRIED, ready.version)
    // set() reloads the page and never resolves on success, so don't wait on it forever
    return await Promise.race([
      CapacitorUpdater.set({ id: ready.id }).then(() => true),
      new Promise<boolean>(resolve => setTimeout(() => resolve(false), 3000)),
    ])
  } catch (e) {
    console.error('Could not apply app update', e)
    return false
  }
}

let checking = false
let lastCheck = 0

async function checkForUpdate(): Promise<void> {
  if (checking || Date.now() - lastCheck < CHECK_INTERVAL_MS) return
  checking = true
  try {
    const res = await fetch(`${UPDATE_URL}latest.json?t=${Date.now()}`, { cache: 'no-store' })
    if (!res.ok) return
    const latest: LatestVersion = await res.json()
    lastCheck = Date.now()
    if (!isNewer(latest.version) || latest.native !== __NATIVE_FINGERPRINT__) return
    if (localStorage.getItem(STORAGE.UPDATE_TRIED) === latest.version) return
    const stored = localStorage.getItem(STORAGE.UPDATE_READY)
    const previous: ReadyUpdate | null = stored ? JSON.parse(stored) : null
    if (previous?.version === latest.version) return

    const bundle = await CapacitorUpdater.download({
      url: UPDATE_URL + latest.file,
      version: latest.version,
      checksum: latest.checksum,
    })
    const ready: ReadyUpdate = { id: bundle.id, version: latest.version, native: latest.native }
    localStorage.setItem(STORAGE.UPDATE_READY, JSON.stringify(ready))
    if (previous) await CapacitorUpdater.delete({ id: previous.id }).catch(() => {})
  } catch {
    // Offline or a failed download: tried again the next time the app is opened
  } finally {
    checking = false
  }
}

/** Call once the app has rendered: confirms this version works and looks for a newer one. */
export function startAppUpdates(): () => void {
  if (!ENABLED) return () => {}
  CapacitorUpdater.notifyAppReady().catch(() => {})
  void checkForUpdate()
  const onVisible = (): void => { if (document.visibilityState === 'visible') void checkForUpdate() }
  document.addEventListener('visibilitychange', onVisible)
  return () => document.removeEventListener('visibilitychange', onVisible)
}
