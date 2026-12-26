import type { CapacitorConfig } from '@capacitor/cli';
import type {} from '@capgo/capacitor-updater';

const liveReloadUrl = process.env.VITE_LIVE_RELOAD_URL;

const config: CapacitorConfig = {
  appId: 'com.pullpush.app',
  appName: 'PullPush',
  webDir: 'dist',
  ios: {
    pluginClasses: ['RestTimerPlugin'],
  },
  plugins: {
    // Updates come from our own site (src/utils/appUpdate.ts). Empty URLs: nothing to Capgo.
    CapacitorUpdater: {
      autoUpdate: 'off',
      updateUrl: '',
      statsUrl: '',
      channelUrl: '',
      // A new version that hasn't started by then is rolled back. Generous, so a slow start
      // on a bad connection isn't mistaken for a broken version.
      appReadyTimeout: 30000,
    },
  },
  ...(liveReloadUrl && {
    server: {
      url: liveReloadUrl,
      cleartext: true,
    },
  }),
};

export default config;
