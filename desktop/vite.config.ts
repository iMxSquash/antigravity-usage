/// <reference types="vitest/config" />
import { defineConfig } from 'vite'
import { svelte } from '@sveltejs/vite-plugin-svelte'
import { resolve } from 'node:path'

export default defineConfig({
  plugins: [svelte()],
  clearScreen: false,
  server: { port: 5173, strictPort: true, fs: { allow: ['..'] } },
  build: {
    target: 'es2022',
    rollupOptions: {
      input: {
        panel: resolve(__dirname, 'panel.html'),
        settings: resolve(__dirname, 'settings.html'),
      },
    },
  },
  test: { environment: 'node', env: { TZ: 'UTC' } },
})
