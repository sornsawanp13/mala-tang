import test from 'node:test';
import assert from 'node:assert/strict';
import {featureImpact} from '../src/featureImpact.mjs';

const labels={chat_enabled:'แชท',chat_images:'ภาพ',chat_alerts:'แจ้งเตือน'};
test('reviews only newly affected dependencies and retains their settings',()=>{
  const original={chat_enabled:true,chat_images:true,chat_alerts:false};
  const draft={...original,chat_enabled:false};
  assert.deepEqual(featureImpact(original,original,labels),[]);
  const messages=featureImpact(original,draft,labels);
  assert.equal(messages.length,1);
  assert.match(messages[0],/ภาพ/);
  assert.doesNotMatch(messages[0],/แจ้งเตือน/);
  assert.equal(draft.chat_images,true);
});
test('warns before removing fees and zone boundaries on active delivery',()=>{
  const original={delivery_enabled:true,zone_limits:true,charge_delivery:true};
  const draft={...original,zone_limits:false,charge_delivery:false};
  assert.equal(featureImpact(original,draft,labels).length,2);
});
