# Repository contents

This repo excludes local model/cache/build trees to keep it portable:
- Excluded: `.venv/`, `hf-cache/`, `vllm/`
- Included: run scripts, env/report files, and key compiled vLLM artifacts under `artifacts/`

vLLM local source commit used during build (from local clone at build time):

7a6ebcbfcf2e74876d8493903d444625cd221e7e

## Published evaluations

- [Nemotron 3.5 Super VL bookshelf case study — 19 October 2026](reports/2026-10-19-nemotron35-vl-bookshelf/): English report, exact prompts and model outputs, auditable scoring, replay scripts, and an English poster. Full-image and four-crop results are compared with explicit single-image and metric limitations.
