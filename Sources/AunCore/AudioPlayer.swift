import AVFoundation
import Foundation

/// 再生と、即時停止。再生し終えたチャンクを数える（会話履歴に残す範囲の判定に使う）。
public final class AudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let lock = NSLock()
    private var generation = 0
    private var pending = 0
    private var scheduledEnd: ContinuousClock.Instant?   // いま積んである音声がすべて終わる予定の時刻
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!

    public init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    public func start() throws {
        if !engine.isRunning { try engine.start() }
    }

    /// 再生待ちのチャンク数。0 になったら、すべて再生し終えた。
    public var pendingChunks: Int { lock.withLock { pending } }

    /// チャンクを再生キューに積む。戻り値は、このチャンクの音が出始める予定の時刻（口パクの同期に使う）。
    /// 積んだ音声は隙間なく続けて再生されるので、前のチャンクの終わりの予定が、次の開始になる。
    /// `finished` は再生し終えた時に呼ぶ（引数は、割り込みで捨てられていないか）。
    @discardableResult
    public func enqueue(samples: [Float], sampleRate: Double, finished: @escaping @Sendable (Bool) -> Void) -> ContinuousClock.Instant {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else { return .now }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let now = ContinuousClock.now
        let (gen, start) = lock.withLock { () -> (Int, ContinuousClock.Instant) in
            pending += 1
            let start = max(now, scheduledEnd ?? now)
            scheduledEnd = start + .seconds(Double(samples.count) / sampleRate)
            return (generation, start)
        }
        if !node.isPlaying {
            // 24kHz のバッファをそのまま流せるよう、ノードの接続形式を合わせる
            engine.connect(node, to: engine.mainMixerNode, format: fmt)
            try? self.start()
            node.play()
        }
        node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let still = self.lock.withLock { () -> Bool in
                self.pending -= 1
                return gen == self.generation
            }
            finished(still)
        }
        return start
    }

    /// 再生を止めて、キューを捨てる。
    public func stop() {
        lock.withLock { generation += 1; pending = 0; scheduledEnd = nil }
        node.stop()
    }
}
