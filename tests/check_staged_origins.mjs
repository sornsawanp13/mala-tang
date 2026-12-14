// Test only an offline simulated package. No real HTTP connection, token or API.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runInNewContext } from 'node:vm';
import { transformSync } from 'esbuild';
const dir=process.argv[2];
const info=JSON.parse(readFileSync(join(dir,'release.json')));
assert.equal(info.simulation,true);
assert.equal(info.origin,'https://shop.invalid');
assert.equal(info.functions.length,5);
for(const name of info.functions){
  assert.match(name,/^[a-z0-9-]+$/);
  const ts=readFileSync(join(dir,'supabase/functions',name,'index.ts'),'utf8');
  const js=transformSync(ts,{loader:'ts',format:'cjs'}).code;
  let handler;
  const context={Deno:{serve:f=>{handler=f}},Response,TextEncoder,TextDecoder,Request,Headers,
    require:id=>{assert.match(id,/^npm:@supabase\/supabase-js@/);return {}}};
  runInNewContext(js,context,{timeout:2000});
  for(const origin of [info.origin,'https://unapproved.invalid','https://shop.invalid.other.invalid','']){
    const res=await handler(new Request('https://database.invalid',{method:'OPTIONS',headers:{origin}}));
    if(origin===info.origin){
      assert.ok(res.ok);
      assert.equal(res.headers.get('Access-Control-Allow-Origin'),origin);
    }else assert.equal(res.status,403);
  }
  console.log('PASS simulated OPTIONS',name);
}
