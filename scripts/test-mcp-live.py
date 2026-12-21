#!/usr/bin/env python3
"""Smoke-test every read-only MCP tool against the user's real Hub database.
Prints counts only; does not save calendar titles, app names, or health readings.
"""
import datetime as dt
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys

binary = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / 'Applications/Alignment Hub.app/Contents/MacOS/AlignmentMCP'
directory = Path(os.environ.get('ALIGNMENT_HUB_DIR', str(Path.home() / 'Library/Application Support/Alignment Hub')))
db = sqlite3.connect((directory / 'hub.sqlite').as_uri() + '?mode=ro', uri=True)
latest = db.execute('SELECT MAX(end) FROM session').fetchone()[0]
assert latest, 'No real usage data to test'
end = dt.datetime.fromtimestamp(latest).date()
start = end - dt.timedelta(days=13)
span = {'start': str(start), 'end': str(end)}
sleep_day = db.execute('SELECT MAX(day) FROM health WHERE sleep_hours IS NOT NULL').fetchone()[0]
assert sleep_day, 'No real sleep data to test'
day = min(end, dt.date.fromisoformat(sleep_day))
arguments = {
    'get_status': {}, 'get_goals': {}, 'get_day': {'date': str(day)},
    'query_range': span, 'top_apps': {**span, 'limit': 200},
    'app_timeline': {'start': f'{day}T00:00', 'end': f'{day + dt.timedelta(days=1)}T00:00', 'min_minutes': 0},
    'compare_goals_to_actual': span, 'get_sleep': {'start': sleep_day, 'end': sleep_day},
    'get_calendar': span, 'usage_by_category': span, 'hourly_summary': {'date': str(day)},
    'summary_14_days': {'end': str(end)},
}
requests = [
    {'jsonrpc':'2.0','id':1,'method':'initialize','params':{'protocolVersion':'2025-11-25','capabilities':{},'clientInfo':{'name':'alignment-live-test','version':'1'}}},
    {'jsonrpc':'2.0','method':'notifications/initialized'},
    {'jsonrpc':'2.0','id':2,'method':'tools/list'},
]
for i, (name, args) in enumerate(arguments.items(), 3):
    requests.append({'jsonrpc':'2.0','id':i,'method':'tools/call','params':{'name':name,'arguments':args}})
# Invalid on purpose, so the real data is never written to.
requests.append({'jsonrpc':'2.0','id':99,'method':'tools/call','params':{'name':'save_goal','arguments':{'minutes':1}}})
writes = {'save_goal', 'delete_goal', 'propose_block'}
proc = subprocess.run([str(binary.resolve())], input=''.join(json.dumps(r)+'\n' for r in requests), text=True, capture_output=True, timeout=120)
assert proc.returncode == 0, proc.stderr
replies = {r['id']:r for r in map(json.loads, proc.stdout.splitlines())}
tools = replies[2]['result']['tools']
assert {t['name'] for t in tools} == set(arguments) | writes
assert all(t['annotations']['readOnlyHint'] == (t['name'] not in writes) for t in tools)
results = {}
for i, name in enumerate(arguments, 3):
    reply = replies[i]['result']
    assert not reply.get('isError'), (name, reply)
    results[name] = json.loads(reply['content'][0]['text'])
    print('PASS', name, {k:len(v) for k,v in results[name].items() if isinstance(v,list)})
assert replies[99]['result']['isError'], 'An invalid goal was accepted'
expected_sleep = db.execute('SELECT sleep_hours FROM health WHERE day=?',(sleep_day,)).fetchone()[0]
assert abs(results['get_sleep']['days'][0]['sleep_hours'] - expected_sleep) < 1e-8
assert len(results['summary_14_days']['days']) == 14
assert len(results['query_range']['days']) == 14
start_stamp = dt.datetime.combine(start, dt.time()).timestamp()
end_stamp = dt.datetime.combine(end + dt.timedelta(days=1),dt.time()).timestamp()
expected_events = {row[0] for row in db.execute('SELECT id FROM event WHERE start < ? AND end > ?', (end_stamp,start_stamp))}
assert expected_events, 'No calendar records in test range'
assert {e['id'] for e in results['get_calendar']['events']} == expected_events
assert results['top_apps']['apps'] and results['app_timeline']['sessions']
assert any(c['mac_minutes'] > 0 for c in results['usage_by_category']['categories'])
assert any(c['iphone_minutes'] > 0 for c in results['usage_by_category']['categories'])
assert results['get_day']['free_minutes'] is not None
hourly = results['hourly_summary']['hours']
assert abs(sum(h['free_minutes'] or 0 for h in hourly) - results['get_day']['free_minutes']) <= 2
assert all(0 <= h['free_minutes'] <= h['elapsed_minutes'] + 0.1 for h in hourly if h['free_minutes'] is not None)
print('PASS real SQLite sleep/calendar values, usage on both devices, hourly/daily free time, 14-day bounds, and a refused invalid write')
