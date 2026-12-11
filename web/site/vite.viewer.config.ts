import { defineConfig } from 'vite'

// The project viewer (src/viewer): one script with three.js inside, written into the HTML file the export makes.
// Kept in public/ so the site serves it to the export; the phone app takes it into its resources.
export default defineConfig({
  publicDir: false,
  define: { 'process.env.NODE_ENV': '"production"' },
  build: {
    target: 'es2022',
    outDir: 'public',
    emptyOutDir: false,
    copyPublicDir: false,
    chunkSizeWarningLimit: 2000,
    lib: { entry: 'src/viewer/main.tsx', formats: ['iife'], name: 'E3Viewer', fileName: () => 'viewer.js' },
  },
})
