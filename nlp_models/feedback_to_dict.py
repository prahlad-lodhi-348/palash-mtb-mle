import argparse, csv, json, os, shutil
from collections import defaultdict

ap = argparse.ArgumentParser(description='Merge reviewer feedback into the dictionary')
ap.add_argument('files', nargs='+', help='feedback.jsonl files, one or more reviewers')
ap.add_argument('--min', type=int, default=2,
                help='distinct reviewers that must agree (default 2)')
ap.add_argument('--trusted', default='',
                help='comma separated reviewer names accepted on their own')
a = ap.parse_args()
trusted = {n.strip().lower() for n in a.trusted.split(',') if n.strip()}


DST = 'android_app/assets/dictionaries/hindi_santhali_500.csv'
PENDING = os.path.expanduser('~/Desktop/feedback_pending.csv')
shutil.copy(DST, '/tmp/hindi_santhali_before_feedback.csv')


# latest entry per (sentence, reviewer)
latest = {}
for path in a.files:
    for line in open(os.path.expanduser(path), encoding='utf-8'):
        line = line.strip()
        if not line:
            continue
        m = json.loads(line)
        key = ' '.join(m['hindi'].split())
        who = (m.get('reviewer') or 'unknown').strip().lower()
        prev = latest.get((key, who))
        if prev is None or m['ts'] >= prev['ts']:
            latest[(key, who)] = m
   


cands = defaultdict(lambda: defaultdict(set))  # sentence -> santhali -> reviewers
wrong = defaultdict(set)                       # sentence -> reviewers who said wrong
for (key, who), m in latest.items():
    v = m['verdict']
    if v == 'ok':
        sat = m['model'].strip()
    elif v == 'corrected':
        sat = m['corrected'].strip()
    elif v == 'wrong':
        wrong[key].add(who)
        continue
    else:
        continue
    if sat:
        cands[key][sat].add(who)



accepted, pending = {}, []
for key, opts in cands.items():
    ranked = sorted(opts.items(), key=lambda kv: -len(kv[1]))
    best, who = ranked[0]
    tie = len(ranked) > 1 and len(ranked[1][1]) == len(who)
    enough = len(who) >= a.min or bool(who & trusted)
    others = ' | '.join('%s (%s)' % (s, ','.join(sorted(r))) for s, r in ranked[1:])
    if tie:
        pending.append([key, best, ','.join(sorted(who)), 'CONFLICT: reviewers disagree', others])
    elif not enough:
        pending.append([key, best, ','.join(sorted(who)),
                        'only %d reviewer(s), need %d' % (len(who), a.min), others])
    else:
        accepted[key] = best
for key, who in wrong.items():
    if key not in cands:
        pending.append([key, '', ','.join(sorted(who)), 'marked wrong, no correct version', ''])



rows = list(csv.reader(open(DST, encoding='utf-8')))
header, body = rows[0], rows[1:]
index = {r[0]: i for i, r in enumerate(body) if r}
added = updated = skipped = 0
for key, sat in accepted.items():
    if ',' in key or ',' in sat:
        skipped += 1  # the app's simple CSV reader cannot handle commas
        continue
    if key in index:
        row = body[index[key]]
        if row[2] != sat:
            row[2], row[3] = sat, '1.0'
            updated += 1
    else:
        body.append([key, '', sat, '1.0'])
        added += 1



with open(DST, 'w', encoding='utf-8', newline='') as f:
    w = csv.writer(f)
    w.writerow(header)
    w.writerows(body)
with open(PENDING, 'w', encoding='utf-8', newline='') as f:
    w = csv.writer(f)
    w.writerow(['hindi', 'best_santhali', 'reviewers', 'reason', 'other_versions'])
    w.writerows(pending)
print('added', added, '| updated', updated, '| skipped (comma)', skipped,
      '| pending for you to check', len(pending), '| total rows', len(body))
print('pending list:', PENDING)
