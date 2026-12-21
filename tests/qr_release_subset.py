"""Local-only checks of the QR migration subset, with no database access."""
import csv
import subprocess
import sys
import tempfile
from pathlib import Path

root=Path(__file__).resolve().parents[1]
kit=root/'release/335'
head=subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip()


def write(path,rows):
    with path.open('w',encoding='utf8',newline='') as f:
        csv.writer(f).writerows(rows)


with tempfile.TemporaryDirectory() as name:
    work=Path(name)
    ledger=work/'history.csv'
    choices=work/'decisions.csv'
    output=work/'delta'
    with (kit/'migrations.csv').open() as f:
        versions=list(csv.DictReader(f))
    target,=[r for r in versions if r['name']=='pickup_qr_slip_status']
    write(ledger,[['version','name','sha256']]+[[r[k] for k in ('version','name','sha256')] for r in versions if r!=target])
    cmd=[sys.executable,'-B',str(kit/'delta.py'),str(ledger)]
    subprocess.run(cmd+[str(choices)],check=True)
    with choices.open() as f:
        rows=list(csv.reader(f))
    pending,=[r for r in rows[1:] if r[0].startswith('reference/'+target['version']+'_')]
    assert len(rows)==len(versions)+3 and pending[2]=='REVIEW'
    for row in rows[1:]:
        row[-1]='SKIP'
    write(choices,rows)
    args=cmd+[str(output),'--decisions',str(choices),'--reviewed-commit',head]

    def verify(expected):
        r=subprocess.run(args+['--verify'],capture_output=True)
        assert (r.returncode==0)==expected, r.stderr

    verify(True)
    pending[-1]='APPLY'
    write(choices,rows)
    verify(False)
    subprocess.run(args,check=True)
    verify(True)
    migration,=output.glob('*.sql')
    original=migration.read_bytes()
    migration.write_bytes(original+b'\n')
    verify(False)
    migration.write_bytes(original)
    verify(True)
    extra=output/'extra.sql'
    extra.write_text('-- fixture')
    verify(False)
    print('PASS empty plan, missing subset, verified QR subset, changed content, restored content, extra file')
