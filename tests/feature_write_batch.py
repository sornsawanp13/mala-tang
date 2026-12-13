"""Test-project-only write checks. Keep response bodies and session data out of logs."""
import os
import sys
import httpx
from live_role_batch import API, PREVIEW, key, login, request

CONFIG = {
    'sales_configuration': 'show_images',
    'sauce_settings': 'is_enabled',
    'payment_configuration': 'cash_enabled',
    'shop_settings': 'chat_enabled',
}


def run(role):
    assert API == 'https://wtmzmlwoislumwxrffuj.supabase.co'
    assert PREVIEW == 'https://test-order-system.mala-tang.pages.dev'
    assert role in {'anon', 'ownerA', 'pos', 'kitchen', 'delivery'}
    owner = role == 'ownerA'
    token = None if role == 'anon' else login(role)
    results = []

    def check(label, success, response):
        if not success:
            code = None
            if response.is_error and 'json' in response.headers.get('content-type', ''):
                code = response.json().get('code')
            raise RuntimeError((role, label, response.status_code, code))
        results.append(label)

    try:
        headers = {'apikey': key, 'origin': PREVIEW, 'user-agent': 'MalaTang-QA/1.0'}
        if token:
            headers['authorization'] = 'Bearer ' + token
        with httpx.Client(base_url=API + '/rest/v1/', headers=headers,
                          proxy=os.environ.get('HTTPS_PROXY'), timeout=25) as db:
            def read():
                r = db.post('rpc/read_shop_features', json={})
                r.raise_for_status()
                return r.json()

            def save(previous, **patch):
                return db.post('rpc/save_shop_features', json={'p_old': previous, 'p_new': patch})

            def denied(r):
                return r.status_code in (401, 403) and r.json().get('code') == '42501'

            flags = read()
            for table, column in CONFIG.items():
                # No-op value and compare filter protect concurrent edits. Only request the row key.
                value = flags[column]
                assert isinstance(value, bool)
                r = db.patch(table, params={'id': 'eq.1', column: 'eq.' + str(value).lower(),
                             'select': 'id'}, headers={'Prefer': 'return=representation'},
                             json={column: value})
                allowed = r.status_code == 200 and r.json() == [{'id': 1}]
                blocked = denied(r) or (r.status_code == 200 and r.json() == [])
                check(table, allowed if owner else blocked, r)
            if owner:
                channels = db.post('rpc/read_payment_channels', json={}).raise_for_status().json()
                assert flags['cash_enabled'] and flags['pos_enabled'] and flags['qr_enabled']
                assert not channels['pos_qr_enabled']
                try:
                    r = save(flags, cash_enabled=False)
                    check('no receiver', r.status_code == 400 and r.json().get('code') == 'PT400', r)
                finally:
                    if read() == {**flags, 'cash_enabled': False}:
                        save({**flags, 'cash_enabled': False}, cash_enabled=True).raise_for_status()
                changed = {**flags, 'show_images': not flags['show_images']}
                try:
                    r = save(flags, show_images=changed['show_images'])
                    check('change', r.status_code == 200 and r.json() == changed and read() == changed, r)
                    r = save(flags, show_images=flags['show_images'])
                    check('stale', r.status_code == 400 and r.json().get('code') == 'P0001'
                          and read() == changed, r)
                finally:
                    latest = read()
                    if latest['show_images'] == changed['show_images']:
                        r = save(latest, show_images=flags['show_images'])
                        check('restore', r.status_code == 200 and read() == flags, r)
            else:
                r = save(flags, show_images=flags['show_images'])
                check('settings RPC', denied(r), r)
            assert read() == flags
    finally:
        if token:
            assert request('/auth/v1/logout?scope=local', {}, token)[0] == 204
    print(role, len(results), 'checks, original switches verified')


if __name__ == '__main__':
    run(sys.argv[1])
