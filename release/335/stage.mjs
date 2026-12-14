// Offline preparation only. No network or Supabase/Cloudflare CLI invocation.
import { readFileSync, writeFileSync, mkdirSync, existsSync, readdirSync, realpathSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { dirname, join, resolve, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { transformSync } from 'esbuild';
import { build } from 'vite';

const root=resolve(dirname(fileURLToPath(import.meta.url)),'../..');
const git=(...args)=>execFileSync('git',args,{cwd:root,encoding:'utf8'}).trim();
const [out,mode]=process.argv.slice(2);
assert.ok(out && ['--simulate','--prepare'].includes(mode) && process.argv.length===4,
  'stage.mjs <new external directory> --simulate|--prepare');
assert.equal(git('branch','--show-current'),'test-order-system');
const head=git('rev-parse','HEAD');
const dir=join(realpathSync(dirname(resolve(out))),basename(resolve(out)));
assert.ok(!dir.startsWith(root+'/') && !existsSync(dir),'Use a fresh directory outside Git');
const demo=mode==='--simulate';
const origin=demo?'https://shop.invalid':process.env.REVIEWED_ORIGIN;
const project=demo?'https://database.invalid':process.env.REVIEWED_API;
const key=demo?'sb_publishable_simulation_only':process.env.REVIEWED_PUBLIC_KEY;
if(!demo){
  assert.ok(process.env.REVIEWED_COMMIT===head,'Reviewed SHA must match checkout');
  assert.ok(/^https:\/\/[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(origin) && new URL(origin).origin===origin);
  assert.ok(/^https:\/\/[a-z]{20}\.supabase\.co$/.test(project));
  assert.ok(!origin.includes('test-order-system') && !project.includes('wtmzmlwoislumwxrffuj'));
  assert.ok(/^sb_publishable_[a-zA-Z0-9_-]{20,}$/.test(key),'Require a publishable browser key');
}
assert.equal(git('status','--porcelain','--','src','public','supabase/functions','index.html','package.json','package-lock.json','vite.config.js'),'','Use clean application sources');
for(const f of ['.env','.env.local','.env.production','.env.production.local'])assert.ok(!existsSync(join(root,f)),'Use an isolated clean checkout without .env files');
mkdirSync(dir,{mode:0o700});
const names=['create-order-326','get-chat-image-url','send-chat-image','staff-accounts','upload-payment-slip'];
const hashes=[];
function write(name,contents){
  const file=join(dir,name);
  mkdirSync(dirname(file),{recursive:true,mode:0o700});
  writeFileSync(file,contents,{flag:'wx',mode:0o600});
}
for(const name of names){
  const path='supabase/functions/'+name+'/index.ts';
  let source=readFileSync(join(root,path),'utf8');
  if(name==='staff-accounts'){
    source=source.replace('https://test-order-system.mala-tang.pages.dev',origin)
      .replace('https://wtmzmlwoislumwxrffuj.supabase.co',project);
    assert.ok(source.includes("url!=='"+project+"'") && source.includes("get('origin')!==preview"));
  }else{
    const rule=/function allowedOrigin\([^)]*\)(?:: boolean)?\s*\{[^{}]*\}/g;
    assert.equal(source.match(rule)?.length,1);
    source=source.replace('const SITE = "https://mala-tang.pages.dev";','')
      .replace(rule,'function allowedOrigin(origin: string): boolean { return origin === '+JSON.stringify(origin)+'; }');
  }
  assert.ok(source.includes(origin) && !/test-order-system|wtmzmlwoislumwxrffuj|\.mala-tang\\/.test(source));
  transformSync(source,{loader:'ts',format:'esm'});
  write(path,source);
}
const web=join(dir,'web');
// Compile into a new local directory, never the branch's dist or a hosted site.
const previous=process.env.CF_PAGES_BRANCH;
try{
  delete process.env.CF_PAGES_BRANCH;
  await build({root,envFile:false,logLevel:'error',define:{
    'import.meta.env.VITE_SUPABASE_URL':JSON.stringify(project),
    'import.meta.env.VITE_SUPABASE_ANON_KEY':JSON.stringify(key)
  },build:{outDir:web,emptyOutDir:false}});
}finally{if(previous!==undefined)process.env.CF_PAGES_BRANCH=previous}
const js=readdirSync(join(web,'assets')).filter(f=>f.endsWith('.js')).map(f=>readFileSync(join(web,'assets',f),'utf8')).join('');
assert.ok(js.includes(project) && js.includes(key) && !js.includes('wtmzmlwoislumwxrffuj') && !/sb_secret_[a-zA-Z0-9_-]{10,}/.test(js),'Unexpected browser target');
assert.ok(!existsSync(join(web,'check-334.html')) && !existsSync(join(web,'preview-version.json')));
write('release.json',JSON.stringify({head,simulation:demo,origin,project,functions:names},null,2)+'\n');
function collect(folder=''){
  for(const entry of readdirSync(join(dir,folder),{withFileTypes:true})){
    const path=join(folder,entry.name);
    if(entry.isDirectory())collect(path);
    else hashes.push(createHash('sha256').update(readFileSync(join(dir,path))).digest('hex')+'  '+path);
  }
}
collect();
write('SHA256SUMS',hashes.sort().join('\n')+'\n');
console.log('Offline package only',head,mode,hashes.length,'files');
