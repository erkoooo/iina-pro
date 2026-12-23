// Why are some old formats black on this machine? Looks at the decoded picture, the layer and the screen.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import <QuartzCore/QuartzCore.h>
static double now(void) { return CACurrentMediaTime(); }
static double spin(double limit, BOOL (^done)(void)) {
  double start = now();
  while (now() - start < limit) {
    if (done && done()) return now() - start;
    @autoreleasepool { NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.003] inMode:NSDefaultRunLoopMode dequeue:YES]; if (e) [NSApp sendEvent:e]; }
  }
  return -1;
}
static NSString *cc(FourCharCode c) { char s[5] = { (char)(c >> 24), (char)(c >> 16), (char)(c >> 8), (char)c, 0 }; for (int i = 0; i < 4; i++) if (s[i] < 32 || s[i] > 126) return [NSString stringWithFormat:@"0x%x", (unsigned)c]; return [NSString stringWithUTF8String:s]; }
static NSString *describe(CVPixelBufferRef b) {
  if (!b) return @"keiner";
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@ %zux%zu IOSurface=%d", cc(CVPixelBufferGetPixelFormatType(b)), CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b), CVPixelBufferGetIOSurface(b) != NULL];
  // Whatever the format is, Core Image turns it into colours.
  CIContext *c = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @YES}]; CIImage *i = [CIImage imageWithCVPixelBuffer:b];
  CGImageRef g = [c createCGImage:i fromRect:i.extent]; if (!g) return [s stringByAppendingString:@" kein Bild"];
  NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithCGImage:g]; CGImageRelease(g);
  for (int k = 0; k < 4; k++) { NSUInteger p[5] = {0}; [r getPixel:p atX:(k % 2 ? 0.75 : 0.25) * r.pixelsWide y:(k / 2 ? 0.65 : 0.25) * r.pixelsHigh]; [s appendFormat:@" %02x%02x%02x", (int)p[0], (int)p[1], (int)p[2]]; }
  return s;
}
static NSWindow *W;
static NSString *screen(void) {
  NSRect f = W.frame; double top = NSMaxY(NSScreen.screens[0].frame) - NSMaxY(f); NSTask *t = [NSTask new]; t.launchPath = @"/usr/sbin/screencapture";
  t.arguments = @[@"-x", [NSString stringWithFormat:@"-R%d,%d,%d,%d", (int)f.origin.x, (int)top, (int)f.size.width, (int)f.size.height], @"/tmp/look.png"]; [t launch]; [t waitUntilExit];
  NSBitmapImageRep *r = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@"/tmp/look.png"]]; NSMutableString *s = [NSMutableString string];
  for (int k = 0; k < 4; k++) { NSUInteger p[5] = {0}; [r getPixel:p atX:(k % 2 ? 0.75 : 0.25) * r.pixelsWide y:(k / 2 ? 0.65 : 0.25) * r.pixelsHigh]; [s appendFormat:@" %02x%02x%02x", (int)p[0], (int)p[1], (int)p[2]]; }
  return s;
}
typedef struct { float peak; int calls; } Level;
static void tapInit(MTAudioProcessingTapRef t, void *info, void **out) { *out = info; }
static void tapProcess(MTAudioProcessingTapRef t, CMItemCount n, MTAudioProcessingTapFlags f, AudioBufferList *b, CMItemCount *no, MTAudioProcessingTapFlags *fo) {
  if (MTAudioProcessingTapGetSourceAudio(t, n, b, fo, NULL, no) != noErr) return; Level *l = MTAudioProcessingTapGetStorage(t); l->calls++;
  for (UInt32 i = 0; i < b->mNumberBuffers; i++) { float *d = b->mBuffers[i].mData; if (d) for (UInt32 k = 0; k < b->mBuffers[i].mDataByteSize / 4; k++) if (fabsf(d[k]) > l->peak) l->peak = fabsf(d[k]); }
}
static void loud(NSString *path, float volume) {
  AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:path]]; AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; static Level l; l.peak = 0; l.calls = 0;
  MTAudioProcessingTapCallbacks cb = { kMTAudioProcessingTapCallbacksVersion_0, &l, tapInit, NULL, NULL, NULL, tapProcess }; MTAudioProcessingTapRef tap = NULL; MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PostEffects, &tap);
  AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:[a tracksWithMediaType:AVMediaTypeAudio][0]]; [p setVolume:volume atTime:kCMTimeZero]; p.audioTapProcessor = tap;
  AVMutableAudioMix *m = [AVMutableAudioMix audioMix]; m.inputParameters = @[p]; it.audioMix = m; AVPlayer *pl = [AVPlayer playerWithPlayerItem:it]; [pl play]; spin(1.2, nil); [pl pause]; printf("Lautstaerke %.1f im Player: Spitze %.3f (%d)\n", volume, l.peak, l.calls);
}
int main(int argc, char **argv) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching];
  NSString *dir = [NSString stringWithUTF8String:argv[1]];
  W = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 420, 320, 180) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; W.level = NSFloatingWindowLevel; W.contentView.wantsLayer = YES; W.contentView.layer.backgroundColor = NSColor.blackColor.CGColor; [W orderFrontRegardless];
  for (int i = 2; i < argc; i++) @autoreleasepool {
    NSString *n = [NSString stringWithUTF8String:argv[i]]; AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:n]]]; AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a];
    AVPlayerItemVideoOutput *o = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:nil]; BOOL with = getenv("OUTPUT") != NULL; if (with) [it addOutput:o];
    id x = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification object:it queue:nil usingBlock:^(NSNotification *no) { printf("  bricht ab: %s\n", [[no.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey] description] UTF8String]); }];
    AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.volume = 0.1; AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:p]; l.frame = W.contentView.bounds; [CATransaction begin]; [CATransaction setDisableActions:YES]; W.contentView.layer.sublayers = @[l]; [CATransaction commit];
    spin(3, ^{ return l.readyForDisplay; }); [p play]; spin(1.1, nil); [p pause]; spin(0.2, nil);
    printf("%s: Zeit %.2f\n  Schirm:%s\n", n.UTF8String, CMTimeGetSeconds(p.currentTime), screen().UTF8String);
    if (with) { CMTime at = kCMTimeZero; CVPixelBufferRef b = [o copyPixelBufferForItemTime:p.currentTime itemTimeForDisplay:&at]; printf("  Ausgang: %s\n", describe(b).UTF8String); if (b) CVBufferRelease(b); }
    if (@available(macOS 14.4, *)) { if ([l respondsToSelector:@selector(copyDisplayedPixelBuffer)]) { CVPixelBufferRef b = [l copyDisplayedPixelBuffer]; printf("  Ebene:   %s\n", describe(b).UTF8String); if (b) CVBufferRelease(b); } else printf("  Ebene: keine Abfrage\n"); }
    AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:a]; g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero; NSError *e = nil; CGImageRef c = [g copyCGImageAtTime:CMTimeMake(1, 1) actualTime:NULL error:&e];
    if (c) { NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithCGImage:c]; printf("  Einzelbild:"); for (int k = 0; k < 4; k++) { NSUInteger q[5] = {0}; [r getPixel:q atX:(k % 2 ? 0.75 : 0.25) * r.pixelsWide y:(k / 2 ? 0.65 : 0.25) * r.pixelsHigh]; printf(" %02x%02x%02x", (int)q[0], (int)q[1], (int)q[2]); } printf("\n"); CGImageRelease(c); } else printf("  Einzelbild: %s\n", e.description.UTF8String);
    [NSNotificationCenter.defaultCenter removeObserver:x]; [p replaceCurrentItemWithPlayerItem:nil];
  }
  loud([dir stringByAppendingPathComponent:@"h264-aac.mp4"], 1); loud([dir stringByAppendingPathComponent:@"h264-aac.mp4"], 2.5);
} return 0; }
