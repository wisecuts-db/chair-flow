#!/usr/bin/env python3
"""Read-only: show the latest builds Apple has for ShopBoss and their state."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ios_credentials import Apple  # noqa: E402

apple = Apple(open(os.environ['ASC_KEY_PATH'], 'rb').read(), os.environ['ASC_KEY_ID'], os.environ['ASC_ISSUER_ID'])
apple.individual = False
app = os.environ['APP_ID']
b = apple.call('GET', f'/builds?filter[app]={app}&sort=-uploadedDate&limit=6&include=buildBetaDetail')
details = {x['id']: x['attributes'] for x in b.get('included', []) if x['type'] == 'buildBetaDetails'}
for x in b.get('data', []):
    a = x['attributes']
    bd = details.get((x.get('relationships', {}).get('buildBetaDetail', {}).get('data') or {}).get('id'), {})
    print(f"build {a.get('version')}: {a.get('processingState')} uploaded {a.get('uploadedDate')} "
          f"internal={bd.get('internalBuildState')} external={bd.get('externalBuildState')}")

# Tester groups: who is in each and which recent builds they can install
g = apple.call('GET', f'/apps/{app}/betaGroups?limit=20')
for grp in g.get('data', []):
    ga = grp['attributes']
    gb = apple.call('GET', f"/betaGroups/{grp['id']}/builds?limit=50&fields[builds]=version")
    gt = apple.call('GET', f"/betaGroups/{grp['id']}/betaTesters?limit=20&fields[betaTesters]=email,state")
    builds = ','.join(sorted((x['attributes']['version'] for x in gb.get('data', [])), key=lambda v: -int(v) if v.isdigit() else 0)[:5])
    testers = ', '.join(f"{t['attributes'].get('email')}({t['attributes'].get('state')})" for t in gt.get('data', []))
    print(f"group {grp['id'][:8]} {ga.get('name')}: internal={ga.get('isInternalGroup')} all_builds={ga.get('hasAccessToAllBuilds')} "
          f"public_link={ga.get('publicLinkEnabled')} builds=[{builds}] testers=[{testers}]")
