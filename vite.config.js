import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [{
    // Use the standalone owner editor at the existing, owner-only render site.
    // The original entry module stays unchanged in the repository.
    name: 'shop-entry-bindings',
    enforce: 'pre',
    transform(source, id) {
      if (!id.replaceAll('\\', '/').endsWith('/src/main.jsx')) return null;
      const slot = '<DeliveryZonesPanel db={db}/>';
      if (source.split(slot).length !== 2) {
        this.error('Expected one delivery zone editor in the shop entry module');
      }
      // Clear the previous selection before reopening the native file picker.
      // The upload handler also checks MIME and size immediately before sending.
      const picker = 'onClick={()=>slipInput.current?.click()}';
      const selectFile = "const file=e.target.files?.[0];if(file)setSlip(file);e.target.value='';";
      if ([picker,selectFile].some(pattern => source.split(pattern).length !== 2)) {
        this.error('Expected one customer receipt upload control');
      }
      const selection = `const file=e.target.files?.[0];
        e.target.value='';
        if (!file) { setSlip(null); return; }
        if (!['image/jpeg','image/png','image/webp'].includes(file.type) || !file.size || file.size>5242880) {
          setSlip(null);
          setNotice('กรุณาเลือกรูป JPG PNG หรือ WEBP ไม่เกิน 5 MB');
          return;
        }
        setSlip(file);`;
      return {
        code: "import OwnerDeliveryZones from './DeliveryZonesPanel.jsx';\n" +
          source.replace(picker,'onClick={()=>{setSlip(null);slipInput.current?.click()}}')
            .replace(selectFile,selection)
            .replace(slot, '<OwnerDeliveryZones db={db}/>'),
        map: null
      };
    }
  }, {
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
