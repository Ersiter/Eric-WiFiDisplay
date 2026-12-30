import AVFoundation
import ScreenCaptureKit

// Capture only the system picker selection or the dedicated extended display.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let encoder: H264Encoder
    let audio: AACADTSAudioEncoder?
    let mux: MPEGTSMuxer
    let videoQueue = DispatchQueue(label: "com.ersiter.wfd.video", qos: .userInteractive)
    let audioQueue = DispatchQueue(label: "com.ersiter.wfd.audio", qos: .userInteractive)
    private var pendingPCM = Data()
    private var stream: SCStream?
    private var extensionID: CGDirectDisplayID?
    private let format: Format
    private let shareAudio: Bool
    var onFailure: ((String) -> Void)?

    init(format f: Format, media: RTPOutput, shareAudio: Bool) throws {
        format = f
        self.shareAudio = shareAudio
        let mux = MPEGTSMuxer(useAAC: f.aac, profile: f.high ? 100 : 66, level: UInt8(f.level)) { media.send($0) }
        self.mux = mux
        encoder = try H264Encoder(width: f.width, height: f.height, fps: f.fps, profile: f.profile) {
            mux.writeVideoAccessUnit($0, pts90k: $1, isKeyframe: $2)
        }
        if f.aac && shareAudio {
            audio = try AACADTSAudioEncoder { mux.writeAudioAAC($0, pts90k: $1) }
        } else { audio = nil }
        super.init()
    }

    func start(_ filter: SCContentFilter, extensionID: CGDirectDisplayID?) async throws {
        self.extensionID = extensionID
        let config = SCStreamConfiguration()
        config.width = format.width
        config.height = format.height
        config.preservesAspectRatio = true
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(format.fps))
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.capturesAudio = shareAudio
        config.sampleRate = 48000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        let source = SCStream(filter: filter, configuration: config, delegate: self)
        try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if shareAudio { try source.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue) }
        try await source.startCapture()
        if Task.isCancelled {
            try? await source.stopCapture()
            throw CancellationError()
        }
        stream = source
    }

    func stop() async {
        let source = stream
        stream = nil
        try? await source?.stopCapture()
        videoQueue.sync { encoder.finish() }
    }

    func update(_ filter: SCContentFilter) async throws {
        try await stream?.updateContentFilter(filter)
        encoder.requestIDR()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error.localizedDescription) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, sampleBuffer.dataReadiness == .ready,
              sampleBuffer.presentationTimeStamp.isNumeric else { return }
        let pts = sampleBuffer.presentationTimeStamp
        if type == .screen {
            if let id = extensionID, CGDisplayIsActive(id) == 0 || CGDisplayIsInMirrorSet(id) != 0 { return }
            guard let pixel = sampleBuffer.imageBuffer else { return }
            encoder.encode(pixelBuffer: pixel, pts: pts)
        } else if type == .audio {
            let ticks = UInt64(max(0, pts.convertScale(90000, method: .default).value))
            let frames = sampleBuffer.numSamples
            guard frames > 0, let desc = sampleBuffer.formatDescription?.audioStreamBasicDescription,
                  desc.mSampleRate == 48000, desc.mChannelsPerFrame == 2,
                  desc.mFormatFlags & kAudioFormatFlagIsFloat != 0, desc.mBitsPerChannel == 32 else { return }
            try? sampleBuffer.withAudioBufferList { list, _ in
                let planar = desc.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                guard list.count == (planar ? 2 : 1),
                      list.allSatisfy({ $0.mData != nil && Int($0.mDataByteSize) >= frames * (planar ? 4 : 8) }) else { return }
                let left = list[0].mData!.assumingMemoryBound(to: Float.self)
                let right = planar ? list[1].mData!.assumingMemoryBound(to: Float.self) : left + 1
                let stride = planar ? 1 : 2
                var samples = [Int16](repeating: 0, count: frames * 2)
                for i in 0..<frames {
                    samples[2*i] = Int16(clamping: Int(max(-1, min(1, left[i * stride])) * 32767))
                    samples[2*i + 1] = Int16(clamping: Int(max(-1, min(1, right[i * stride])) * 32767))
                }
                appendPCM(samples, ticks: ticks)
            }
        }
    }

    func appendPCM(_ samples: [Int16], ticks: UInt64) {
        if let audio { audio.pushInterleavedInt16(samples, pts90k: ticks); return }
        var start = Int64(ticks) - Int64(pendingPCM.count / 4) * 90000 / 48000
        samples.map(\.bigEndian).withUnsafeBytes { pendingPCM.append(contentsOf: $0) }
        while pendingPCM.count >= 3840 {
            mux.writeAudioLPCM(Data(pendingPCM.prefix(3840)), pts90k: UInt64(max(0, start)))
            pendingPCM.removeFirst(3840)
            start += 1800
        }
    }
}
