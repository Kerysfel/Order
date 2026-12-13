import { defineConfig } from '@playwright/test'
export default defineConfig({
  testDir: 'tests',
  testMatch: '*.spec.ts',
  workers: 1,
  timeout: 18000,
  use: { baseURL: 'http://127.0.0.1:4198', locale: 'ru-RU', screenshot: 'only-on-failure' },
  webServer: { command: 'node tests/server.mjs', port: 4198 },
  projects: [
    { name: 'desktop', use: { browserName: 'chromium', viewport: { width: 1080, height: 760 } } },
    {
      name: 'android',
      use: { browserName: 'chromium', viewport: { width: 393, height: 873 }, isMobile: true, hasTouch: true },
    },
    {
      name: 'iphone',
      use: { browserName: 'webkit', viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true },
    },
  ],
})
