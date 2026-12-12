#!/usr/bin/env python3
"""Add an App Store Connect team member (by Apple ID email) to the internal TestFlight group."""
import os, sys, requests
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ios_credentials import Apple, API  # noqa: E402
from testflight_tester import apple_token  # noqa: E402

apple = Apple(open(os.environ['ASC_KEY_PATH'], 'rb').read(), os.environ['ASC_KEY_ID'], os.environ['ASC_ISSUER_ID'])
apple.individual = False
app = os.environ['APP_ID']
email = os.environ['TESTER_EMAIL'].split(':', 1)[1].strip().lower()
hdr = lambda: {'Authorization': f'Bearer {apple_token(apple)}', 'Content-Type': 'application/json'}

groups = apple.call('GET', f'/apps/{app}/betaGroups?limit=50').get('data', [])
internal = [g for g in groups if g['attributes'].get('isInternalGroup')]
print('Internal groups:', [g['attributes']['name'] for g in internal])

users = apple.call('GET', '/users?limit=50').get('data', [])
print('App Store Connect users:', [(u['attributes'].get('username'), u['attributes'].get('roles')) for u in users])

found = apple.call('GET', f'/betaTesters?filter[email]={email}&limit=5&include=betaGroups').get('data', [])
print('Tester records:', [(t['id'], t['attributes'].get('email'), t['attributes'].get('inviteType'), t['attributes'].get('state'),
                            [x['id'] for x in t.get('relationships', {}).get('betaGroups', {}).get('data', []) or []]) for t in found])
for g in internal:
    if found:
        r = requests.post(API + f"/betaGroups/{g['id']}/relationships/betaTesters", headers=hdr(), timeout=60,
                          json={'data': [{'type': 'betaTesters', 'id': found[0]['id']}]})
    else:
        r = requests.post(API + '/betaTesters', headers=hdr(), timeout=60, json={'data': {
            'type': 'betaTesters', 'attributes': {'email': email, 'firstName': 'Larry', 'lastName': 'White'},
            'relationships': {'betaGroups': {'data': [{'type': 'betaGroups', 'id': g['id']}]}}}})
    print('Add to', g['attributes']['name'], '->', r.status_code, r.text[:400])
    t = apple.call('GET', f"/betaGroups/{g['id']}/betaTesters?limit=50")
    print('  now in group:', [x['attributes'].get('email') for x in t.get('data', [])])
