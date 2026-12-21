"""Exercise the exact C timeline and frame matching functions with local FFmpeg fixtures."""
import ctypes as c, subprocess as sp, tempfile, sys
from pathlib import Path
base=Path(sys.argv[1]).resolve()/'iina'
class Span(c.Structure):
    _fields_=[('start',c.c_double),('end',c.c_double)]
class Match(c.Structure):
    _fields_=[(k,c.c_int32) for k in ['first','second','length','hits']]
with tempfile.TemporaryDirectory() as tmp:
    def run(*args):
        return sp.check_output(args,cwd=tmp)
    def ff(*args):
        return run('ffmpeg','-nostdin','-v','error','-threads','1',*args)
    Path(tmp,'link.c').write_text('''#include "ProLogic.h"
ProSpan segment(double d,double a,double b,bool rm,int i){return pro_span(d,a,b,rm,i);}
ProSpan teaser(double d,int i){return pro_teaser(d,i);}
uint64_t frame(const uint8_t *pixels){return pro_signature(pixels);}
ProMatch match(uint64_t *a,int n,uint64_t *b,int m){return pro_overlap(a,n,b,m);}
''')
    run('cc','-I',str(base),'-O2','-shared','-fPIC','link.c','-lm','-o','logic.so')
    lib=c.CDLL(str(Path(tmp,'logic.so')))
    lib.segment.argtypes=[c.c_double]*3+[c.c_bool,c.c_int]
    lib.segment.restype=Span
    lib.teaser.argtypes=[c.c_double,c.c_int]
    lib.teaser.restype=Span
    lib.frame.argtypes=[c.c_char_p]
    lib.frame.restype=c.c_uint64
    lib.match.argtypes=[c.POINTER(c.c_uint64),c.c_int]*2
    lib.match.restype=Match
    def sample(name):
        raw=ff('-i',name,'-vf','fps=1,scale=9:8:flags=area','-pix_fmt','gray','-f','rawvideo','pipe:1')
        return (c.c_uint64*(len(raw)//72))(*(lib.frame(raw[i:i+72]) for i in range(0,len(raw),72)))
    ff('-f','lavfi','-i','testsrc2=s=320x180:r=10:d=30','-f','lavfi','-i','sine=frequency=440:duration=30','-c:v','libx264','-preset','ultrafast','-c:a','aac','source.mp4')
    ff('-ss','9','-i','source.mp4','-t','12','-vf','scale=160:90','-c:v','libx264','-crf','27','short.mp4')
    ff('-f','lavfi','-i','smptebars=s=160x90:r=10:d=15','other.mp4')
    a,b,d=map(sample,['source.mp4','short.mp4','other.mp4'])
    result=lib.match(a,len(a),b,len(b))
    print('Clip offset',result.first-result.second,'matched samples',result.hits)
    assert result.first-result.second==9 and result.hits>=9
    assert lib.match(a,len(a),d,len(d)).hits==0
    assert lib.match(d,len(d),d,len(d)).hits==0
    for rm,expected in [(True,480),(False,120)]:
        ranges=[lib.segment(600,180,300,rm,i) for i in range(2)]
        assert sum(x.end-x.start for x in ranges)==expected
    for duration in [2,8,60]:
        slots=[lib.teaser(duration,i) for i in range(3)]
        assert all(0<=x.start<x.end<=duration+1e-7 for x in slots)
        if duration==60:assert [(x.start,x.end) for x in slots]==[(0,5),(20,25),(55,60)]
    parts=[lib.segment(30,9,21,True,i) for i in range(2)]
    filters=''.join(f'[0:v]trim={x.start}:{x.end},setpts=PTS-STARTPTS,crop=160:90:80:44[v{i}];[0:a]atrim={x.start}:{x.end},asetpts=PTS-STARTPTS[a{i}];' for i,x in enumerate(parts))
    ff('-i','source.mp4','-filter_complex',filters+'[v0][a0][v1][a1]concat=n=2:v=1:a=1[v][a]','-map','[v]','-map','[a]','-r','10','-bf','0','crop.mp4')
    streams=run('ffprobe','-v','error','-show_entries','stream=width,height,duration,codec_type','-of','csv=p=0','crop.mp4').decode()
    print(streams.strip())
    assert 'video,160,90,18.' in streams and 'audio,18.' in streams
    print('OK: partial match, still negative, keep/remove, teaser, FFmpeg reference edit')
