// Loops: how long does the picture stand still when it starts again? One item that jumps back, or a second one that already waits.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
static double now(void) { return CACurrentMediaTime(); }
static AVPlayerLayer *V; static NSMutableArray *seen; // [time, frame]
static int number(void) {
  if (@available(macOS 14.4, *)) {
    CVPixelBufferRef b = [V copyDisplayedPixelBuffer]; if (!b) return -1; int f = -1;
    if (CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly) == 0) {
      BOOL planar = CVPixelBufferIsPlanar(b); size_t w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), s = planar ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b); uint8_t *p = planar ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b);
      OSType t = CVPixelBufferGetPixelFormatType(b);
      if (p && (t == '420v' || t == '420f')) { f = 0; for (int i = 0; i < 8; i++) f = f << 1 | (p[(size_t)(0.945 * h) * s + (size_t)((i + 0.5) / 8 * w)] > 120); }
      CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
    }
    CVBufferRelease(b); return f;
  }
  return -1;
}
static void spin(double limit, BOOL (^done)(void)) {
  double start = now();
  while (now() - start < limit) {
    if (done && done()) return;
    @autoreleasepool { NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.002] inMode:NSDefaultRunLoopMode dequeue:YES]; if (e) [NSApp sendEvent:e]; int f = number(); if (f >= 0 && (!seen.count || [seen.lastObject[1] intValue] != f)) [seen addObject:@[@(now()), @(f)]]; }
  }
}
static CMTime at(double s) { return CMTimeMake((int64_t)ceil(s * 1e6), 1000000); }
static void report(const char *name, int loops, double wall, double media) {
  NSMutableString *s = [NSMutableString string]; double worst = 0;
  for (NSUInteger i = 1; i < seen.count; i++) { int a = [seen[i-1][1] intValue], b = [seen[i][1] intValue]; double still = ([seen[i][0] doubleValue] - [seen[i-1][0] doubleValue]) * 1000; if (b < a) { [s appendFormat:@" %d->%d %.0f ms;", a, b, still]; } if (still > worst) worst = still; }
  printf("%s: %d Runden, verloren %.0f ms je Runde, laengstes Standbild %.0f ms, Uebergaenge%s\n", name, loops, loops ? (wall - media) / loops * 1000 : 0, worst, s.UTF8String);
}
static void onto(AVPlayer *p) { AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p]; NSView *v = NSApp.windows.firstObject.contentView; l.frame = v.bounds; [CATransaction begin]; [CATransaction setDisableActions:YES]; v.layer.sublayers = @[l]; [CATransaction commit]; V = l; }
static void jumping(AVURLAsset *a, double from, double to, const char *name) { @autoreleasepool {
  AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; if (to > 0) it.forwardPlaybackEndTime = at(to); AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.volume = 0.1; p.actionAtItemEnd = AVPlayerActionAtItemEndPause; onto(p); __block int loops = 0; double end = to > 0 ? to : CMTimeGetSeconds(a.duration);
  id x = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { loops++; it.forwardPlaybackEndTime = kCMTimeInvalid; [it seekToTime:at(from) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL f) { dispatch_async(dispatch_get_main_queue(), ^{ if (to > 0) it.forwardPlaybackEndTime = at(to); [p playImmediatelyAtRate:1]; }); }]; }];
  spin(3, ^{ return V.readyForDisplay; }); __block BOOL ok = NO; [it seekToTime:at(from) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL f) { ok = YES; }]; spin(2, ^{ return ok; }); spin(0.3, nil); [seen removeAllObjects]; double t = now(); [p playImmediatelyAtRate:1]; spin(7, nil); double wall = now() - t, media = loops * (end - from) + CMTimeGetSeconds(p.currentTime) - from; [p pause]; report(name, loops, wall, media); [NSNotificationCenter.defaultCenter removeObserver:x];
} }
static void twins(AVURLAsset *a, double from, double to, const char *name, float rate) { @autoreleasepool {
  AVPlayerItem *(^make)(void) = ^{ AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; if (to > 0) it.forwardPlaybackEndTime = at(to); if (from > 0) [it seekToTime:at(from) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:nil]; return it; };
  AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; if (to > 0) it.forwardPlaybackEndTime = at(to); AVQueuePlayer *p = [AVQueuePlayer queuePlayerWithItems:@[it]]; p.volume = 0.1; p.actionAtItemEnd = AVPlayerActionAtItemEndAdvance; onto(p); __block int loops = 0; double end = to > 0 ? to : CMTimeGetSeconds(a.duration); __block NSString *odd = @"";
  id x = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { loops++; if (p.currentItem == n.object) odd = @" (noch der alte beim Bescheid)"; [p insertItem:make() afterItem:nil]; }];
  spin(3, ^{ return V.readyForDisplay; }); __block BOOL ok = NO; [it seekToTime:at(from) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL f) { ok = YES; }]; spin(2, ^{ return ok; }); [p insertItem:make() afterItem:nil]; spin(0.4, nil); [seen removeAllObjects]; double t = now(); [p playImmediatelyAtRate:rate]; spin(7, nil); double wall = now() - t, media = loops * (end - from) + CMTimeGetSeconds(p.currentTime) - from; float r = p.rate; [p pause]; report(name, loops, wall * rate, media); printf("   Liste %d, Tempo danach %.2f, bereit %d%s\n", (int)p.items.count, r, V.readyForDisplay, odd.UTF8String);
  // While a second one waits: jump in the current one, step, and take the second one away.
  [p.currentItem seekToTime:at(from + 0.2) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:nil]; spin(0.3, nil); int f = number(); [p.currentItem stepByCount:1]; spin(0.2, nil); int g = number(); if (p.items.count > 1) [p removeItem:p.items.lastObject]; spin(0.1, nil); printf("   Sprung zu Bild %d, Schritt zu %d, Liste %d\n", f, g, (int)p.items.count);
  [NSNotificationCenter.defaultCenter removeObserver:x]; [p removeAllItems];
} }
int main(int argc, char **argv) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching]; seen = [NSMutableArray array]; NSString *dir = [NSString stringWithUTF8String:argv[1]];
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 420, 320, 180) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; w.level = NSFloatingWindowLevel; w.contentView.wantsLayer = YES; [w orderFrontRegardless];
  for (NSString *n in @[@"h264-aac.mp4", @"hevc-hvc1.mp4", @"h264-stumm.mp4", @"h264-aac.ts"]) {
    AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:n]]]; (void)a.duration; printf("== %s\n", n.UTF8String);
    jumping(a, 1.04, 1.84, "A-B, ein Film springt"); twins(a, 1.04, 1.84, "A-B, zweiter wartet", 1); jumping(a, 3.0, 0, "ab 3 s bis Ende, ein Film springt"); twins(a, 3.0, 0, "ab 3 s bis Ende, zweiter wartet", 1);
  }
  AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"h264-aac.mp4"]]]; twins(a, 1.04, 1.84, "A-B doppelt so schnell", 2); twins(a, 0, 0, "ganze Datei", 1);
} return 0; }
