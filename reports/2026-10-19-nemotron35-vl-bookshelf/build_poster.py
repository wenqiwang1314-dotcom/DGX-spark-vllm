#!/usr/bin/env python3
"""Generate a vector research poster and a 1200 x 1500 PNG from recorded metrics."""
import json
from pathlib import Path
import subprocess

from reportlab.lib.colors import HexColor
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas

ROOT = Path(__file__).resolve().parent
URL = 'https://github.com/wenqiwang1314-dotcom/DGX-spark-vllm/tree/main/reports/2026-10-19-nemotron35-vl-bookshelf'


def main():
    metrics = json.loads((ROOT / 'metrics.json').read_text())
    for name, query in [('Sans', 'DejaVuSans'), ('Bold', 'DejaVu Sans:style=Bold')]:
        path = subprocess.check_output(['fc-match', '-f', '%{file}', query], text=True)
        pdfmetrics.registerFont(TTFont(name, path))
    out = ROOT / 'poster'
    out.mkdir(exist_ok=True)
    pdf = out / 'nemotron35-vl-bookshelf.pdf'
    c = Canvas(str(pdf), pagesize=(600, 750), pageCompression=1)
    c.setTitle('Nemotron 3.5 Super VL: A Real Bookshelf Test')
    c.setAuthor('wenqiwang1314-dotcom')
    bg, panel, white = '#0A1926', '#142A3A', '#F3F6F9'
    muted, blue, mint = '#A8BECE', '#91B2FF', '#51E0BC'

    def rect(x, y, w, h, color, radius=0):
        c.setFillColor(HexColor(color))
        if radius:
            c.roundRect(x, y, w, h, radius, fill=1, stroke=0)
        else:
            c.rect(x, y, w, h, fill=1, stroke=0)

    def text(x, y, value, size=11, color=white, bold=False, align='left'):
        font = 'Bold' if bold else 'Sans'
        c.setFont(font, size)
        c.setFillColor(HexColor(color))
        if align == 'center':
            c.drawCentredString(x, y, value)
        else:
            c.drawString(x, y, value)

    rect(0, 0, 600, 750, bg)
    rect(36, 715, 18, 3, mint)
    text(64, 712, 'LOCAL FIELD TEST  /  19 OCT 2026', 9, muted, True)
    text(36, 670, 'Can a VLM read', 32, bold=True)
    text(36, 632, 'a crowded bookshelf?', 32, bold=True)
    text(36, 609, 'Nemotron 3.5 Super VL  •  NVFP4  •  DGX Spark GB10', 10, muted)

    c.drawImage(ImageReader(str(ROOT / 'assets/input-original.jpg')),
                36, 435, width=208, height=156, mask='auto')
    text(36, 422, 'TESTED INPUT: 1824 × 1368', 8, muted)
    for y, line in zip([572, 548, 524, 500],
                       ['Cropping helps', 'recover text.', 'Cataloging still', 'needs verification.']):
        text(266, y, line, 19, mint if y in [572, 548] else white, True)
    text(266, 466, '1 photo  •  6 serial requests', 10, muted)
    text(266, 449, 'Thinking off  •  Temperature 0', 10, muted)

    rect(36, 228, 528, 181, panel, 12)
    text(52, 389, '28 ELIGIBLE REFERENCE SPANS', 9, muted, True)
    text(361, 367, 'FULL IMAGE', 9, blue, True, 'center')
    text(495, 367, '4-CROP UNION', 9, mint, True, 'center')
    text(52, 339, 'Target-text coverage', 12, bold=True)
    text(52, 322, 'Reference text appears in a title field', 8.2, muted)
    n = metrics['reference_denominator']
    text(361, 326, f"{metrics['full_image']['span_hit']}/{n}", 26, blue, True, 'center')
    text(495, 326, f"{metrics['four_crop_union']['span_hit']}/{n}", 26, mint, True, 'center')
    rect(52, 307, 496, 0.6, '#365062')
    text(52, 282, 'Exact title-field match', 12, bold=True)
    text(52, 265, 'No extra author or neighboring title text', 8.2, muted)
    text(361, 267, f"{metrics['full_image']['exact_field']}/{n}", 26, blue, True, 'center')
    text(495, 267, f"{metrics['four_crop_union']['exact_field']}/{n}", 26, mint, True, 'center')
    text(52, 241, 'Selected-span metrics; not full-image OCR or catalog accuracy.', 8, muted)

    text(36, 201, 'More coverage. Limited gains in clean fields.', 15, mint, True)
    text(36, 178, 'Errors: mixed authors, merged book spines, missed neighbors.', 10)
    text(36, 160, '3/3 unavailable-information questions received abstentions.', 10)
    text(36, 135, 'One compressed image; one run per condition. No original-resolution retest.', 8.4, muted)
    text(36, 121, 'Four-crop union combines four requests. Two of 30 initial references excluded', 8.4, muted)
    text(36, 107, 'after visual review; the report preserves the exclusions and original reference.', 8.4, muted)
    rect(36, 87, 528, 0.6, '#365062')
    text(36, 67, 'FULL REPORT + PROMPTS + MODEL OUTPUTS', 9, white, True)
    text(36, 51, 'github.com/wenqiwang1314-dotcom/DGX-spark-vllm', 9, muted)
    c.linkURL(URL, (36, 45, 564, 80), relative=0, thickness=0)
    text(36, 27, 'REPRODUCIBLE CASE STUDY  •  NO GENERAL MODEL RANKING', 7.5, muted)
    c.showPage()
    c.save()
    subprocess.run(['pdftoppm', '-png', '-singlefile', '-r', '144', str(pdf),
                    str(out / 'nemotron35-vl-bookshelf')], check=True)
    print(pdf)
    print(out / 'nemotron35-vl-bookshelf.png')


if __name__ == '__main__':
    main()
