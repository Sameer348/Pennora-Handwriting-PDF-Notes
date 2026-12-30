"""Makes store/listing/Pennora_Store_Listing.pdf from the listing texts, pictures and privacy policy. Needs Google Chrome."""
import html, pathlib, re, subprocess, tempfile

root = pathlib.Path(__file__).resolve().parent.parent
store = root / 'store'


def inline(s):
    s = html.escape(s)
    s = re.sub(r'`([^`]+)`', r'<code>\1</code>', s)
    s = re.sub(r'\*\*([^*]+)\*\*', r'<b>\1</b>', s)
    return re.sub(r'(https://\S+)', r'<a href="\1">\1</a>', s)


def md(text):
    out, para = [], []
    def flush():
        if para:
            out.append('<p>' + '<br>'.join(para) + '</p>')
            para.clear()
    for line in text.splitlines():
        if m := re.match(r'(#+) (.*)', line):
            flush(); out.append(f'<h{len(m[1])}>{inline(m[2])}</h{len(m[1])}>')
        elif not line.strip():
            flush()
        else:
            para.append(inline('• ' + line[2:] if line.startswith('- ') else line))
    flush()
    return '\n'.join(out)


def shots(d):
    return '<div class="shots">' + ''.join(f'<img src="{p.as_uri()}">' for p in sorted((store / 'screenshots' / d).glob('*.png'))) + '</div>'


play, apple = [(store / 'listing' / f).read_text() for f in ('google_play.md', 'app_store.md')]
policy = (store / 'privacy_policy.txt').read_text().split('\n\n')
policy = f'<h1>{html.escape(policy[0].splitlines()[0])}</h1><p>{html.escape(policy[0].splitlines()[1])}</p>' + ''.join(
    '<h3>{}</h3><p>{}</p>'.format(*map(html.escape, p.strip().split('\n', 1))) for p in policy[1:] if p.strip())
page = f'''<!doctype html><meta charset="utf-8"><title>Pennora store listing</title><style>
@page{{size:A4;margin:16mm}} body{{font:10.5pt/1.5 Helvetica,Arial,sans-serif;color:#152021}} h1{{color:#0b5f5c;font-size:22pt;margin:0 0 6pt}}
h2{{font-size:13pt;color:#0b5f5c;margin:14pt 0 2pt;break-after:avoid}} h3{{font-size:11pt;margin:9pt 0 0;break-after:avoid}} p{{margin:3pt 0 6pt}}
section{{break-before:page}} code{{background:#eef2f2;padding:1pt 3pt}} img{{max-width:100%}} .shots{{display:grid;grid-template-columns:repeat(4,1fr);gap:8pt;margin:8pt 0}}
.top{{display:flex;gap:14pt;align-items:center}} .top img:first-child{{width:90pt;border-radius:20pt}} .top img:last-child{{width:300pt}} a{{color:#0b5f5c}}</style>
<div class="top"><img src="{(store/'icon_1024.png').as_uri()}"><img src="{(store/'feature_graphic_1024x500.png').as_uri()}"></div>
<h2>Google Play</h2>{md(play)}{shots('play_phone')}
<section><h2>App Store</h2>{md(apple)}{shots('iphone_69')}</section><section>{policy}</section>'''
with tempfile.TemporaryDirectory() as t:
    f = pathlib.Path(t, 'listing.html')
    f.write_text(page)
    subprocess.run(['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '--headless=new', f'--user-data-dir={t}/profile', '--no-pdf-header-footer',
                    '--allow-file-access-from-files', f'--print-to-pdf={store}/listing/Pennora_Store_Listing.pdf', f.as_uri()],
                   check=True, stderr=subprocess.DEVNULL, timeout=60)
