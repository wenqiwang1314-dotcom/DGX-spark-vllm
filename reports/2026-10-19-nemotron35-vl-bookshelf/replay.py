#!/usr/bin/env python3
"""Replay six independent requests against an explicitly selected existing API."""
import argparse
import base64
import json
from pathlib import Path
import time
import urllib.request

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--base-url', required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--model', default='nemotron-3.5-super-vl')
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    for name in ['full_ocr', 'grounding', 'upper_left', 'upper_right', 'lower_left', 'lower_right']:
        payload = json.loads((ROOT / 'evidence/requests' / (name + '.json')).read_text())
        payload['model'] = args.model
        for item in payload['messages'][0]['content']:
            if item['type'] == 'image_url':
                path = ROOT / item['image_url']['url']
                mime = 'image/png' if path.suffix == '.png' else 'image/jpeg'
                item['image_url']['url'] = 'data:' + mime + ';base64,' + base64.b64encode(path.read_bytes()).decode()
        request = urllib.request.Request(args.base_url.rstrip('/') + '/chat/completions',
            data=json.dumps(payload).encode(), headers={'Content-Type': 'application/json'})
        start = time.monotonic()
        with urllib.request.urlopen(request, timeout=600) as response:
            result = json.load(response)
        elapsed = time.monotonic() - start
        (args.out / (name + '.json')).write_text(json.dumps(
            {'elapsed_s': elapsed, 'response': result}, ensure_ascii=False, indent=2))
        print(name, f'{elapsed:.2f}s', result['choices'][0]['finish_reason'], flush=True)


if __name__ == '__main__':
    main()
