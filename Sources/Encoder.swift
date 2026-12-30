// Adapted from aleramosdev, ForbiddenItlwm commit 3935173, tools/miracast-bridge. GPL-2.0.
import Foundation
import CoreVideo
import CoreMedia
import VideoToolbox
import AudioToolbox
import ScreenCaptureKit
import Darwin

final class H264Encoder {
    private var session: VTCompressionSession?
    private let width: Int32
    private let height: Int32
    private let fps: Int32
    private let bitrate: Int32
    private var forceNextIDR = false
    private let lock = NSLock()

    let onEncodedFrame: (Data, UInt64, Bool) -> Void
    init(width: Int, height: Int, fps: Int, profile: CFString, bitrateMbps: Int = 8, onEncodedFrame: @escaping (Data, UInt64, Bool) -> Void) throws {
        self.width = Int32(width)
        self.height = Int32(height)
        self.fps = Int32(fps)
        self.bitrate = Int32(bitrateMbps * 1_000_000)
        self.onEncodedFrame = onEncodedFrame

        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true
        ]
        let srcAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height
        ]

        var s: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: self.width,
            height: self.height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: srcAttrs as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &s
        )
        guard status == noErr, let comp = s else {
            throw NSError(domain: "VideoToolbox", code: Int(status))
        }
        self.session = comp

        // Ultra-low-latency Miracast profile: real-time, zero B-frames, periodic IDR
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_ProfileLevel, value: profile)
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps))
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1.0))
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: self.bitrate))
        let maxBytesPerSec = Int(Double(self.bitrate) / 8.0 * 1.35)
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_DataRateLimits, value: [NSNumber(value: maxBytesPerSec), NSNumber(value: 1.0)] as CFArray)
        VTSessionSetProperty(comp, key: kVTCompressionPropertyKey_MaxFrameDelayCount, value: NSNumber(value: 0))

        let ready = VTCompressionSessionPrepareToEncodeFrames(comp)
        if ready != noErr {
            VTCompressionSessionInvalidate(comp)
            throw NSError(domain: "VideoToolbox", code: Int(ready))
        }
    }

    deinit { finish() }

    func requestIDR() {
        lock.lock()
        forceNextIDR = true
        lock.unlock()
    }

    func encode(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        guard let comp = session else { return }
        lock.lock()
        let forceIDR = forceNextIDR
        forceNextIDR = false
        lock.unlock()

        let props: CFDictionary? = forceIDR ? ([kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary) : nil

        VTCompressionSessionEncodeFrame(comp, imageBuffer: pixelBuffer, presentationTimeStamp: pts, duration: CMTime(value: 1, timescale: fps), frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sampleBuffer in
            guard let self = self, status == noErr, let sb = sampleBuffer else { return }
            self.emitAnnexB(sampleBuffer: sb)
        }
    }

    func finish() {
        if let comp = session {
            VTCompressionSessionCompleteFrames(comp, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(comp)
            session = nil
        }
    }

    private func emitAnnexB(sampleBuffer: CMSampleBuffer) {
        guard let dataBuf = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }

        var out = Data()
        // Annex-B Access Unit Delimiter (AUD) required by MPEG-TS H.264 / WFD R1
        out.append(contentsOf: [0x00, 0x00, 0x00, 0x01, 0x09, 0x10])

        if isKeyframe, let fmt = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var paramCount = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &paramCount, nalUnitHeaderLengthOut: nil)
            for idx in 0..<paramCount {
                var ptr: UnsafePointer<UInt8>?
                var len = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: idx, parameterSetPointerOut: &ptr, parameterSetSizeOut: &len, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
                   let p = ptr, len > 0 {
                    out.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
                    out.append(p, count: len)
                }
            }
        }

        let totalLen = CMBlockBufferGetDataLength(dataBuf)
        var dataPtr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferIsRangeContiguous(dataBuf, atOffset: 0, length: totalLen),
              CMBlockBufferGetDataPointer(dataBuf, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &dataPtr) == noErr,
              let base = dataPtr else { return }

        var offset = 0
        while offset + 4 <= totalLen {
            let b0 = UInt32(UInt8(bitPattern: base[offset]))
            let b1 = UInt32(UInt8(bitPattern: base[offset + 1]))
            let b2 = UInt32(UInt8(bitPattern: base[offset + 2]))
            let b3 = UInt32(UInt8(bitPattern: base[offset + 3]))
            let nalLen = Int((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
            offset += 4
            if nalLen <= 0 || offset + nalLen > totalLen { return }
            out.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
            out.append(UnsafeRawPointer(base.advanced(by: offset)).assumingMemoryBound(to: UInt8.self), count: nalLen)
            offset += nalLen
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let pts90k = UInt64(max(0, CMTimeConvertScale(pts, timescale: 90000, method: .default).value))
        onEncodedFrame(out, pts90k, isKeyframe)
    }
}

final class AACADTSAudioEncoder {
    private var converter: AudioConverterRef?
    private var pcmRing = [Int16]() // interleaved stereo Int16 @ 48 kHz (2048 Int16 = 1024 stereo frames = 21.33 ms)
    private let onADTSFrame: (Data, UInt64) -> Void

    init(bitrate: UInt32 = 128_000, onADTSFrame: @escaping (Data, UInt64) -> Void) throws {
        self.onADTSFrame = onADTSFrame
        var inDesc = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var outDesc = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue),
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var conv: AudioConverterRef?
        let st = AudioConverterNew(&inDesc, &outDesc, &conv)
        guard st == noErr, let c = conv else {
            throw NSError(domain: "AudioToolbox", code: Int(st))
        }
        var br = bitrate
        AudioConverterSetProperty(c, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &br)
        self.converter = c
    }

    deinit {
        if let c = converter { AudioConverterDispose(c) }
    }

    func pushInterleavedInt16(_ samples: [Int16], pts90k: UInt64) {
        let start = max(0, Int64(pts90k) - Int64(pcmRing.count / 2) * 90000 / 48000)
        pcmRing.append(contentsOf: samples)
        let samplesPerAAC = 1024 * 2 // 1024 stereo frames = 2048 Int16 samples
        var frameIdx: UInt64 = 0
        while pcmRing.count >= samplesPerAAC {
            let chunk = Array(pcmRing.prefix(samplesPerAAC))
            pcmRing.removeFirst(samplesPerAAC)
            if let adts = encode1024Frames(chunk) {
                // 1024 samples @ 48 kHz = 1920 ticks @ 90 kHz
                onADTSFrame(adts, UInt64(start) + frameIdx * 1920)
            }
            frameIdx += 1
        }
    }

    private func encode1024Frames(_ pcm: [Int16]) -> Data? {
        guard let conv = converter else { return nil }
        var outBuf = [UInt8](repeating: 0, count: 2048)
        var outPktCount: UInt32 = 1
        var outPktDesc = AudioStreamPacketDescription()

        // Pin input PCM buffer in heap memory for the entire duration of AudioConverterFillComplexBuffer
        let byteCount = pcm.count * MemoryLayout<Int16>.size
        let pinnedPCM = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 4)
        defer { pinnedPCM.deallocate() }
        pcm.withUnsafeBytes { src in
            if let base = src.baseAddress {
                pinnedPCM.copyMemory(from: base, byteCount: byteCount)
            }
        }

        final class InputBox {
            let ptr: UnsafeMutableRawPointer
            let byteCount: Int
            let frameCount: UInt32
            var consumed = false
            init(ptr: UnsafeMutableRawPointer, byteCount: Int, frameCount: UInt32) {
                self.ptr = ptr
                self.byteCount = byteCount
                self.frameCount = frameCount
            }
        }
        let box = InputBox(ptr: pinnedPCM, byteCount: byteCount, frameCount: UInt32(pcm.count / 2))
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }

        let proc: AudioConverterComplexInputDataProc = { _, ioNumberDataPackets, ioData, _, inUserData in
            guard let userData = inUserData else { return -50 }
            let b = Unmanaged<InputBox>.fromOpaque(userData).takeUnretainedValue()
            if b.consumed {
                ioNumberDataPackets.pointee = 0
                return noErr
            }
            b.consumed = true
            ioNumberDataPackets.pointee = b.frameCount
            ioData.pointee.mNumberBuffers = 1
            ioData.pointee.mBuffers.mNumberChannels = 2
            ioData.pointee.mBuffers.mDataByteSize = UInt32(b.byteCount)
            ioData.pointee.mBuffers.mData = b.ptr
            return noErr
        }

        let status: OSStatus = outBuf.withUnsafeMutableBytes { outPtr in
            var outList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 2,
                    mDataByteSize: UInt32(outPtr.count),
                    mData: outPtr.baseAddress
                )
            )
            return AudioConverterFillComplexBuffer(
                conv,
                proc,
                unmanaged.toOpaque(),
                &outPktCount,
                &outList,
                &outPktDesc
            )
        }
        guard status == noErr, outPktCount == 1, outPktDesc.mDataByteSize > 0 else { return nil }

        let rawLen = Int(outPktDesc.mDataByteSize)
        let adtsLen = 7 + rawLen
        // ISO/IEC 13818-7 MPEG-2 ADTS header (ID=1 -> 0xF9, required by LG libpf-miracastplugin mpegversion=2!):
        // AAC-LC (profile=2 -> 1), 48 kHz (freqIdx=3), 2 ch (chCfg=2)
        var adts = Data(capacity: adtsLen)
        adts.append(0xFF)
        adts.append(0xF9)
        adts.append(0x4C) // (1<<6) | (3<<2) | 0
        adts.append(UInt8(0x80 | ((adtsLen >> 11) & 0x03)))
        adts.append(UInt8((adtsLen >> 3) & 0xFF))
        adts.append(UInt8(((adtsLen & 0x07) << 5) | 0x1F))
        adts.append(0xFC)
        adts.append(contentsOf: outBuf[0..<rawLen])
        return adts
    }
}
