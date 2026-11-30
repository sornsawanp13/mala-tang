import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [{
    name: 'preview-version',
    generateBundle() {
      const branch = process.env.CF_PAGES_BRANCH;
      const commit = process.env.CF_PAGES_COMMIT_SHA;
      if (branch === 'test-order-system' && /^[a-f0-9]{40}$/.test(commit || '')) {
        this.emitFile({
          type: 'asset',
          fileName: 'preview-version.json',
          source: JSON.stringify({ branch, commit })
        });
      }
    }
  }],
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
