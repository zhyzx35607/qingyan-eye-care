"""Safe printable HTML and Chinese-capable PDF exports for saved reports."""
from __future__ import annotations

import html
import io
import re
from xml.sax.saxutils import escape

from reportlab.lib import colors
from reportlab.lib.enums import TA_CENTER
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.cidfonts import UnicodeCIDFont
from reportlab.platypus import ListFlowable, ListItem, Paragraph, SimpleDocTemplate, Spacer


def _blocks(markdown: str) -> list[tuple[str, str]]:
    result = []
    for block in re.split(r'\n\s*\n', markdown or ''):
        value = block.strip()
        if not value:
            continue
        if value.startswith('# '):
            result.append(('title', value[2:].strip()))
        elif value.startswith('## '):
            result.append(('heading', value[3:].strip()))
        elif all(line.lstrip().startswith('- ') for line in value.splitlines()):
            result.append(('list', '\n'.join(line.lstrip()[2:] for line in value.splitlines())))
        else:
            result.append(('body', value))
    return result


def _inline_html(value: str) -> str:
    safe = html.escape(value, quote=True)
    return re.sub(r'\*\*(.+?)\*\*', r'<strong>\1</strong>', safe).replace('\n', '<br>')


def printable_html(markdown: str, title: str = '清眼眼科资料整理报告') -> str:
    blocks = []
    for kind, value in _blocks(markdown):
        if kind == 'title':
            blocks.append(f'<h1>{_inline_html(value)}</h1>')
        elif kind == 'heading':
            blocks.append(f'<h2>{_inline_html(value)}</h2>')
        elif kind == 'list':
            items = ''.join(f'<li>{_inline_html(item)}</li>' for item in value.splitlines())
            blocks.append(f'<ul>{items}</ul>')
        else:
            blocks.append(f'<p>{_inline_html(value)}</p>')
    safe_title = html.escape(title, quote=True)
    style = '''
      :root{color-scheme:light}body{max-width:860px;margin:36px auto;padding:0 32px;color:#183d37;
      font:15px/1.85 "Noto Sans CJK SC","Microsoft YaHei",sans-serif;background:#fff}
      .masthead{border-bottom:2px solid #2b7565;padding:0 0 14px;margin-bottom:24px;color:#2b7565}
      .masthead small{color:#687f76}h1{font-size:28px;line-height:1.35;margin:14px 0 22px;color:#174e45}
      h2{font-size:19px;margin:30px 0 8px;padding-bottom:5px;border-bottom:1px solid #dce7e2;color:#286857}
      p,li{overflow-wrap:anywhere}ul{padding-left:26px}.notice{margin-top:32px;padding:12px 16px;border-left:4px solid #c58a35;
      background:#fbf6e9;color:#5f512c;font-size:12px}.footer{margin-top:28px;color:#77867f;font-size:11px}
      @page{size:A4;margin:18mm 17mm} @media print{body{max-width:none;margin:0;padding:0;font-size:11pt}
      h1,h2{break-after:avoid}p,li{orphans:3;widows:3}.notice{break-inside:avoid}.footer{position:static}}
    '''
    return (
        '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        f'<title>{safe_title}</title><style>{style}</style></head><body>'
        '<header class="masthead"><strong>清眼 · Qingyan Eye Care</strong><br>'
        '<small>眼科资料整理与就诊记录</small></header>'
        + ''.join(blocks)
        + '<aside class="notice">本报告用于资料整理展示，不是医学诊断或处方；请由专业人员结合实际检查复核。</aside>'
        + '<div class="footer">打印时可选择“另存为 PDF”。请妥善保管包含个人资料的文件。</div>'
        + '</body></html>'
    )


def _pdf_markup(value: str) -> str:
    safe = escape(value, {'"': '&quot;', "'": '&apos;'})
    return re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', safe).replace('\n', '<br/>')


def printable_pdf(markdown: str, title: str = '清眼眼科资料整理报告') -> bytes:
    """Build a searchable-text PDF using ReportLab's built-in Simplified CJK font."""
    pdfmetrics.registerFont(UnicodeCIDFont('STSong-Light'))
    styles = getSampleStyleSheet()
    styles.add(ParagraphStyle(
        name='QingyanTitle', parent=styles['Title'], fontName='STSong-Light',
        fontSize=20, leading=28, textColor=colors.HexColor('#174e45'), alignment=TA_CENTER, spaceAfter=20,
    ))
    styles.add(ParagraphStyle(
        name='QingyanHeading', parent=styles['Heading2'], fontName='STSong-Light',
        fontSize=14, leading=21, textColor=colors.HexColor('#286857'), spaceBefore=16, spaceAfter=6,
    ))
    styles.add(ParagraphStyle(
        name='QingyanBody', parent=styles['BodyText'], fontName='STSong-Light',
        fontSize=10, leading=17, textColor=colors.HexColor('#183d37'), wordWrap='CJK', spaceAfter=8,
    ))
    styles.add(ParagraphStyle(
        name='QingyanNotice', parent=styles['BodyText'], fontName='STSong-Light',
        fontSize=8, leading=13, textColor=colors.HexColor('#5f512c'), backColor=colors.HexColor('#fbf6e9'),
        borderColor=colors.HexColor('#c58a35'), borderWidth=0.5, borderPadding=8, spaceBefore=18,
    ))
    story = [Paragraph(escape(title), styles['QingyanTitle'])]
    for kind, value in _blocks(markdown):
        if kind == 'title':
            story.append(Paragraph(_pdf_markup(value), styles['QingyanTitle']))
        elif kind == 'heading':
            story.append(Paragraph(_pdf_markup(value), styles['QingyanHeading']))
        elif kind == 'list':
            items = [ListItem(Paragraph(_pdf_markup(item), styles['QingyanBody'])) for item in value.splitlines()]
            story.append(ListFlowable(items, bulletType='bullet', leftIndent=18, bulletFontName='STSong-Light'))
            story.append(Spacer(1, 5))
        else:
            story.append(Paragraph(_pdf_markup(value), styles['QingyanBody']))
    story.append(Paragraph(
        '本报告用于资料整理展示，不是医学诊断或处方；请由专业人员结合实际检查复核。',
        styles['QingyanNotice'],
    ))
    buffer = io.BytesIO()
    document = SimpleDocTemplate(
        buffer, pagesize=A4, rightMargin=48, leftMargin=48, topMargin=48, bottomMargin=48,
        title=title, author='Qingyan Eye Care',
    )
    document.build(story)
    return buffer.getvalue()
