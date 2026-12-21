"""Validate and optionally package an offline reference. No DB or network access."""
import argparse
import csv
import hashlib
from pathlib import Path
import re
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def collect():
    manifest = HERE / 'migrations.csv'
    with manifest.open(encoding='utf-8', newline='') as fp:
        rows = list(csv.DictReader(fp))
    versions = [r['version'] for r in rows]
    if len(rows) != 85 or versions != sorted(set(versions)):
        raise ValueError('Expected 85 unique versions in ledger order')
    result = {'migrations.csv': manifest.read_bytes(), 'README.md': (HERE / 'README.md').read_bytes()}
    for r in rows:
        version, name = r['version'], r['name']
        if not re.fullmatch(r'[0-9]{14}', version) or not re.fullmatch(r'[a-z0-9_]+', name):
            raise ValueError(version)
        path = (ROOT / r['source']).resolve(strict=True)
        if (path.parent not in (ROOT / 'supabase/migrations', HERE / 'history')
                or path.suffix != '.sql' or name.startswith(('qa_', 'bootstrap_'))):
            raise ValueError('Excluded source ' + name)
        body = path.read_text(encoding='utf-8').strip(' \t\n').encode()
        if hashlib.sha256(body).hexdigest() != r['sha256']:
            raise ValueError('Checksum mismatch ' + version)
        result[f'reference/{version}_{name}.sql'] = body
    extra = HERE / 'prerequisites.csv'
    with extra.open(encoding='utf-8', newline='') as fp:
        requirements = list(csv.DictReader(fp))
    if len(requirements) != 2 or len({r['source'] for r in requirements}) != 2:
        raise ValueError('Expected two separate historical prerequisites')
    result['prerequisites.csv'] = extra.read_bytes()
    for row in requirements:
        path = (ROOT / row['source']).resolve(strict=True)
        if (row['before'] not in versions or path.parent != ROOT / 'supabase/migrations'
                or path.suffix != '.sql'):
            raise ValueError('Invalid prerequisite')
        body = path.read_text(encoding='utf-8').strip(' \t\n').encode()
        if hashlib.sha256(body).hexdigest() != row['sha256']:
            raise ValueError('Changed prerequisite ' + path.name)
        result['prerequisites/' + path.name] = body
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, help='new ZIP outside this repository')
    out = parser.parse_args().out
    files = collect()
    print('Verified 85 migration checksums and 2 prerequisites')
    if out:
        if out.suffix != '.zip' or out.resolve().is_relative_to(ROOT):
            parser.error('Choose an external .zip path')
        with zipfile.ZipFile(out, 'x', compression=zipfile.ZIP_DEFLATED) as z:
            for key, data in files.items():
                z.writestr(key, data)
        with zipfile.ZipFile(out) as z:
            if z.testzip() or z.namelist() != list(files) or any(z.read(k) != v for k, v in files.items()):
                raise ValueError('Archive verification failed')
        print('Verified all archive entries')


if __name__ == '__main__':
    main()
