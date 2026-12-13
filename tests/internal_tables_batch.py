"""The browser must have no direct table access, even with an owner session."""
from concurrent.futures import ThreadPoolExecutor
import sys
from live_role_batch import login, request
from public_visibility_batch import TABLES

INTERNAL = {'order_request_limits', 'order_v5_requests', 'pos_display_sessions',
            'pos_qr_sales', 'staff_login_limits', 'staff_session_revocations'}


def run(role):
    assert role in ('anon', 'ownerA')
    token = None if role == 'anon' else login(role)
    try:
        def check(item):
            table, column = item
            status, result = request(f'/rest/v1/{table}?select={column}&limit=1', token=token)
            assert status in (401, 403) and result.get('code') == '42501', (role, table, status)
            return table
        cases = [spec.split() for spec in TABLES if spec.split()[0] in INTERNAL]
        with ThreadPoolExecutor(3) as pool:
            assert set(pool.map(check, cases)) == INTERNAL
        print(role, len(INTERNAL), 'internal tables denied')
    finally:
        if token:
            assert request('/auth/v1/logout?scope=local', {}, token)[0] == 204


if __name__ == '__main__':
    run(sys.argv[1])
