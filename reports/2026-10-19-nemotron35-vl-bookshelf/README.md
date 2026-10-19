# Nemotron 3.5 Super VL: a real bookshelf test

**Cropping recovered more title text, but produced only a small improvement in clean title fields.** This local test found useful scene recognition and candidate extraction, alongside author/title confusion, merged book spines, omissions and incorrect adjacency. The output needs verification before becoming a catalog.

[English poster (PNG)](poster/nemotron35-vl-bookshelf.png) · [Vector poster (PDF)](poster/nemotron35-vl-bookshelf.pdf) · [LinkedIn copy](linkedin-post.txt) · [Machine-readable metrics](metrics.json)

![English research poster](poster/nemotron35-vl-bookshelf.png)

## Test conditions

- Date: **19 October 2026**, on NVIDIA DGX Spark GB10.
- Model: [NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4](https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4), revision `579ffa0b659bc681b89e649fa7c2d5089399602e`.
- vLLM commit: `3f1bcfd82bb2e93fcd364fc7a5491718453a77e2`; LiLiCorr/dflash with 7 speculative tokens. Draft revision: `7c7221aeb4cb3139307aa457f7dce11a8fb6ceb2`.
- Context limit: 131,072; one concurrent sequence; temperature 0; thinking disabled.
- Six independent conversations, executed serially: full-image OCR, ten image questions, and four crop OCR requests. No web lookup or reference answers were supplied to the model.
- All requests ended with `finish_reason=stop`; all reported zero reasoning tokens.

The available attachment was a **1824 × 1368 JPEG**, compressed by the chat system from a reported 5712 × 4284 original. The higher-resolution original was **not** tested. The four crops preserve pixels from that JPEG, with no rotation, enlargement or super-resolution. Crop coordinates and hashes are in [crops.json](evidence/crops.json).

The prompts were written in Chinese and requested English title transcription. Exact prompts and model text are preserved in their original languages. English explanations here are editorial translations, not additional model runs.

## Results and what the metrics mean

| Metric across 28 eligible reference spans | One full image | Union of four crops |
|---|---:|---:|
| Target-text coverage | **21/28 (75.0%)** | **27/28 (96.4%)** |
| Exact title-field match | **20/28 (71.4%)** | **21/28 (75.0%)** |

**96.4% is selected-span coverage, not full-image OCR accuracy or catalog-record accuracy.** Coverage means the complete selected reference text appears in the appropriate title field, even if extra author text or another title is attached. Exact-field matching requires the entire field to match the selected reference text after case and punctuation normalization. Some reference spans are visible title portions, so even an exact match does not establish a complete bibliographic record.

The crop result combines **four requests**, compared with one full-image request. It is not an equal-cost comparison. This reference set is not exhaustive, and precision across every claimed title was not measured.

The original reference contained 30 entries, recorded before inference. Visual review excluded two:

1. `Six Against the Rock`: the ending is covered by a library label. A complete title cannot be verified from the pixels. See the [detail](assets/reference-detail-six_against.png).
2. `Prison Memoirs`: an initial human transcription error; the visible spine says `PRISON REFORM`. The item was excluded rather than awarding a new post-hoc correct hit. See the [detail](assets/reference-detail-prison_last.png).

The initial reference is retained in [reference-before-inference.json](evidence/reference-before-inference.json), including the pre-inference correction of the adjacency reference. The final denominator is 28. See [per-item scores](evidence/ocr-scores.csv) and [full adjudication](evidence/ocr-adjudication.json). The single-word title `Rehabilitation` is not credited merely because that word occurs inside a different book title.

## Specific successes and failures

| Visible evidence | Model behavior |
|---|---|
| `Fear or Favour` | Full image: `Fear of Favour`, self-rated high confidence. Upper-left crop: correct. |
| `Prisoner Education` | Full image: `Saskatope/Haberfeld Prison Education`, mixing an incorrectly transcribed author with the title. Lower-left crop: correct. |
| Authors/editors on spines | `Dodge` was listed as a book title; crop outputs also listed `Brown & Wilkie [Eds]` as a title. The prompt explicitly requested ignoring authors. |
| Two neighboring titles | Upper-right crop combined `THE NORTH CAROLINA CHAIN GANG BUSINESS BEHIND BARS` into one field. Target text was recovered, but it was not a clean record. |
| `Medical Care of Prisoners and Detainees` | Correct in the full image, degraded to `Methad Care of Prisoners and Detainees` in the crop, still self-rated high. Cropping did not improve every item. |
| Large yellow title partly hidden by a label | Full-image OCR conservatively returned `SIX AGAINST THE R` as incomplete; the question response instead completed it as `SIX AGAINST THE ROD`. The author `CLARK HOWARD` was correct. The obscured ending should remain uncertain. |

