"""Prepare a reviewed subset offline. This tool never opens a database connection."""
import argparse
import csv
from hashlib import sha256
from pathlib import Path
import subprocess
from prepare import HERE, ROOT, collect


def rows(path):
    with path.open(encoding='utf-8-sig',newline='') as fp:
        return list(csv.DictReader(fp))


def review(ledger):
    files=collect()
    history=rows(ledger)
    extra=rows(HERE/'prerequisites.csv')
    items=[]
    for step in rows(HERE/'migrations.csv'):
        v=step['version']
        for e in extra:
            if e['before']==v:
                name=Path(e['source']).name
                items.append(('prerequisites/'+name,e['sha256']))
        items.append((f"reference/{v}_{step['name']}.sql",step['sha256']))
    result=[]
    for path,digest in items:
        version,name=Path(path).stem.split('_',1)
        exact=[h for h in history if h['sha256']==digest]
        conflicts=[h for h in history if (h['version']==version or h['name']==name) and h['sha256']!=digest]
        action='CONFLICT' if conflicts or len(exact)>1 else 'PRESENT' if exact else 'REVIEW'
        result.append([path,digest,action,''])
    return result,files


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ledger',type=Path)
    parser.add_argument('out',type=Path)
    parser.add_argument('--decisions',type=Path)
    parser.add_argument('--reviewed-commit')
    parser.add_argument('--verify',action='store_true',help='verify the reviewed subset offline without writing files')
    args=parser.parse_args()
    if args.verify and (not args.decisions or args.out.is_symlink()):
        parser.error('Verification requires decisions and a non-symlink output path')
    target=args.out.resolve()
    if target.is_relative_to(ROOT) or (target.exists() and not args.verify):
        parser.error('New external path required')
    manifest,files=review(args.ledger)
    if not args.decisions:
        with target.open('x',encoding='utf-8',newline='') as fp:
            w=csv.writer(fp)
            w.writerow(['path','sha256','status','decision'])
            w.writerows(manifest)
        print('Review only. Check target structure and all historical changes independently.')
        return
    head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    if args.reviewed_commit!=head:
        parser.error('Expected approved commit')
    choices=rows(args.decisions)
    if len(choices)!=len(manifest):
        parser.error('Incomplete review')
    selected=[]
    for (path,digest,status,_),entry in zip(manifest,choices):
        if [entry[k] for k in ('path','sha256','status')]!=[path,digest,status]:
            parser.error('Changed review input')
        decision=entry['decision']
        if decision=='SKIP':
            continue
        if status!='REVIEW' or decision!='APPLY':
            parser.error('Unresolved or duplicate migration '+path)
        selected.append(path)
    if args.verify:
        # sha256sum -c by itself permits unlisted files. Recreate the exact
        # ordered manifest from the reviewed choices, including the no-op case.
        if not selected:
            if target.exists():
                parser.error('Unexpected output for empty selection')
            print('Verified empty selection. No SQL to run.')
            return
        expected={f'{i:03}_{Path(path).name}':files[path] for i,path in enumerate(selected,1)}
        sums=''.join(sha256(data).hexdigest()+'  '+name+'\n' for name,data in expected.items())
        expected['SHA256SUMS']=sums.encode('ascii')
        if not target.is_dir() or {p.name for p in target.iterdir()}!=set(expected):
            parser.error('Missing or extra files in migration subset')
        for name,data in expected.items():
            p=target/name
            if p.is_symlink() or not p.is_file() or p.read_bytes()!=data:
                parser.error('Changed migration subset: '+name)
        print('Verified exact reviewed subset',len(selected),'files. No deployment performed.')
        return
    if not selected:
        print('No changes selected. No output created.')
        return
    target.mkdir(mode=0o700)
    for i,path in enumerate(selected,1):
        name=f'{i:03}_{Path(path).name}'
        (target/name).write_bytes(files[path])
    checks=''.join(sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in sorted(target.glob('*.sql')))
    (target/'SHA256SUMS').write_text(checks)
    print('Review offline only',head,len(selected),'files. No deployment performed.')


if __name__=='__main__':
    main()
