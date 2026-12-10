#!/usr/bin/env python3
"""Reconstruct the pinned test input from this repository, without network access.

This is a CI fixture builder, not a production migration. It only writes a new,
empty public directory and verifies both source and result Git blob identities.
"""
from pathlib import Path
import hashlib
import json
import sys

SOURCE_BLOB = '28f5f07bfddd871ee1674ada9b6bab9f0c72223d'
RESULT_BLOB = 'e186aaa75c9d86985feea9c91bb3dbd38026d708'


def blob(data):
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()


def main():
    if len(sys.argv) != 3:
        raise SystemExit('Usage: prepare_ci_baseline.py DEVELOPMENT_INDEX EMPTY_PUBLIC_DIR')
    source = Path(sys.argv[1]).read_bytes()
    destination = Path(sys.argv[2])
    fixture = json.loads(Path(__file__).with_name('ci-production-baseline.json').read_text())
    if blob(source) != SOURCE_BLOB or fixture['development_index_blob'] != SOURCE_BLOB:
        raise SystemExit('Development HTML changed: review the fixture against the pinned production source.')
    if fixture['expected_index_blob'] != RESULT_BLOB:
        raise SystemExit('Unexpected fixture target.')
    if destination.exists() and any(destination.iterdir()):
        raise SystemExit('Destination must be empty; this script does not modify an existing site.')
    text = source.decode('utf-8')
    previous_end = 0
    for edit in fixture['edits']:
        start, end = edit['start'], edit['end']
        if not isinstance(start, int) or not isinstance(end, int) or not previous_end <= start <= end <= len(text):
            raise SystemExit('Invalid or overlapping fixture edit.')
        previous_end = end
    for edit in reversed(fixture['edits']):
        text = text[:edit['start']] + edit['text'] + text[edit['end']:]
    result = text.encode('utf-8')
    if blob(result) != RESULT_BLOB:
        raise SystemExit('Reconstructed source does not match the verified Git blob.')
    destination.mkdir(parents=True, exist_ok=True)
    (destination / 'index.html').write_bytes(result)
    (destination / '_headers').write_bytes(fixture['headers'].encode('utf-8'))
    (destination / 'sitemap.xml').write_bytes(fixture['sitemap'].encode('utf-8'))
    print('Pinned CI baseline reconstructed:', RESULT_BLOB)


if __name__ == '__main__':
    main()
