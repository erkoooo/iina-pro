#!/usr/bin/env python3
"""The synthetic clips in this folder: four coloured quarters and the frame number as eight cells, plus three colour charts."""
import subprocess, sys, os
import numpy as np
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True); os.chdir(OUT)
W, H, FPS, N = 320, 180, 25, 100
def frame(i):
    f = np.zeros((H, W, 3), np.uint8)
    f[:H//2, :W//2] = (200, 30, 30); f[:H//2, W//2:] = (30, 180, 30); f[H//2:, :W//2] = (40, 40, 210); f[H//2:, W//2:] = (128, 128, 128)
    for b in range(8): f[H-20:, b*40:(b+1)*40] = 235 if i >> (7-b) & 1 else 16
    return f
RAW = b"".join(frame(i).tobytes() for i in range(N))
def run(name, video, audio=("-c:a", "aac", "-b:a", "48k"), more=(), two=False, silent=False, count=N):
    raw = RAW if count == N else b"".join(frame(i).tobytes() for i in range(count)); seconds = str(count / FPS)
    c = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-"]
    if not silent: c += ["-f", "lavfi", "-t", seconds, "-i", "sine=frequency=440:sample_rate=48000"]
    if two: c += ["-f", "lavfi", "-t", seconds, "-i", "sine=frequency=880:sample_rate=48000"]
    c += ["-map", "0:v"] + ([] if silent else ["-map", "1:a"]) + (["-map", "2:a"] if two else [])
    c += ["-vf", "scale=out_color_matrix=bt709:out_range=tv" + ("" if "-pix_fmt" in video else ",format=yuv420p"), "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv"]
    c += list(video) + ([] if silent else list(audio)) + ["-map_metadata", "-1", "-fflags", "+bitexact"] + list(more) + [name]
    subprocess.run(c, input=raw, check=True)
X = ["-c:v", "libx264", "-preset", "slow", "-crf", "20", "-g", "25"]; Y = ["-c:v", "libx265", "-preset", "medium", "-crf", "20", "-x265-params", "log-level=none:keyint=25"]
S = ["-strict", "-2"]
run("h264.mp4", X); run("lang.mp4", X, count=250); run("stumm.mp4", X, silent=True); run("hvc1.mp4", Y + ["-tag:v", "hvc1"]); run("hev1.mp4", Y + ["-tag:v", "hev1"]); run("hev1-stumm.mp4", Y + ["-tag:v", "hev1"], silent=True)
run("dts.mp4", X, ["-c:a", "dca", "-b:a", "384k"] + S); run("aac-und-dts.mp4", X, ["-c:a:0", "aac", "-b:a:0", "48k", "-c:a:1", "dca", "-b:a:1", "384k"] + S, two=True)
run("zwei-ton.mp4", X, ["-c:a", "aac", "-b:a", "48k", "-metadata:s:a:0", "language=deu", "-metadata:s:a:1", "language=eng"], two=True)
run("mjpeg.avi", ["-c:v", "mjpeg", "-q:v", "6", "-pix_fmt", "yuvj420p"], ["-c:a", "pcm_s16le", "-ar", "8000"]); run("xvid.avi", ["-c:v", "libxvid", "-q:v", "4"], ["-c:a", "libmp3lame", "-b:a", "48k"])
run("divx.avi", ["-c:v", "mpeg4", "-q:v", "4", "-vtag", "DX50"], ["-c:a", "libmp3lame", "-b:a", "48k"])
run("h264.ts", X); run("mp2-ton.ts", X, ["-c:a", "mp2", "-b:a", "64k"]); run("h264.mkv", X); run("vp9.webm", ["-c:v", "libvpx-vp9", "-b:v", "200k", "-cpu-used", "4"], ["-c:a", "libopus", "-b:a", "48k"])
run("mpeg2.mpg", ["-c:v", "mpeg2video", "-q:v", "5"], ["-c:a", "mp2", "-b:a", "64k"], ["-f", "mpeg"]); run("wmv.wmv", ["-c:v", "wmv2", "-q:v", "5"], ["-c:a", "wmav2", "-b:a", "48k"]); run("av1.mp4", ["-c:v", "libsvtav1", "-preset", "8", "-crf", "35"]); run("vp9.mp4", ["-c:v", "libvpx-vp9", "-b:v", "200k", "-cpu-used", "4"])
run("prores.mov", ["-c:v", "prores_ks", "-profile:v", "0", "-pix_fmt", "yuv422p10le"], ["-c:a", "pcm_s16le", "-ar", "8000"], ["-t", "2"])
run("truehd.mp4", X, ["-c:a", "truehd", "-ar", "48000", "-ac", "2"] + S); run("high10.mp4", ["-c:v", "libx264", "-preset", "slow", "-crf", "20", "-g", "25", "-profile:v", "high10", "-pix_fmt", "yuv420p10le"]); run("hevc.ts", Y)
run("asp.mp4", ["-c:v", "mpeg4", "-q:v", "4", "-bf", "2", "-flags", "+qpel+mv4"]); run("ac3.m2ts", X, ["-c:a", "ac3", "-b:a", "96k"], ["-mpegts_m2ts_mode", "1"]); run("dvd.vob", ["-c:v", "mpeg2video", "-q:v", "5"], ["-c:a", "ac3", "-b:a", "96k"], ["-f", "vob"])
for name, codec in (("ton.mp3", ["libmp3lame", "-b:a", "48k"]), ("ton.m4a", ["aac", "-b:a", "48k"]), ("ton.flac", ["flac", "-ar", "8000"])):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-t", "4", "-i", "sine=frequency=440:sample_rate=48000", "-c:a"] + codec + ["-map_metadata", "-1", "-fflags", "+bitexact", name], check=True)
subprocess.run("ffmpeg -y -loglevel error -display_rotation 90 -i h264.mp4 -c copy gedreht.mp4 && cp h264.mp4 falsche-endung.avi && cp h264.mkv ist-mkv.mp4 && ffmpeg -y -loglevel error -i lang.mp4 -c copy lang.mkv", shell=True, check=True)
with open("text.srt", "w") as f: f.write("1\n00:00:00,000 --> 00:00:04,000\nUNTERTITEL UNTERTITEL\n")
subprocess.run("ffmpeg -y -loglevel error -i h264.mp4 -i text.srt -map 0 -map 1 -c copy -c:s mov_text -disposition:s:0 default -fflags +bitexact untertitel.mp4 && rm text.srt", shell=True, check=True)
with open("chapters.txt", "w") as f: f.write(";FFMETADATA1\n" + "".join(f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={i*1000}\nEND={(i+1)*1000}\ntitle=Kapitel {i+1}\n" for i in range(4)))
subprocess.run("ffmpeg -y -loglevel error -i h264.mp4 -i chapters.txt -map_metadata 1 -c copy kapitel.mp4 && rm chapters.txt", shell=True, check=True)
# Colour charts: patches, fine gradients and thin lines
w, h = 1280, 720
def chart():
    f = np.zeros((h, w, 3), np.float64)
    cols = [(1,0,0),(0,1,0),(0,0,1),(0,1,1),(1,0,1),(1,1,0),(1,1,1),(.5,.5,.5),(.8,.6,.5),(.35,.25,.2),(.4,.5,.65),(.35,.42,.25)]
    for i, c in enumerate(cols): f[0:240, i*w//12:(i+1)*w//12] = np.array(c)
    x = np.linspace(0, 1, w)
    f[240:320] = x[None, :, None]; f[320:400, :, 0] = x; f[400:480, :, 1] = x; f[480:560, :, 2] = x
    yy, xx = np.mgrid[0:160, 0:w]
    f[560:720] = np.stack([.5+.5*np.sin(xx/9.), .5+.5*np.sin((xx+yy)/14.), .5+.5*np.cos(yy/6.)], -1) * .8 + .1
    f[600:680, 40:200] = ((xx[40:120, 40:200] // 2) % 2)[..., None]
    return np.clip(f, 0, 1)
c = chart()
sdr = (c * 255 + .5).astype(np.uint8).tobytes() * 25
subprocess.run(["ffmpeg","-y","-loglevel","error","-f","rawvideo","-pix_fmt","rgb24","-s",f"{w}x{h}","-r","25","-i","-","-vf","scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv420p","-colorspace","bt709","-color_primaries","bt709","-color_trc","bt709","-color_range","tv","-c:v","libx264","-preset","slow","-crf","12","-map_metadata","-1","farben.mp4"], input=sdr, check=True)
# HDR: the same chart in linear light up to 1000 nits, BT.2020
lin = np.where(c <= .04045, c/12.92, ((c+.055)/1.055)**2.4)
m = np.array([[.6274,.3293,.0433],[.0691,.9195,.0114],[.0164,.0880,.8956]]); wide = lin @ m.T
def pq(n):
    y = np.clip(n/10000, 0, 1)**(2610/16384); return ((3424/4096 + 2413/128*y)/(1 + 2392/128*y))**(2523/32)
def hlg(e): return np.where(e <= 1/12, np.sqrt(3*e), .17883277*np.log(np.maximum(12*e-.28466892, 1e-9)) + .55991073)
for name, data, trc in (("hdr-pq.mp4", pq(wide*1000), "smpte2084"), ("hdr-hlg.mp4", np.clip(hlg(wide**(1/1.2)), 0, 1), "arib-std-b67")):
    raw = (np.clip(data, 0, 1)*65535+.5).astype("<u2").tobytes()*25
    extra = ":hdr10=1:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400" if trc == "smpte2084" else ""
    subprocess.run(["ffmpeg","-y","-loglevel","error","-f","rawvideo","-pix_fmt","rgb48le","-s",f"{w}x{h}","-r","25","-i","-","-vf","scale=out_color_matrix=bt2020:out_range=tv,format=yuv420p10le","-colorspace","bt2020nc","-color_primaries","bt2020","-color_trc",trc,"-color_range","tv","-c:v","libx265","-preset","medium","-crf","14","-tag:v","hvc1","-x265-params",f"log-level=none:colorprim=bt2020:transfer={trc}:colormatrix=bt2020nc:range=limited"+extra,"-map_metadata","-1",name], input=raw, check=True)
