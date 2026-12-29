import { bindings, defineConfig } from 'cf/config';
import * as entrypoint from './src/index.ts' with { type: 'cf-worker' };

export default defineConfig({
  worker: {
    name: 'sin-box-ui-analytics',
    entrypoint,
    compatibilityDate: '2026-12-01',
    env: {
      POSTHOG_BASE_URL: bindings.text(
        'https://posthog-web-analytics-154630058653.us-central1.run.app',
      ),
      POSTHOG_APP_ID: bindings.text('sin-box-ui'),
    },
  },
});
