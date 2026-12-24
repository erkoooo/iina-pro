# What can this machine do, and how do the newest interfaces look exactly?
F="$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks"; echo "$F"
ls "$F/VideoToolbox.framework/Headers"
for h in "$F"/VideoToolbox.framework/Headers/VTFrameProcessor*.h; do echo "#### $(basename "$h")"; cat "$h"; done
cat > /tmp/kann.swift <<'S'
import AVFoundation
import CoreML
import Metal
import VideoToolbox
import Vision
if let d = MTLCreateSystemDefaultDevice() { print("Metal:", d.name, "apple7", d.supportsFamily(.apple7), "metal3", d.supportsFamily(.metal3), "gemeinsam", d.hasUnifiedMemory) } else { print("Metal: nein") }
#if arch(arm64)
if #available(macOS 15.4, *) {
  print("Bildrate:", VTFrameRateConversionConfiguration.isSupported, "Fluss:", VTOpticalFlowConfiguration.isSupported)
  if let c = VTFrameRateConversionConfiguration(frameWidth: 1920, frameHeight: 1080, usePrecomputedFlow: false, qualityPrioritization: .normal, revision: VTFrameRateConversionConfiguration.defaultRevision) {
    print("Quelle:", c.sourcePixelBufferAttributes); print("Ziel:", c.destinationPixelBufferAttributes)
  }
}
if #available(macOS 26.0, *) {
  print("schnell zwischen:", VTLowLatencyFrameInterpolationConfiguration.isSupported, "schnell groß:", VTLowLatencySuperResolutionScalerConfiguration.isSupported, "groß:", VTSuperResolutionScalerConfiguration.isSupported)
  if VTSuperResolutionScalerConfiguration.isSupported { print("Stufen:", VTSuperResolutionScalerConfiguration.supportedScaleFactors) }
}
#endif
for d in MLModel.availableComputeDevices { print("ML:", d) }
S
xcrun swiftc -O -target "$(uname -m)-apple-macos15.0" /tmp/kann.swift -o /tmp/kann 2>&1 | head -40; /tmp/kann
xcrun -f coremlcompiler
for u in https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/main/DepthAnythingV2SmallF16.mlpackage/Manifest.json https://github.com/PeterL1n/RobustVideoMatting/releases/download/v1.0.0/rvm_mobilenetv3_1280x720_s0.375_fp16.mlmodel; do curl -sIL -m 20 "$u" | grep -i "^HTTP\|content-length" | tail -2; done
