import { defineConfig } from 'vite';

export default defineConfig({
  define: {
    'import.meta.env.CF_PAGES_BRANCH': JSON.stringify(process.env.CF_PAGES_BRANCH || '')
  }
});
