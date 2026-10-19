#!/usr/bin/env python3
"""Recompute the selected-span counts from the published model responses."""
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent


def norm(text):
    return ' '.join(re.findall(r'[a-z0-9]+', text.casefold()))


def titles(name):
    response = json.loads((ROOT / 'evidence/responses' / (name + '.json')).read_text())
    result = json.loads(response['choices'][0]['message']['content'])
    # Preserve malformed structure in the evidence; skip non-object array items.
    return [b['title'] for shelf in result.get('shelves', []) if isinstance(shelf, dict)
            for b in shelf.get('books', [])]


def main():
    reference = json.loads((ROOT / 'evidence/ocr-adjudication.json').read_text())
    groups = {'full': titles('full_ocr'), 'crops': sum(
        [titles(n) for n in ['upper_left', 'upper_right', 'lower_left', 'lower_right']], [])}
    scores = {}
    for name, candidates in groups.items():
        coverage = exact = 0
        for row in reference['rows']:
            target = norm(row['reference'])
            hits = [norm(c) for c in candidates if (' ' + target + ' ') in (' ' + norm(c) + ' ')]
            if target == 'rehabilitation':
                hits = [h for h in hits if h.startswith('rehabilitation')]
            coverage += bool(hits)
            exact += target in hits
        scores[name] = {'span_hit': coverage, 'exact_field': exact}
    result = {'denominator': len(reference['rows']), 'scores': scores}
    print(json.dumps(result, indent=2))
    if scores != reference['scores']:
        raise SystemExit('Recomputed counts differ from published adjudication')


if __name__ == '__main__':
    main()
