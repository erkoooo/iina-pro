# Which pictures can Apple read once they are in a MOV, and which encoders do IINA's libraries have?
curl -fsSL --retry 3 https://github.com/iina/iina/releases/download/v1.4.1/IINA.v1.4.1.dmg -o /tmp/iina.dmg; mkdir -p /tmp/mnt; perl -e 'alarm 90; exec @ARGV' hdiutil attach -readonly -nobrowse -mountpoint /tmp/mnt /tmp/iina.dmg >/dev/null; mkdir -p /tmp/libs; cp -L /tmp/mnt/IINA.app/Contents/Frameworks/*.dylib /tmp/libs/; rm -f /tmp/libs/libswift*; ls /tmp/libs | tr '\n' ' '; echo
cat > /tmp/enc.c <<'S'
#include <dlfcn.h>
#include <stdio.h>
int main(int c, char **v) { void *h = dlopen(v[1], RTLD_NOW); if (!h) { printf("%s\n", dlerror()); return 1; }
  void *(*e)(const char *) = dlsym(h, "avcodec_find_encoder_by_name"), *(*d)(const char *) = dlsym(h, "avcodec_find_decoder_by_name"); const char *(*conf)(void) = dlsym(h, "avcodec_configuration");
  const char *n[] = {"h264_videotoolbox", "hevc_videotoolbox", "prores_videotoolbox", "prores_ks", "prores_aw", "mpeg4", "mjpeg", "ffv1", "libx264", "aac", "aac_at", "alac", "pcm_s16le", 0};
  for (int i = 0; n[i]; i++) printf("Kodierer %s %d\n", n[i], e(n[i]) != 0);
  const char *m[] = {"vp9", "vp8", "libdav1d", "av1", "mpeg2video", "vc1", "theora", "wmv2", "ffv1", "h264", "mpeg1video", "rv40", 0};
  for (int i = 0; m[i]; i++) printf("Leser %s %d\n", m[i], d(m[i]) != 0); printf("%s\n", conf()); return 0; }
S
xcrun clang /tmp/enc.c -o /tmp/enc && install_name_tool -add_rpath /tmp/libs /tmp/enc && codesign -fs - /tmp/enc && DYLD_LIBRARY_PATH=/tmp/libs /tmp/enc /tmp/libs/libavcodec.61.dylib || for l in /tmp/libs/libavcodec*; do DYLD_LIBRARY_PATH=/tmp/libs /tmp/enc "$l"; done
cat > /tmp/filme.swift <<'S'
import AVFoundation
import VideoToolbox
setbuf(stdout, nil)
let all = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
func look(_ note: String) {
  print("--", note)
  for url in all {
    let a = AVURLAsset(url: url); guard let t = a.tracks(withMediaType: .video).first else { print(url.lastPathComponent, "keine Spur"); continue }
    var n = 0, bad = ""
    if let r = try? AVAssetReader(asset: a) { let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); r.add(o); r.startReading(); while o.copyNextSampleBuffer() != nil { n += 1 }; bad = r.error.map { "\($0)".prefix(90).description } ?? "" }
    print(url.lastPathComponent, "lesbar", t.isDecodable, "abspielbar", a.isPlayable, "speicherbar", a.isExportable, "Bilder", n, bad)
  }
}
look("ohne Anmelden")
typealias Tell = @convention(c) (CMVideoCodecType) -> Void
if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "VTRegisterSupplementalVideoDecoderIfNeeded") { let tell = unsafeBitCast(p, to: Tell.self); for c in [kCMVideoCodecType_VP9, kCMVideoCodecType_AV1] { tell(c) } } else { print("kein Anmelden") }
look("mit Anmelden")
S
grep -rn "RegisterSupplemental" "$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks/VideoToolbox.framework/Headers" -A4 | cut -c1-200 | tail -8
xcrun swiftc -O -target "$(uname -m)-apple-macos15.0" /tmp/filme.swift -o /tmp/filme 2>&1 | grep error; for f in "$PWD"/filme/*.m*; do perl -e 'alarm 25; exec @ARGV' /tmp/filme "$f" || echo "$(basename "$f"): hängt oder bricht ab ($?)"; done
