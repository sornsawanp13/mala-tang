import assert from 'node:assert/strict';
import test from 'node:test';
import {notifyChat} from '../src/chatNotification.js';

test('chat uses service worker when available', async () => {
  const calls = [];
  await notifyChat('ร้าน','ข้อความ',{Notification:{permission:'granted'},
    navigator:{serviceWorker:{getRegistration:async()=>({showNotification:(...args)=>calls.push(args)})}}});
  assert.deepEqual(calls,[['ร้าน',{body:'ข้อความ'}]]);
});

test('desktop fallback, denied permission and unsupported devices', async () => {
  const calls = [];
  class Notification {
    static permission='granted';
    constructor(title){calls.push(title);}
  }
  await notifyChat('desktop','body',{Notification});
  Notification.permission='denied';
  await notifyChat('denied','body',{Notification});
  await notifyChat('unsupported','body',{});
  assert.deepEqual(calls,['desktop']);
});

test('notification failure leaves chat polling operational', async () => {
  await notifyChat('ร้าน','ข้อความ',{Notification:{permission:'granted'},
    navigator:{serviceWorker:{getRegistration:async()=>{throw new Error('disabled');}}}});
});
