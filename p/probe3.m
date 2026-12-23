// Which sound track is heard after every kind of choice? And does the factor above 100 % work?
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
typedef struct { float peak; int calls; float factor; } Level;
static Level L[8];
static void tapInit(MTAudioProcessingTapRef t, void *info, void **out) { *out = info; }
static void tapProcess(MTAudioProcessingTapRef t, CMItemCount n, MTAudioProcessingTapFlags f, AudioBufferList *b, CMItemCount *no, MTAudioProcessingTapFlags *fo) {
  if (MTAudioProcessingTapGetSourceAudio(t, n, b, fo, NULL, no) != noErr) return; Level *l = MTAudioProcessingTapGetStorage(t); l->calls++;
  for (UInt32 i = 0; i < b->mNumberBuffers; i++) { float *d = b->mBuffers[i].mData; if (d) for (UInt32 k = 0; k < b->mBuffers[i].mDataByteSize / 4; k++) { d[k] *= l->factor; if (fabsf(d[k]) > l->peak) l->peak = fabsf(d[k]); } }
}
static void hearing(AVPlayerItem *it) {
  memset(L, 0, sizeof L); NSMutableArray *a = [NSMutableArray array];
  for (AVAssetTrack *t in [it.asset tracksWithMediaType:AVMediaTypeAudio]) {
    Level *l = &L[t.trackID % 8]; l->factor = 1; MTAudioProcessingTapCallbacks cb = { kMTAudioProcessingTapCallbacksVersion_0, l, tapInit, NULL, NULL, NULL, tapProcess }; MTAudioProcessingTapRef tap = NULL;
    MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PostEffects, &tap); AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t]; p.audioTapProcessor = tap; CFRelease(tap); [a addObject:p];
  }
  AVMutableAudioMix *m = [AVMutableAudioMix audioMix]; m.inputParameters = a; it.audioMix = m;
}
static NSString *heard(AVPlayerItem *it) {
  for (int i = 0; i < 8; i++) { L[i].peak = 0; L[i].calls = 0; } spin(0.6, nil); NSMutableString *s = [NSMutableString string];
  for (AVAssetTrack *t in [it.asset tracksWithMediaType:AVMediaTypeAudio]) [s appendFormat:@" Spur%d %.3f (%d)", t.trackID, L[t.trackID % 8].peak, L[t.trackID % 8].calls];
  for (AVPlayerItemTrack *t in it.tracks) [s appendFormat:@" [%d an=%d]", t.assetTrack.trackID, t.isEnabled]; return s;
}
static AVMediaSelectionOption *option(AVAsset *a, int id) { AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible]; for (AVMediaSelectionOption *o in g.options) if ([o.propertyList[@"MediaSelectionOptionsPersistentID"] intValue] == id) return o; return nil; }
static void flags(AVPlayerItem *it, int id) { for (AVPlayerItemTrack *t in it.tracks) if ([t.assetTrack.mediaType isEqual:AVMediaTypeAudio]) t.enabled = t.assetTrack.trackID == id; }
int main(int argc, char **argv) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]; [NSApp finishLaunching]; NSString *dir = [NSString stringWithUTF8String:argv[1]];
  for (NSString *n in @[@"h264-zwei-ton.mp4", @"h264-zwei-ton.mov", @"h264-dts-aac.mp4", @"h264-aac.mp4"]) for (int automatic = 0; automatic < 2; automatic++) @autoreleasepool {
    AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:n]]]; AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:a]; hearing(it);
    AVPlayer *p = [AVPlayer new]; p.appliesMediaSelectionCriteriaAutomatically = automatic; [p replaceCurrentItemWithPlayerItem:it]; p.volume = 0.1; p.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    printf("== %s automatisch=%d\n", n.UTF8String, automatic); spin(3, ^{ return (BOOL)(it.status == AVPlayerItemStatusReadyToPlay); }); [p play]; printf("Anfang:%s\n", heard(it).UTF8String);
    AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible]; NSArray *ids = [[a tracksWithMediaType:AVMediaTypeAudio] valueForKey:@"trackID"];
    [p seekToTime:kCMTimeZero]; for (NSNumber *x in ids) { flags(it, x.intValue); printf("nur Schalter %d:%s\n", x.intValue, heard(it).UTF8String); }
    [p seekToTime:kCMTimeZero]; for (NSNumber *x in ids) { AVMediaSelectionOption *o = option(a, x.intValue); if (o) [it selectMediaOption:o inMediaSelectionGroup:g]; flags(it, x.intValue); printf("Auswahl und Schalter %d (%d):%s\n", x.intValue, o != nil, heard(it).UTF8String); }
    flags(it, 0); printf("alles aus:%s\n", heard(it).UTF8String); [p seekToTime:kCMTimeZero]; flags(it, [ids[0] intValue]); printf("wieder an:%s\n", heard(it).UTF8String); [p pause];
  }
  AVPlayerItem *it = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"h264-aac.mp4"]]]; AVPlayer *p = [AVPlayer playerWithPlayerItem:it]; p.volume = 1; [p play]; spin(0.8, nil); hearing(it); int k = [it.asset tracksWithMediaType:AVMediaTypeAudio][0].trackID % 8;
  L[k].factor = 1; printf("Faktor 1:%s\n", heard(it).UTF8String); L[k].factor = 2.5; printf("Faktor 2.5 im Lauf:%s\n", heard(it).UTF8String);
} return 0; }
