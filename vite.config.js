import { writeFileSync } from 'node:fs'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { nativeFingerprint } from './scripts/native-fingerprint.mjs'

// Build time doubles as version number: always increasing, also when a commit is reverted
const build = { version: String(Date.now()), native: nativeFingerprint() }

export default defineConfig({
  plugins: [
    react(),
    { name: 'build-info', apply: 'build', closeBundle: () => writeFileSync('dist/build.json', JSON.stringify(build)) },
  ],
  base: '/',
  define: {
    __BUILD_VERSION__: JSON.stringify(build.version),
    __NATIVE_FINGERPRINT__: JSON.stringify(build.native),
  },
  build: {
    outDir: './dist',
    emptyOutDir: true,
  },
})
