// What can AVFoundation really play here? Prints one line per file and a few experiments.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import <VideoToolbox/VideoToolbox.h>
#import <QuartzCore/QuartzCore.h>

static double now(void) { return CACurrentMediaTime(); }
static double spin(double limit, BOOL (^done)(void)) {
  double start = now();
  while (now() - start < limit) {
    if (done && done()) return now() - start;
    @autoreleasepool {
      NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.003] inMode:NSDefaultRunLoopMode dequeue:YES];
      if (e) [NSApp sendEvent:e];
    }
  }
  return done && done() ? now() - start : -1;
}
static NSString *cc(FourCharCode c) {
  char s[5] = { (char)(c >> 24), (char)(c >> 16), (char)(c >> 8), (char)c, 0 };
  for (int i = 0; i < 4; i++) if (s[i] < 32 || s[i] > 126) return [NSString stringWithFormat:@"0x%x", (unsigned)c];
  return [NSString stringWithUTF8String:s];
}
typedef struct { float peak; int calls; long frames; } Level;
static void tapInit(MTAudioProcessingTapRef t, void *info, void **out) { *out = info; }
static void tapProcess(MTAudioProcessingTapRef t, CMItemCount n, MTAudioProcessingTapFlags f, AudioBufferList *b, CMItemCount *no, MTAudioProcessingTapFlags *fo) {
  if (MTAudioProcessingTapGetSourceAudio(t, n, b, fo, NULL, no) != noErr) return;
  Level *l = MTAudioProcessingTapGetStorage(t); l->calls++; l->frames += *no;
  for (UInt32 i = 0; i < b->mNumberBuffers; i++) { float *d = b->mBuffers[i].mData; if (!d) continue; for (UInt32 k = 0; k < b->mBuffers[i].mDataByteSize / 4; k++) if (fabsf(d[k]) > l->peak) l->peak = fabsf(d[k]); }
}
static AVMutableAudioMixInputParameters *meter(AVAssetTrack *track, Level *l) {
  MTAudioProcessingTapCallbacks cb = { kMTAudioProcessingTapCallbacksVersion_0, l, tapInit, NULL, NULL, NULL, tapProcess };
  MTAudioProcessingTapRef tap = NULL;
  if (MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) != noErr) return nil;
  AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
  p.audioTapProcessor = tap; CFRelease(tap); return p;
}
static NSWindow *W; static NSRect R;
static NSWindow *window(NSSize s) {
  if (!W) {
    W = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 420, 320, 180) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    W.level = NSFloatingWindowLevel; W.releasedWhenClosed = NO; W.contentView.wantsLayer = YES; W.contentView.layer.backgroundColor = NSColor.blackColor.CGColor;
    [W orderFrontRegardless];
  }
  return W;
}
// Colours of the four quarters and the frame number at the lower edge.
static NSString *look(int *frame) {
  NSRect f = W.frame; double top = NSMaxY(NSScreen.screens[0].frame) - NSMaxY(f);
  NSTask *t = [NSTask new]; t.launchPath = @"/usr/sbin/screencapture";
  t.arguments = @[@"-x", [NSString stringWithFormat:@"-R%d,%d,%d,%d", (int)f.origin.x, (int)top, (int)f.size.width, (int)f.size.height], @"/tmp/look.png"];
  [NSFileManager.defaultManager removeItemAtPath:@"/tmp/look.png" error:nil];
  @try { [t launch]; [t waitUntilExit]; } @catch (id x) { return @"kein Bildschirmfoto"; }
  NSBitmapImageRep *r = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@"/tmp/look.png"]];
  if (!r) return @"kein Bildschirmfoto";
  double sx = r.pixelsWide / f.size.width, sy = r.pixelsHigh / f.size.height;
  int (^px)(double, double) = ^int(double x, double y) {
    NSUInteger p[5] = {0}; [r getPixel:p atX:(NSInteger)(x * sx) y:(NSInteger)(y * sy)];
    return (int)(p[0] << 16 | p[1] << 8 | p[2]);
  };
  int q[4] = { px(80, 45), px(240, 45), px(80, 120), px(240, 120) };
  #define C(i, s) ((q[i] >> s) & 255)
  BOOL ok = C(0,16) > 130 && C(0,8) < 110 && C(0,0) < 110 && C(1,8) > 110 && C(1,16) < 140 && C(1,0) < 130 && C(2,0) > 130 && C(2,16) < 120 && C(2,8) < 120 && abs(C(3,16) - 128) < 45 && abs(C(3,8) - 128) < 45 && abs(C(3,0) - 128) < 45;
  int n = 0; for (int b = 0; b < 8; b++) n = n << 1 | (((px(20 + 40 * b, 170) >> 8) & 255) > 120);
  if (frame) *frame = n;
  BOOL black = YES; for (int i = 0; i < 4; i++) if (C(i,16) > 24 || C(i,8) > 24 || C(i,0) > 24) black = NO;
  return [NSString stringWithFormat:@"%@ %06x %06x %06x %06x F%d", ok ? @"BILD" : black ? @"SCHWARZ" : @"FALSCH", q[0], q[1], q[2], q[3], n];
}
static AVURLAsset *load(NSURL *url, NSDictionary *o, double *took) {
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:o];
  __block BOOL done = NO; double t = now();
  [a loadValuesAsynchronouslyForKeys:@[@"playable", @"tracks", @"duration", @"hasProtectedContent", @"availableMediaCharacteristicsWithMediaSelectionOptions"] completionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
  double s = spin(12, ^{ return done; }); if (took) *took = s; (void)t;
  return a;
}
static NSString *tracks(AVAsset *a) {
  NSMutableString *s = [NSMutableString string]; NSError *e = nil;
  if ([a statusOfValueForKey:@"tracks" error:&e] != AVKeyValueStatusLoaded) return [NSString stringWithFormat:@"keine Spuren (%@ %ld)", e.domain, (long)e.code];
  for (AVAssetTrack *t in a.tracks) {
    NSMutableArray *codes = [NSMutableArray array];
    for (id d in t.formatDescriptions) [codes addObject:cc(CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)d))];
    [s appendFormat:@"[%@ #%d %@ spielbar=%d dekodierbar=%d an=%d", t.mediaType, t.trackID, [codes componentsJoinedByString:@"+"], t.playable, t.decodable, t.enabled];
    if ([t.mediaType isEqual:AVMediaTypeVideo]) { CGAffineTransform m = t.preferredTransform; [s appendFormat:@" %gx%g %.3g fps m=%g,%g", t.naturalSize.width, t.naturalSize.height, t.nominalFrameRate, m.a, m.b]; }
    else if (t.languageCode) [s appendFormat:@" %@", t.languageCode];
    [s appendString:@"] "];
  }
  return s.length ? s : @"keine Spuren";
}
static void file(NSString *path, NSDictionary *o) {
  @autoreleasepool {
    NSString *name = path.lastPathComponent; double took = 0;
    AVURLAsset *a = load([NSURL fileURLWithPath:path], o, &took);
    NSError *pe = nil; [a statusOfValueForKey:@"playable" error:&pe];
    printf("%-24s %s%.0f ms spielbar=%d dauer=%.2f %s\n", name.UTF8String, o ? "(MIME) " : "", took * 1000, a.playable, CMTimeGetSeconds(a.duration), tracks(a).UTF8String);
    if (pe) printf("    Grund: %s %ld\n", pe.domain.UTF8String, (long)pe.code);
    if (![a tracks].count && !a.playable) return;
    double t0 = now(); AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a];
    static Level levels[8]; memset(levels, 0, sizeof levels); NSMutableArray *ps = [NSMutableArray array]; int n = 0;
    for (AVAssetTrack *t in [a tracksWithMediaType:AVMediaTypeAudio]) if (n < 8) { id p = meter(t, &levels[n]); if (p) { [ps addObject:p]; n++; } }
    if (ps.count) { AVMutableAudioMix *mix = [AVMutableAudioMix audioMix]; mix.inputParameters = ps; it.audioMix = mix; }
    AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.automaticallyWaitsToMinimizeStalling = NO; p.volume = 0.2;
    window(NSZeroSize); AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p]; l.frame = W.contentView.bounds; l.videoGravity = AVLayerVideoGravityResize;
    [CATransaction begin]; [CATransaction setDisableActions:YES]; W.contentView.layer.sublayers = @[l]; [CATransaction commit];
    __block BOOL failedEnd = NO, ended = NO;
    id x1 = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification object:it queue:nil usingBlock:^(NSNotification *no) { failedEnd = YES; }];
    id x2 = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:nil usingBlock:^(NSNotification *no) { ended = YES; }];
    double r = spin(4, ^{ return (BOOL)(it.status != AVPlayerItemStatusUnknown); }), rAt = now() - t0;
    double d = [a tracksWithMediaType:AVMediaTypeVideo].count ? spin(2.0, ^{ return l.readyForDisplay; }) : 0, dAt = now() - t0;
    [p playImmediatelyAtRate:1]; spin(1.3, ^{ return (BOOL)(CMTimeGetSeconds(p.currentTime) > 1.0 || it.status == AVPlayerItemStatusFailed); });
    [p pause]; spin(0.25, nil);
    double at = CMTimeGetSeconds(p.currentTime); int f = -1; NSString *pic = [a tracksWithMediaType:AVMediaTypeVideo].count ? look(&f) : @"-";
    printf("    Status=%ld nach %.0f ms, Bild bereit=%d nach %.0f ms, Zeit=%.2f (Bild %.1f), %s", (long)it.status, r < 0 ? -1 : rAt * 1000, l.readyForDisplay, d < 0 ? -1 : dAt * 1000, at, at * 25, pic.UTF8String);
    for (int i = 0; i < n; i++) printf(", Ton%d %.3f (%d)", i, levels[i].peak, levels[i].calls);
    if (it.error) printf(", Fehler %s %ld / %s", it.error.domain.UTF8String, (long)it.error.code, [[it.error.userInfo[NSUnderlyingErrorKey] description] UTF8String] ?: "-");
    if (failedEnd) printf(", BRICHT AB"); if (ended) printf(", ENDE");
    printf("\n");
    [NSNotificationCenter.defaultCenter removeObserver:x1]; [NSNotificationCenter.defaultCenter removeObserver:x2];
    [p replaceCurrentItemWithPlayerItem:nil];
  }
}
static void onto(AVPlayer *p, AVPlayerLayer **out) {
  window(NSZeroSize); AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p]; l.frame = W.contentView.bounds; l.videoGravity = AVLayerVideoGravityResize;
  [CATransaction begin]; [CATransaction setDisableActions:YES]; W.contentView.layer.sublayers = @[l]; [CATransaction commit]; *out = l;
}
static double jump(AVPlayer *p, double t) {
  __block BOOL done = NO; double s = now();
  [p.currentItem seekToTime:CMTimeMakeWithSeconds(t, 90000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
  spin(5, ^{ return done; }); return (now() - s) * 1000;
}
static void deep(NSString *path) {
  @autoreleasepool {
    printf("\n== Versuche mit %s\n", path.lastPathComponent.UTF8String);
    AVURLAsset *a = load([NSURL fileURLWithPath:path], nil, NULL); AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a];
    AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.automaticallyWaitsToMinimizeStalling = NO; p.volume = 0.1; AVPlayerLayer *l; onto(p, &l);
    spin(4, ^{ return l.readyForDisplay; });
    printf("gewartet=%d schnell=%d langsam=%d zurueck=%d schritt+=%d schritt-=%d Tonhoehe=%s\n", p.automaticallyWaitsToMinimizeStalling, it.canPlayFastForward, it.canPlaySlowForward, it.canPlayReverse, it.canStepForward, it.canStepBackward, it.audioTimePitchAlgorithm.UTF8String);
    for (NSNumber *k in @[@0, @1, @10, @62, @99, @124]) { int f = -1; double ms = jump(p, (k.intValue + 0.5) / 25.0); spin(0.15, nil); look(&f); printf("Sprung zu Bild %d: gezeigt %d, %.0f ms, Zeit %.4f\n", k.intValue, f, ms, CMTimeGetSeconds(p.currentTime)); }
    for (NSNumber *k in @[@62]) { int f = -1; double ms = jump(p, k.intValue / 25.0); spin(0.15, nil); look(&f); printf("Sprung genau auf den Bildanfang %d: gezeigt %d, %.0f ms\n", k.intValue, f, ms); }
    for (int i = 0; i < 3; i++) { int f = -1; [it stepByCount:1]; spin(0.2, nil); look(&f); printf("Schritt vor: Bild %d Zeit %.4f\n", f, CMTimeGetSeconds(p.currentTime)); }
    for (int i = 0; i < 3; i++) { int f = -1; [it stepByCount:-1]; spin(0.2, nil); look(&f); printf("Schritt zurueck: Bild %d Zeit %.4f\n", f, CMTimeGetSeconds(p.currentTime)); }
    for (NSNumber *r in @[@0.0625, @0.25, @0.5, @1, @1.5, @2, @3, @4, @8, @16]) { jump(p, 0.2); double s = CMTimeGetSeconds(p.currentTime), w = now(); [p playImmediatelyAtRate:r.floatValue]; spin(MIN(0.8, 4.0 / r.doubleValue), nil); double g = (CMTimeGetSeconds(p.currentTime) - s) / (now() - w); printf("Tempo %g: gemessen %.3f, rate=%g\n", r.doubleValue, g, p.rate); [p pause]; }
    for (NSNumber *mode in @[@(AVPlayerActionAtItemEndNone), @(AVPlayerActionAtItemEndPause)]) {
      p.actionAtItemEnd = mode.integerValue; jump(p, 1.0); it.forwardPlaybackEndTime = CMTimeMakeWithSeconds(1.8, 90000);
      __block int loops = 0; __block double hit = 0, worst = 0, sum = 0, atEnd = 0; __block BOOL waiting = NO;
      id x = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:nil usingBlock:^(NSNotification *n) {
        loops++; hit = now(); waiting = YES; atEnd = CMTimeGetSeconds(p.currentTime);
        [it seekToTime:CMTimeMakeWithSeconds(1.0, 90000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL ok) { if (mode.integerValue == AVPlayerActionAtItemEndPause) [p playImmediatelyAtRate:1]; }];
      }];
      double begin = now(); [p playImmediatelyAtRate:1]; __block double last = 0;
      spin(5, ^{ double c = CMTimeGetSeconds(p.currentTime); if (waiting && c > 1.0 && c < 1.7) { double g = now() - hit; if (g > worst) worst = g; sum += g; waiting = NO; } last = c; return NO; });
      printf("Schleife 1.0-1.8 (%s): %d Runden in %.2f s, Luecke im Mittel %.0f ms, hoechstens %.0f ms, Zeit am Ende %.4f\n", mode.integerValue == AVPlayerActionAtItemEndNone ? "none" : "pause", loops, now() - begin, loops ? sum / loops * 1000 : 0, worst * 1000, atEnd);
      [p pause]; [NSNotificationCenter.defaultCenter removeObserver:x]; it.forwardPlaybackEndTime = kCMTimeInvalid;
    }
    { p.actionAtItemEnd = AVPlayerActionAtItemEndPause; __block BOOL e = NO; id x = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:nil usingBlock:^(NSNotification *n) { e = YES; }];
      jump(p, 4.4); [p playImmediatelyAtRate:1]; spin(3, ^{ return e; }); spin(0.2, nil); int f = -1; NSString *s = look(&f); printf("Am Ende: Zeit %.4f von %.4f, rate %g, %s\n", CMTimeGetSeconds(p.currentTime), CMTimeGetSeconds(it.duration), p.rate, s.UTF8String);
      [it stepByCount:-1]; spin(0.2, nil); look(&f); printf("Schritt zurueck vom Ende: Bild %d Zeit %.4f\n", f, CMTimeGetSeconds(p.currentTime)); [p playImmediatelyAtRate:1]; spin(0.3, nil); printf("Weiter am Ende: Zeit %.4f rate %g\n", CMTimeGetSeconds(p.currentTime), p.rate); jump(p, CMTimeGetSeconds(it.duration)); spin(0.2, nil); s = look(&f); printf("Sprung genau ans Ende: %s Zeit %.4f\n", s.UTF8String, CMTimeGetSeconds(p.currentTime)); [NSNotificationCenter.defaultCenter removeObserver:x]; }
  }
}
static void hidden(NSString *path, BOOL inWindow) {
  @autoreleasepool {
    AVURLAsset *a = load([NSURL fileURLWithPath:path], nil, NULL); double t0 = now(); AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.automaticallyWaitsToMinimizeStalling = NO;
    AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p]; l.frame = CGRectMake(0, 0, 320, 180); NSWindow *w = nil;
    if (inWindow) { w = [[NSWindow alloc] initWithContentRect:NSMakeRect(500, 420, 320, 180) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES]; w.releasedWhenClosed = NO; w.contentView.wantsLayer = YES; [w.contentView.layer addSublayer:l]; }
    double r = spin(3, ^{ return (BOOL)(it.status == AVPlayerItemStatusReadyToPlay); }); double d = spin(2, ^{ return l.readyForDisplay; }); double dAt = now() - t0;
    __block BOOL pre = NO, fin = NO; if (r >= 0) [p prerollAtRate:1 completionHandler:^(BOOL f) { dispatch_async(dispatch_get_main_queue(), ^{ pre = YES; fin = f; }); }]; double q = spin(2, ^{ return pre; });
    printf("Unsichtbar (%s) %s: bereit %.0f ms, Bild bereit=%d %.0f ms, Vorlauf=%d fertig=%d %.0f ms\n", inWindow ? "in einem verborgenen Fenster" : "ohne Fenster", path.lastPathComponent.UTF8String, r * 1000, l.readyForDisplay, d < 0 ? -1 : dAt * 1000, pre, fin, q * 1000);
    if (w) { [w orderFrontRegardless]; double s = spin(2, ^{ return l.readyForDisplay; }); printf("  nach dem Zeigen: Bild bereit=%d nach %.0f ms\n", l.readyForDisplay, s * 1000); [w orderOut:nil]; }
  }
}
static void swap(NSString *one, NSString *two) {
  @autoreleasepool {
    AVURLAsset *a = load([NSURL fileURLWithPath:one], nil, NULL), *b = load([NSURL fileURLWithPath:two], nil, NULL);
    AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]]; p.automaticallyWaitsToMinimizeStalling = NO; AVPlayerLayer *l; onto(p, &l); spin(3, ^{ return l.readyForDisplay; }); jump(p, 2);
    double t = now(); [p replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithAsset:b]]; BOOL first = l.readyForDisplay; spin(0.01, nil); BOOL second = l.readyForDisplay; double s = spin(3, ^{ return (BOOL)(p.currentItem.status == AVPlayerItemStatusReadyToPlay && l.readyForDisplay); });
    printf("Wechsel im selben Player: sofort bereit=%d, kurz danach=%d, neues Bild nach %.0f ms\n", first, second, (now() - t) * 1000); (void)s;
  }
}
static void audio(NSString *path) {
  @autoreleasepool {
    printf("\n== Tonspuren in %s\n", path.lastPathComponent.UTF8String);
    AVURLAsset *a = load([NSURL fileURLWithPath:path], nil, NULL); AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a];
    static Level lv[4]; memset(lv, 0, sizeof lv); NSMutableArray *ps = [NSMutableArray array]; NSArray *au = [a tracksWithMediaType:AVMediaTypeAudio]; for (NSUInteger i = 0; i < au.count && i < 4; i++) [ps addObject:meter(au[i], &lv[i])];
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix]; mix.inputParameters = ps; it.audioMix = mix;
    AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.automaticallyWaitsToMinimizeStalling = NO; p.volume = 0.1; AVPlayerLayer *l; onto(p, &l); spin(3, ^{ return (BOOL)(it.status == AVPlayerItemStatusReadyToPlay); });
    void (^show)(const char *) = ^(const char *w) { printf("%s:", w); for (AVPlayerItemTrack *t in it.tracks) printf(" [%s #%d an=%d]", t.assetTrack.mediaType.UTF8String, t.assetTrack.trackID, t.enabled); memset(lv, 0, sizeof lv); [p playImmediatelyAtRate:1]; spin(0.8, nil); [p pause]; spin(0.1, nil); for (NSUInteger i = 0; i < au.count; i++) printf(" Spur%d %.3f (%d)", (int)[au[i] trackID], lv[i].peak, lv[i].calls); printf("\n"); jump(p, 0); };
    show("zu Beginn");
    AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
    printf("Auswahlgruppe: %d Moeglichkeiten, leer erlaubt=%d\n", (int)g.options.count, g.allowsEmptySelection);
    for (AVMediaSelectionOption *o in g.options) { printf("  %s %s %s\n", o.displayName.UTF8String, o.extendedLanguageTag.UTF8String ?: "-", [[[o propertyList] description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String); }
    for (AVMediaSelectionOption *o in g.options) { [it selectMediaOption:o inMediaSelectionGroup:g]; spin(0.4, nil); show([NSString stringWithFormat:@"gewaehlt %@", o.displayName].UTF8String); }
    NSMutableArray *at = [NSMutableArray array]; for (AVPlayerItemTrack *t in it.tracks) if ([t.assetTrack.mediaType isEqual:AVMediaTypeAudio]) [at addObject:t];
    for (AVPlayerItemTrack *k in at) { for (AVPlayerItemTrack *t in at) t.enabled = t == k; spin(0.3, nil); show([NSString stringWithFormat:@"nur Spur %d an", k.assetTrack.trackID].UTF8String); }
  }
}
static void gain(NSString *path) {
  for (NSNumber *g in @[@1, @1.5, @2, @4]) @autoreleasepool {
    AVURLAsset *a = load([NSURL fileURLWithPath:path], nil, NULL); AVAssetTrack *t = [a tracksWithMediaType:AVMediaTypeAudio].firstObject; NSError *e = nil; AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:&e];
    AVAssetReaderAudioMixOutput *o = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:@[t] audioSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
    AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t]; [p setVolume:g.floatValue atTime:kCMTimeZero]; AVMutableAudioMix *m = [AVMutableAudioMix audioMix]; m.inputParameters = @[p]; o.audioMix = m; [r addOutput:o]; [r startReading];
    float peak = 0; CMSampleBufferRef s; while ((s = [o copyNextSampleBuffer])) { CMBlockBufferRef b = CMSampleBufferGetDataBuffer(s); size_t n = CMBlockBufferGetDataLength(b); float *d = malloc(n); CMBlockBufferCopyDataBytes(b, 0, n, d); for (size_t i = 0; i < n / 4; i++) if (fabsf(d[i]) > peak) peak = fabsf(d[i]); free(d); CFRelease(s); }
    printf("Verstaerkung %g: Spitze %.4f\n", g.doubleValue, peak);
  }
}
int main(int argc, char **argv) {
  @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching]; [NSApp activateIgnoringOtherApps:YES];
    NSString *dir = [NSString stringWithUTF8String:argv[1]];
    printf("System %s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
    printf("Hardware: HEVC=%d VP9=%d AV1=%d ProRes=%d\n", VTIsHardwareDecodeSupported('hvc1'), VTIsHardwareDecodeSupported('vp09'), VTIsHardwareDecodeSupported('av01'), VTIsHardwareDecodeSupported('apcn'));
    if (@available(macOS 11, *)) VTRegisterSupplementalVideoDecoderIfAvailable('vp09');
    printf("nach der Anmeldung: VP9=%d\n", VTIsHardwareDecodeSupported('vp09'));
    printf("Bildschirm: Faktor %g, EDR moeglich %g\n", NSScreen.mainScreen.backingScaleFactor, NSScreen.mainScreen.maximumPotentialExtendedDynamicRangeColorComponentValue);
    printf("Typen: %s\n\n", [[[AVURLAsset audiovisualTypes] componentsJoinedByString:@" "] UTF8String]);
    NSArray *all = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
    if (argc > 2) { NSMutableArray *some = [NSMutableArray array]; for (int i = 2; i < argc; i++) [some addObject:[NSString stringWithUTF8String:argv[i]]]; all = some; }
    for (NSString *n in all) if (![n hasPrefix:@"."]) file([dir stringByAppendingPathComponent:n], nil);
    if (argc > 2) return 0;
    printf("\n== Falsche Endung mit Angabe des Inhalts\n");
    if (@available(macOS 14, *)) for (NSArray *p in @[@[@"ist-mp4.avi", @"video/mp4"], @[@"ist-mp4.mkv", @"video/mp4"], @[@"ohne-endung", @"video/mp4"], @[@"ist-ts.mpg", @"video/mp2t"]]) file([dir stringByAppendingPathComponent:p[0]], @{AVURLAssetOverrideMIMETypeKey: p[1]});
    printf("\n== Genaue Zeiten\n"); for (NSString *n in @[@"h264-aac.ts", @"ton.mp3", @"h264-aac.mp4"]) file([dir stringByAppendingPathComponent:n], @{AVURLAssetPreferPreciseDurationAndTimingKey: @YES});
    #define P(n) [dir stringByAppendingPathComponent:n]
    printf("\n"); hidden(P(@"h264-aac.mp4"), NO); hidden(P(@"h264-aac.mp4"), YES); hidden(P(@"hevc-hev1.mp4"), YES); swap(P(@"h264-aac.mp4"), P(@"hevc-hvc1.mp4"));
    deep(P(@"h264-aac.mp4")); deep(P(@"hevc-hvc1.mp4")); deep(P(@"h264-aac.ts")); deep(P(@"mjpeg-pcm.avi"));
    audio(P(@"h264-zwei-ton.mp4")); audio(P(@"h264-zwei-ton.mov")); gain(P(@"h264-aac.mp4"));
    printf("\nfertig\n");
  }
  return 0;
}
