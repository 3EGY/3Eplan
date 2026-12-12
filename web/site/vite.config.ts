import { defineConfig } from 'vite'

// Relative paths: the same build runs on GitHub Pages and inside the Android app
export default defineConfig({
  base: './',
  build: { target: 'es2022', chunkSizeWarningLimit: 2000 },
})
