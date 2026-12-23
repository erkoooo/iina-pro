"""Small invented pages in the same shape as pages saved with SingleFile. No real person, no real account."""
import base64, sys
from pathlib import Path
media, out = Path(sys.argv[1]), Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
b = lambda n: base64.b64encode((media / n).read_bytes()).decode()
FACE = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
def page(url, title, form, result, more='', account=True, style=''):
    who = f'<img alt="Erika Beispiel" loading=lazy width=32 height=32 src="data:image/png;base64,{FACE}"><button type=button aria-haspopup=menu>Erika Beispiel<div>erika.beispiel@example.org</div></button>' if account else ''
    hidden = '<form aria-hidden=true style=position:absolute><input type=email autocomplete=email readonly value=erika.beispiel@example.org><input type=text autocomplete=given-name readonly value=Erika><input type=text autocomplete=family-name readonly value=Beispiel></form>' if account else ''
    return f'''<!DOCTYPE html> <html lang=en class=dark style><!--
 Page saved with SingleFile 
 url: {url} 
 saved date: Wed Dec 23 2026 06:04:22 GMT+0100 (Mitteleuropäische Normalzeit)
--><meta charset=utf-8><style>{style}</style><title>{title}</title><script type=application/ld+json>{{"email":"support@example.com","u":"https://x.com/@demo"}}</script><body><header>{who}</header><main><section class="top"><section><section id=model-api><button role=tab>Playground</button><button type=button role=combobox><span>Form</span></button>{form}</section><div><section><p>Idle</p><button>Preview</button>{result}<p><span>$1.76</span></section></div></section><section class=mt-8><h2>Examples</h2>{more}</section></section></main><footer><img src="data:image/svg+xml;base64,PHN2Zy8+PHN2Zy8+PHN2Zy8+PHN2Zy8+"></footer>{hidden}</body></html>'''
def label(n, extra=''): return f'<label for=root_{n}>{n}<span>*</span><button type=button aria-label="More info"></button></label>{extra}'
submit = '<div data-generator-action-footer=true><button type=button title=Clear></button><button type=submit><span>Generate </span><span>$1.76</span></button></div><button type=button role=checkbox aria-checked=true disabled value=on></button><input type=checkbox aria-hidden=true disabled checked value=on><label for=enable-content-filter>Enable Content Filter</label>'
def video(n, q=True, more=''):
    d = f'data:video/mp4;base64,{b(n)}'
    return f'<video playsinline {more} preload=none src={chr(34)+d+chr(34) if q else d}></video>'
PROMPT = 'Die Person aus image1 geht mit image2 durch den Raum &amp; lacht.\nBewegung wie in video1, Kamera &quot;ruhig&quot; &#x1F3AC;.\nMail an chef@firma.de bleibt stehen.'
def movie(result, prompt=PROMPT, missing=False):
    second = f'<img width=100 class=cursor-zoom-in src="data:image/svg+xml,&lt;svg/>" style="background-image:var(--sf-img-7)!important">'
    form = '<form novalidate method=post><label for=root></label>' + label('video') + f'<input type=text placeholder=https://example.com/video.mp4 value=https://cdn.example.com/media/2026/tanz.mp4>' + ('' if missing else video('two.mp4', False, 'class="cursor-zoom-in" width=100 height=100')) \
      + label('prompt', '<div><button>Prompt Enhancer</button></div>') + f'<textarea required placeholder style=height:236px>\n{prompt}</textarea>' \
      + label('images') + f'<input type=text value=https://cdn.example.com/a/person.png><img class="cursor-zoom-in" width=100 src=data:image/png;base64,{b("bild.png")}><input type=text value="https://cdn.example.com/a/raum.png">{second}' \
      + label('resolution') + '<button type=button role=combobox><span>720p</span></button>' + label('duration') + '<input type=range value=5 min=1 max=15><input type=number value=5>' \
      + label('generate_audio') + '<button type=button role=switch aria-checked=true></button>' + submit + '</form>'
    return page('https://example.com/models/demo/video-edit', 'Demo Video Edit API | Example', form, result,
                more=f'<video poster=data:image/png;base64,{b("bild.png")} loop title="Beispiel" src="data:video/mp4;base64,{b("three.mp4")}"></video>',
                style=f':root{{--sf-img-7:url("data:image/png;base64,{b("bild2.png")}")}}')
(out / '1 Video.html').write_text(movie(video('one.mp4', True, 'controls title="Die Person aus image1"')))
(out / '2 Ohne Ergebnis.html').write_text(movie('', missing=True))
(out / '3 Anderes Video.html').write_text(movie(video('three.mp4', True, 'controls'), prompt='Die Person aus image1 geht mit image2 durch den Garten &amp; lacht.\nBewegung wie in video1, Kamera &quot;schnell&quot;.'))
wav = b('ton.wav')
form = '<form method=post novalidate><label for=root></label>' + label('audio') + f'<input required type=text placeholder=https://example.com/audio.mp3 value=https://cdn.example.com/x/stimme.wav><audio preload=metadata class="hidden sf-hidden" src=data:audio/wav;base64,{wav}></audio>' + label('text') + '<textarea>Hallo, hier spricht Erika Beispiel.</textarea>' + submit + '</form>'
(out / '4 Ton.html').write_text(page('https://example.com/models/demo/voice', 'Demo Voice API | Example', form, f'<audio controls src="data:audio/wav;base64,{b("ton2.wav")}"></audio>'))
(out / '5 Andere Seite.html').write_text(f'<!DOCTYPE html><html><title>Etwas anderes</title><textarea>kurz</textarea><textarea>Ein längerer Prompt ohne Formular.</textarea><img src="data:image/png;base64,{b("bild.png")}"></html>')
(out / '6 Leer.html').write_text('<!DOCTYPE html><html><title>Nichts</title><p>Hallo</p></html>')