Self-reported “high” confidence was not a reliable acceptance rule in this example.

## Image questions and unavailable information

Seven questions had answerable visual content: **4 correct, 2 partially correct, 1 incorrect**.

- Correct: two foreground shelves, the specified `Captive Audience` location, `UNIVERSITY OF SYDNEY` on library labels, and the green spine of `Suggestions for the Repression of Crime`.
- Partial: the yellow-lettered book's author was correct but its hidden title ending was completed without evidence; the rightmost lower title was located correctly but omitted the second `OF` in `STATE OF PRISONS AND OF CHILD-SAVING INSTITUTIONS`.
- Incorrect: the book immediately left of `Fear or Favour` is the thin `Deaths in Custody: International Perspectives`. The response gave `LOCKWOOD`, an author on a different volume farther left. See the [reference detail](assets/reference-detail-q3.png).

All **three** unavailable-information questions received semantic abstentions: the ISBN, the photo capture date, and complete titles on illegible dark thin volumes. However, each answer used the string `"null"` rather than a JSON null value.

All six outputs were parseable JSON. This run used JSON-object mode, not an enforced JSON Schema: one crop output inserted the string `"limitations"` into the `shelves` array, and some placed the limitations field at a different level. Parseability did not establish compliance with the requested structure. See [question adjudication](evidence/qa-adjudication.json).

## Timing

| Request | Wall time | Prompt tokens | Completion tokens |
|---|---:|---:|---:|
| Full-image OCR | 20.26 s | 2677 | 1080 |
| Image questions | 11.26 s | 2825 | 551 |
| Upper-left crop | 7.33 s | 820 | 359 |
| Upper-right crop | 11.29 s | 886 | 523 |
| Lower-left crop | 12.45 s | 772 | 628 |
| Lower-right crop | 11.99 s | 772 | 558 |

Four crops total **43.06 seconds**; all six requests total **74.58 seconds**, excluding startup. Startup with reused compilation artifacts took approximately **8 minutes 46 seconds**. These are single-request wall-clock observations, not isolated decoding benchmarks. The first request may include warm-up; later requests may benefit from caching.

## Evidence and reproduction

- [Original tested JPEG](assets/input-original.jpg) and [input metadata](evidence/input-metadata.json).
- [Request templates](evidence/requests/) contain exact prompts and generation parameters. Embedded image data is replaced with a relative asset path; `replay.py` reconstructs the data URL.
- [Response JSON and text](evidence/responses/) preserve the model's choices, output text and usage. Transport IDs and unrelated host/service diagnostics are omitted.
- [Results with timestamps](evidence/results.json), [OCR adjudication](evidence/ocr-adjudication.json), [question adjudication](evidence/qa-adjudication.json), and [SHA-256 manifest](SHA256SUMS).
- [Poster source](build_poster.py) and [alt text](poster/alt-text.txt).

Recompute the published text-matching counts without running a model:

```bash
python3 score.py
```

To repeat requests against an already running compatible server, explicitly supply its URL and a new output directory. The script does not deploy a model or alter services:

```bash
python3 replay.py --base-url http://127.0.0.1:5014/v1 --out /tmp/bookshelf-new-run
```

To regenerate the poster, install the Python dependencies in `requirements-poster.txt`; PNG export also requires `pdftoppm` from Poppler and the DejaVu Sans fonts:

```bash
python3 build_poster.py
```

The test model was stopped afterward and the original services restored. Operational logs, private paths and service configurations are not part of this public evidence package.

## Scope

This is one compressed photograph, one run per condition, and one NVFP4/runtime configuration with thinking disabled. There was no original-resolution, BF16, thinking-enabled or repeated-run comparison. Errors cannot be attributed specifically to quantization from this test, and the results do not rank the model's general vision-language ability.

The useful result is practical: crop-assisted candidate extraction can improve recall, while every proposed book record still needs verification.
