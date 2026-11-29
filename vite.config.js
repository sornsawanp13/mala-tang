import { defineConfig } from 'vite';

export default defineConfig({
  define: {
    'import.meta.env.CF_PAGES_BRANCH': JSON.stringify(process.env.CF_PAGES_BRANCH || '')
  },
  build: {
    rollupOptions: {
      output: {
        manualChunks(id) {
          if (id.includes('/node_modules/react/') || id.includes('/node_modules/react-dom/')) {
            return 'react-vendor';
          }
          if (id.includes('/node_modules/@supabase/')) {
            return 'supabase-vendor';
          }
          if (id.includes('/node_modules/qrcode/') || id.includes('/node_modules/fflate/')) {
            return 'media-vendor';
          }
        }
      }
    }
  }
});
