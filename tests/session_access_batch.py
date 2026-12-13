"""Verify the test shop rejects expired sessions. Only aggregate outcomes are printed."""
from concurrent.futures import ThreadPoolExecutor
import os
import sys
import httpx
from live_role_batch import API, PREVIEW, key, login, request

ROLES = {
    'ownerA': 'collect_pos_payments', 'pos': 'collect_pos_payments',
    'kitchen': 'manage_orders', 'delivery': 'deliver_orders',
}


def run(role):
    assert API == 'https://wtmzmlwoislumwxrffuj.supabase.co'
    assert PREVIEW == 'https://test-order-system.mala-tang.pages.dev'
    permission = ROLES[role]
    token = login(role)
    owner = role == 'ownerA'
    headers = {'apikey': key, 'origin': PREVIEW, 'authorization': 'Bearer ' + token,
               'user-agent': 'MalaTang-QA/1.0'}
    signed_out = False
    try:
        with httpx.Client(base_url=API, headers=headers, proxy=os.environ.get('HTTPS_PROXY'),
                          timeout=25) as db:
            def check(case):
                label, path, body, allowed = case
                r = db.get(path) if body is None else db.post(path, json=body)
                if signed_out and r.status_code in (401, 403):
                    return True
                ok = (r.status_code == 400 and not signed_out if label == 'edge'
                      else r.status_code == 200 and allowed(r.json() if r.content else None))
                if not ok:
                    raise RuntimeError((role, label, r.status_code, signed_out))
                return True

            rpc = '/rest/v1/rpc/'
            visible = lambda rows: isinstance(rows, list) and bool(rows) == (not signed_out)
            private_file = lambda rows: isinstance(rows, list) and bool(rows) == (owner and not signed_out)
            tests = [
                ('ready', rpc+'is_staff_account_ready', {}, lambda value: value is (not signed_out)),
                ('owner', rpc+'is_admin', {}, lambda value: value is (owner and not signed_out)),
                ('permission', rpc+'has_permission', {'permission_name': permission},
                 lambda value: value is (not signed_out)),
                ('profile', rpc+'get_my_staff_account', {},
                 lambda value: value is None if signed_out else value.get('is_active') is True),
                ('profile RLS', '/rest/v1/admin_users?select=role&limit=1', None, visible),
                ('edge', '/functions/v1/staff-accounts', {}, None),
            ]
            for bucket in ['payment-slips', 'delivery-proofs']:
                tests.append((bucket, '/storage/v1/object/list/'+bucket, {'prefix': '', 'limit': 1}, private_file))
            with ThreadPoolExecutor(4) as pool:
                assert all(list(pool.map(check, tests)))
                assert request('/auth/v1/logout?scope=local', {}, token)[0] == 204
                signed_out = True
                assert all(list(pool.map(check, tests)))
            print(role, len(tests), 'active and', len(tests), 'signed out')
    finally:
        if not signed_out:
            request('/auth/v1/logout?scope=local', {}, token)


if __name__ == '__main__':
    run(sys.argv[1])
