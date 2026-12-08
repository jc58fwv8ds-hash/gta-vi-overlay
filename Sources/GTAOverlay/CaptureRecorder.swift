import AVFoundation
import Foundation
import QuartzCore

enum RecorderError: LocalizedError {
    case cannotAddInput
    case alreadyRecording
    var errorDescription: String? {
        switch self {
        case .cannotAddInput: "The recording writer could not accept its inputs."
        case .alreadyRecording: "A recording is already in progress or still finishing."
        }
    }
}

/// Writes the live capture to an .mp4 (H.264 + AAC) outside the repository.
/// A recording only counts as complete when its audio track carries samples;
/// the caller checks `audioSamples` in the stop result.
///
/// Samples are appended pull-style: incoming buffers wait in a short pending
/// list and are drained whenever the writer input reports ready. The naive
/// push pattern (append on arrival, drop when not ready) lost ~10% of frames
/// at 1080p and ~28% at 4K, because the encoder is only ever briefly behind;
/// a one-second cushion absorbs those stalls. The file timeline is anchored
/// to the samples' own timestamps, so buffering never shifts A/V sync.
///
/// `expectsMediaDataInRealTime` stays false on both inputs (review
/// item 21, re-verified in Phase 3): with pull-style feeding the
/// writer only receives samples from the drain loop when it reports
/// ready, so its real-time drop logic would only double-drop on top
/// of ours. Measured loss with this setup is 0.2% of frames.
final class CaptureRecorder {
    struct Result {
        /// The recording's identity, assigned at start: the
        /// app delegate applies each recording's outcome once,
        /// and only to the recording it belongs to (third
        /// review P0-02).
        let id: UUID
        let url: URL
        let videoFrames: Int
        let droppedVideoFrames: Int
        let audioSamples: Int
        /// Audio samples that never made it into the file: admission
        /// rejections, failed appends and whatever was still pending
        /// when the stop deadline passed (review item 10).
        let droppedAudioSamples: Int
        let durationSeconds: Double
        /// Length of the audio track from its sample count and
        /// the input's actual sample rate (second review P1-10:
        /// at a hardcoded 48 kHz, a 44.1 kHz input's healthy
        /// three minutes measured as ~165 s and tripped the gap
        /// warning).
        let audioDurationSeconds: Double
        /// Span the written audio covers on the file timeline,
        /// first sample's PTS to last sample's end. A mid-stream
        /// hole leaves the totals plausible but stretches this
        /// span past audioDurationSeconds, which is how the
        /// caller detects it (second review P1-10).
        let audioSpanSeconds: Double
    }

    /// The single outcome of a recording, delivered exactly
    /// once through `deliverOutcome`. Success and failure both
    /// carry the recording's ID: expressing failure as a nil
    /// result lost the ID, and a detached recording's late
    /// failure then ran the app delegate's state-resetting
    /// path unconditionally, killing the live recording's
    /// stop timer (fourth review P0).
    enum Outcome {
        case saved(Result)
        case failed(id: UUID, reason: String)

        var id: UUID {
            switch self {
            case .saved(let result):
                return result.id
            case .failed(let id, _):
                return id
            }
        }
    }

    var onDiagnostic: ((String, [String: Any]) -> Void)?

    private let queue = DispatchQueue(label: "GTAOverlay.recorder", qos: .userInitiated)
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var sessionStart: CMTime?
    private var lastVideoPTS: CMTime?
    private var videoFrames = 0
    private var droppedVideoFrames = 0
    private var audioSamples = 0
    /// The input stream's actual sample rate, read from the
    /// first written buffer's format description; nil until
    /// then (the duration math falls back to 48 kHz).
    private var audioSampleRate: Double?
    /// Timeline span of the written audio, for mid-stream gap
    /// detection (see Result.audioSpanSeconds).
    private var firstAudioPTS: CMTime?
    private var lastAudioPTS: CMTime?
    private var lastAudioDuration: CMTime = .zero
    private var failureReported = false
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingAudio: [CMSampleBuffer] = []
    private var droppedAudioSamples = 0
    /// Addendum 33: samples the PTS guard dropped (see drainVideo).
    private var ptsGuardVideoDrops = 0
    private var ptsGuardAudioDrops = 0
    private var ptsGuardLoggedVideo = false
    private var ptsGuardLoggedAudio = false
    /// Admission control (review item 6): samples are counted
    /// synchronously in appendVideo/appendAudio, BEFORE the block is
    /// queued, so a stalled encoder cannot grow the recorder queue
    /// without bound — the old check ran inside the queued block,
    /// after the queue had already absorbed the sample. Admitted
    /// samples are released as the drain loops consume them or the
    /// stop path discards them; rejections are counted here and
    /// folded into the stop result.
    private let admissionLock = NSLock()
    private var admittedVideo = 0
    private var admittedAudio = 0
    private var admissionDroppedVideo = 0
    private var admissionDroppedAudio = 0
    /// Mirror of `generation` under the admission lock, so the
    /// admit calls (which run on capture threads) can tag each
    /// sample with the recording it belongs to (review P0-03).
    private var admissionGeneration = 0
    /// Whether samples may be admitted at all. Admission used
    /// to check only the backlog size, so samples arriving
    /// before start or during/after a stop were counted as
    /// admission drops of a recording they never belonged to
    /// (second review P0-03, remaining part). Opened by start,
    /// closed the moment a stop is requested; guarded by
    /// admissionLock like the counters it protects.
    private var admissionOpen = false
    private enum State { case idle, recording, finishing }
    private var state: State = .idle
    /// Stop requests that arrived while a finish was already in
    /// flight (review P0-01): they join the in-flight finish and
    /// all receive its single outcome, instead of an instant
    /// failure that callers read as "nothing was recording".
    private var stopCompletions: [(Outcome) -> Void] = []
    /// The recording whose finishWriting callback is being
    /// awaited, watched by a deadline in finishStop: a callback
    /// that never arrives would otherwise keep this recorder in
    /// the registry forever and block quitting (fourth review
    /// 1R.2 item 8). Cleared when the outcome is delivered.
    private var finishWatchdogID: UUID?
    /// Identifies the current recording; bumped at every start.
    /// Append blocks run on this queue and drop samples whose
    /// admission tag no longer matches (review P0-03).
    private var generation = 0
    /// Process-unique identity of the current recording,
    /// reassigned at every start and carried into the stop
    /// result, so the layers above can route each outcome to
    /// the recording it belongs to (third review P0-02).
    /// Written on the recorder queue at start; the registry
    /// keys on it, so it is also read there.
    private(set) var recordingID = UUID()
    private(set) var outputURL: URL?

    /// ~2 s of video and ~4 s of audio can wait for the encoder to catch up.
    private let maxPendingVideo = 60
    private let maxPendingAudio = 200

    var isRecording: Bool { queue.sync { state == .recording } }
    /// True while a recording exists that has not finished
    /// writing (recording or finishing); quitting or relaunching
    /// in this state would lose the file (review item P0-01).
    var hasUnfinishedRecording: Bool { queue.sync { state != .idle } }
    /// Whether the writer session has begun (the first frame
    /// has anchored it). The capture source holds subtitle
    /// burn-in until this is true: recordings that began on a
    /// composited frame died seconds in, while sessions
    /// anchored on an original capture frame accepted
    /// composited frames indefinitely (2026-11-28 live
    /// failures, recordings 2 and 4 of their processes).
    var isSessionStarted: Bool { queue.sync { sessionStart != nil } }

    // MARK: - Process-wide registry of unfinished recordings
    //
    // A recorder whose input was switched or closed keeps
    // finishing in the background, detached from whatever input
    // is current by then. The app-level guards (quit, self-
    // relaunch) cannot reach it through the current input, and
    // quitting used to kill its save mid-write (third review
    // P0-01). Every recorder therefore registers at start and
    // unregisters when its stop result is delivered — the one
    // point every finish path passes through. Registration
    // holds a strong reference: a detached recorder must not
    // deallocate mid-finish, or its result (and the save it
    // describes) is lost with it (third review P0-02).
    private static let liveRecordingsLock = NSLock()
    private static var liveRecorders: [UUID: CaptureRecorder] = [:]
    static var hasAnyUnfinishedRecording: Bool {
        liveRecordingsLock.lock()
        defer { liveRecordingsLock.unlock() }
        return !liveRecorders.isEmpty
    }
    private func noteRecordingBecameLive() {
        Self.liveRecordingsLock.lock()
        Self.liveRecorders[recordingID] = self
        Self.liveRecordingsLock.unlock()
    }
    private func noteRecordingSettled() {
        Self.liveRecordingsLock.lock()
        Self.liveRecorders[recordingID] = nil
        Self.liveRecordingsLock.unlock()
    }

    func start(url: URL, width: Int, height: Int, frameRate: Double,
               expectedWidth: Int? = nil, expectedHeight: Int? = nil) throws {
        try queue.sync {
            guard state == .idle else { throw RecorderError.alreadyRecording }
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            // Addendum 18 (2026-12-02 (Wed)): write a fragmented
            // MP4. A plain MP4 only gains its index (moov) when
            // the writer finishes, so a process that dies mid-
            // recording — the 22:11 crash, or a restart for an
            // update — takes the whole take with it: the 21:53
            // recording lost its prison-pickup cutscene that way
            // (1.7 GB of frames, no moov, unplayable). With a
            // five-second fragment interval the file on disk is
            // valid up to the last completed fragment no matter
            // how the process ends.
            writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
            // Quality first: High-profile H.264 with the bit rate scaled to
            // the captured pixel count (40 Mbps at 1080p, up to 100 Mbps at
            // 4K) and explicit BT.709 color tags, so players do not
            // reinterpret the colors with a wrong matrix (the untagged
            // default shifts hues noticeably).
            let pixelRatio = Double(width * height) / Double(1920 * 1080)
            let bitRate = Int(min(100_000_000, max(40_000_000, 40_000_000 * pixelRatio)))
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoAverageBitRateKey: bitRate,
                    AVVideoMaxKeyFrameIntervalKey: max(30, Int(frameRate.rounded()) * 2),
                    AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded())
                ]
            ])
            // Pull-style feeding (see the class note): the writer must not
            // apply its own real-time dropping on top of ours.
            video.expectsMediaDataInRealTime = false
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ])
            audio.expectsMediaDataInRealTime = false
            guard writer.canAdd(video), writer.canAdd(audio) else {
                throw RecorderError.cannotAddInput
            }
            writer.add(video)
            writer.add(audio)
            self.writer = writer
            self.videoInput = video
            self.audioInput = audio
            self.outputURL = url
            self.sessionStart = nil
            self.lastVideoPTS = nil
            self.videoFrames = 0
            self.droppedVideoFrames = 0
            self.audioSamples = 0
            self.audioSampleRate = nil
            self.firstAudioPTS = nil
            self.lastAudioPTS = nil
            self.lastAudioDuration = .zero
            self.droppedAudioSamples = 0
            self.failureReported = false
            self.pendingVideo = []
            self.pendingAudio = []
            self.admissionLock.lock()
            self.admittedVideo = 0
            self.admittedAudio = 0
            self.admissionDroppedVideo = 0
            self.admissionDroppedAudio = 0
            self.admissionGeneration += 1
            self.admissionOpen = true
            self.admissionLock.unlock()
            self.generation = self.admissionGeneration
            self.recordingID = UUID()
            self.state = .recording
            self.noteRecordingBecameLive()
            // The configured record names both dimension
            // roles (fourth review 4R.1): the writer's settings
            // (width/height) and what the device format
            // promised (expected_*), so a divergence between
            // promise and configuration is visible in the log
            // instead of only in the saved file.
            self.onDiagnostic?("recording_configured",
                               ["width": width, "height": height,
                                "expected_width": expectedWidth ?? width,
                                "expected_height": expectedHeight ?? height,
                                "bit_rate": bitRate, "frame_rate": frameRate])
        }
    }

    /// Synchronous admission (review item 6): the recording's
    /// generation tag when the sample may be queued, nil when the
    /// admitted backlog is full and the sample is rejected (and
    /// counted) instead.
    private func admitVideo() -> Int? {
        admissionLock.lock()
        defer { admissionLock.unlock() }
        guard admissionOpen else { return nil }
        guard admittedVideo < maxPendingVideo else {
            admissionDroppedVideo += 1
            return nil
        }
        admittedVideo += 1
        return admissionGeneration
    }

    private func admitAudio(samples count: Int) -> Int? {
        admissionLock.lock()
        defer { admissionLock.unlock() }
        guard admissionOpen else { return nil }
        guard admittedAudio < maxPendingAudio else {
            admissionDroppedAudio += count
            return nil
        }
        admittedAudio += 1
        return admissionGeneration
    }

    /// Releases admitted samples the drain loops consumed or the
    /// stop path discarded. Runs wherever the consumer runs.
    private func releaseAdmission(video: Int, audio: Int) {
        admissionLock.lock()
        admittedVideo = max(0, admittedVideo - video)
        admittedAudio = max(0, admittedAudio - audio)
        admissionLock.unlock()
    }

    /// Generation-checked release for the append paths: a sample
    /// admitted under a previous recording must not eat the
    /// current recording's admission budget — its counters were
    /// reset when the new recording started (review P0-03).
    private func releaseAdmission(gen: Int, video: Int, audio: Int) {
        admissionLock.lock()
        if gen == admissionGeneration {
            admittedVideo = max(0, admittedVideo - video)
            admittedAudio = max(0, admittedAudio - audio)
        }
        admissionLock.unlock()
    }

    func appendVideo(_ sample: CMSampleBuffer) {
        guard let gen = admitVideo() else { return }
        queue.async { [weak self] in
            guard let self else { return }
            guard self.state == .recording, gen == self.generation else {
                self.releaseAdmission(gen: gen, video: 1, audio: 0)
                return
            }
            if self.pendingVideo.count >= self.maxPendingVideo {
                // Backstop only: admission already bounds the total
                // of queued-plus-pending samples.
                self.droppedVideoFrames += 1
                self.releaseAdmission(gen: gen, video: 1, audio: 0)
                return
            }
            self.pendingVideo.append(sample)
            self.beginSessionIfNeeded()
            self.drainVideo()
        }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        guard let gen = admitAudio(samples: CMSampleBufferGetNumSamples(sample))
        else { return }
        queue.async { [weak self] in
            guard let self else { return }
            guard self.state == .recording, gen == self.generation,
                  self.sessionStart != nil else {
                self.releaseAdmission(gen: gen, video: 0, audio: 1)
                return
            }
            if self.pendingAudio.count < self.maxPendingAudio {
                self.pendingAudio.append(sample)
            } else {
                // Counted, not silent: audio loss used to vanish here
                // without a trace (review item 10).
                self.droppedAudioSamples += CMSampleBufferGetNumSamples(sample)
                self.releaseAdmission(gen: gen, video: 0, audio: 1)
            }
            self.drainAudio()
        }
    }

    /// Starts the writer on the first video frame and hooks the pull-style
    /// ready handlers. Runs on the recorder queue.
    private func beginSessionIfNeeded() {
        guard sessionStart == nil, let writer, let first = pendingVideo.first,
              let videoInput, let audioInput else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(first)
        guard writer.startWriting() else { reportFailure(writer); return }
        writer.startSession(atSourceTime: pts)
        sessionStart = pts
        if let buffer = CMSampleBufferGetImageBuffer(first) {
            // Which pixel format anchored the session is the
            // fact that separated the recordings that died
            // seconds in from the ones that ran (2026-11-28).
            onDiagnostic?("recording_session_started",
                          ["pixel_format": Int(CVPixelBufferGetPixelFormatType(buffer))])
        }
        videoInput.requestMediaDataWhenReady(on: queue) { [weak self] in
            self?.drainVideo()
        }
        audioInput.requestMediaDataWhenReady(on: queue) { [weak self] in
            self?.drainAudio()
        }
    }

    /// Runs on the recorder queue.
    private func drainVideo() {
        guard let writer, let input = videoInput, sessionStart != nil else { return }
        if writer.status == .failed { reportFailure(writer); return }
        while input.isReadyForMoreMediaData, !pendingVideo.isEmpty {
            let sample = pendingVideo.removeFirst()
            releaseAdmission(video: 1, audio: 0)
            // Addendum 33: the writer dies for good when a sample's
            // timestamp does not advance past the previous one
            // (live 2026-12-08 (Tue): recordings ended at 47 s and
            // 28 s with AVFoundation -11800 / OSStatus -16341). A
            // capture device can hand over a regressed timestamp;
            // dropping the sample costs one frame, appending it
            // costs the whole recording.
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            if let last = lastVideoPTS, CMTimeCompare(pts, last) != 1 {
                droppedVideoFrames += 1
                ptsGuardVideoDrops += 1
                if !ptsGuardLoggedVideo {
                    ptsGuardLoggedVideo = true
                    onDiagnostic?("recording_pts_guard",
                                  ["track": "video",
                                   "pts": CMTimeGetSeconds(pts),
                                   "last": CMTimeGetSeconds(last)])
                }
                continue
            }
            if input.append(sample) {
                videoFrames += 1
                lastVideoPTS = CMSampleBufferGetPresentationTimeStamp(sample)
            } else {
                droppedVideoFrames += 1
            }
        }
    }

    /// Runs on the recorder queue.
    private func drainAudio() {
        guard let input = audioInput, let start = sessionStart else { return }
        while input.isReadyForMoreMediaData, !pendingAudio.isEmpty {
            let sample = pendingAudio.removeFirst()
            releaseAdmission(video: 0, audio: 1)
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            guard CMTimeCompare(pts, start) != -1 else { continue }
            // Addendum 33: same guard as video -- an audio sample
            // older than the last appended one fails the writer.
            if let last = lastAudioPTS, CMTimeCompare(pts, last) == -1 {
                droppedAudioSamples += CMSampleBufferGetNumSamples(sample)
                ptsGuardAudioDrops += 1
                if !ptsGuardLoggedAudio {
                    ptsGuardLoggedAudio = true
                    onDiagnostic?("recording_pts_guard",
                                  ["track": "audio",
                                   "pts": CMTimeGetSeconds(pts),
                                   "last": CMTimeGetSeconds(last)])
                }
                continue
            }
            if input.append(sample) {
                if audioSampleRate == nil,
                   let format = CMSampleBufferGetFormatDescription(sample),
                   let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
                    audioSampleRate = description.pointee.mSampleRate
                }
                if firstAudioPTS == nil { firstAudioPTS = pts }
                lastAudioPTS = pts
                lastAudioDuration = CMSampleBufferGetDuration(sample)
                audioSamples += CMSampleBufferGetNumSamples(sample)
            } else {
                droppedAudioSamples += CMSampleBufferGetNumSamples(sample)
            }
        }
    }

    /// Closes admission: called the moment a stop is requested,
    /// so samples still arriving while the writer finishes are
    /// refused silently instead of polluting the closing
    /// recording's drop counters.
    private func closeAdmission() {
        admissionLock.lock()
        admissionOpen = false
        admissionLock.unlock()
    }

    func stop(completion: @escaping (Outcome) -> Void) {
        // Admission closes at the moment the stop is requested,
        // not when the recorder queue gets around to running
        // it: while a backed-up queue delayed the close,
        // samples kept being admitted into a recording that was
        // already stopping (fourth review P0-03, remaining
        // part). Runs on the caller's thread; admission state
        // has its own lock.
        closeAdmission()
        let requestedID = recordingID
        queue.async { [weak self] in
            guard let self else {
                completion(.failed(id: requestedID,
                                   reason: "recorder_released"))
                return
            }
            switch self.state {
            case .idle:
                completion(.failed(id: self.recordingID,
                                   reason: "not_recording"))
            case .finishing:
                // A finish is already in flight: join it and
                // receive its outcome when it lands, instead of an
                // instant failure that callers read as "nothing
                // was recording" (review P0-01).
                self.stopCompletions.append(completion)
            case .recording:
                guard let writer = self.writer, let url = self.outputURL else {
                    self.state = .idle
                    self.stopCompletions.append(completion)
                    self.deliverOutcome(.failed(id: self.recordingID,
                                                reason: "writer_missing"))
                    return
                }
                self.stopCompletions.append(completion)
                self.state = .finishing
                self.drainUntilEmpty(deadline: CACurrentMediaTime() + 2) {
                    self.finishStop(writer: writer, url: url)
                }
            }
        }
    }

    /// Drains the pending lists until they are empty or the deadline
    /// passes (review item 19): a single drain at stop time threw
    /// away whatever the encoder could not take that instant, even
    /// though it usually catches up within a few hundred
    /// milliseconds. The remaining tail of the recording is worth
    /// up to two seconds of patience. The deadline rides the
    /// monotonic clock (fourth review 4R.1), so a wall-clock jump
    /// cannot cut the drain short or stretch it.
    private func drainUntilEmpty(deadline: Double,
                                 done: @escaping () -> Void) {
        drainVideo()
        drainAudio()
        if pendingVideo.isEmpty && pendingAudio.isEmpty {
            done()
            return
        }
        if CACurrentMediaTime() >= deadline {
            done()
            return
        }
        queue.asyncAfter(deadline: .now() + .milliseconds(30)) {
            [weak self] in
            guard let self, self.state == .finishing else { return }
            self.drainUntilEmpty(deadline: deadline, done: done)
        }
    }

    /// Runs on the recorder queue once draining is over (or the
    /// deadline passed): counts whatever is still pending as
    /// dropped, then finishes the writer.
    private func finishStop(writer: AVAssetWriter, url: URL) {
        droppedVideoFrames += pendingVideo.count
        let discardedAudioSamples = pendingAudio.reduce(0) {
            $0 + CMSampleBufferGetNumSamples($1)
        }
        releaseAdmission(video: pendingVideo.count,
                         audio: pendingAudio.count)
        pendingVideo = []
        pendingAudio = []
        let frames = videoFrames
        // The admission counters are written on capture threads;
        // read them under their lock, not bare (review P0-03).
        admissionLock.lock()
        let droppedByAdmissionVideo = admissionDroppedVideo
        let droppedByAdmissionAudio = admissionDroppedAudio
        admissionLock.unlock()
        let dropped = droppedVideoFrames + droppedByAdmissionVideo
        let samples = audioSamples
        let droppedAudio = droppedAudioSamples + droppedByAdmissionAudio
            + discardedAudioSamples
        let duration: Double
        if let start = sessionStart, let last = lastVideoPTS {
            duration = CMTimeGetSeconds(CMTimeSubtract(last, start))
        } else { duration = 0 }
        guard sessionStart != nil else {
            // The writer never started writing: finishing would
            // leave a headerless file no player can open. Discard
            // it and report the recording as failed instead.
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            clearWriter()
            state = .idle
            onDiagnostic?("recording_error",
                          ["reason": "Recording stopped before any frame was written."])
            deliverOutcome(.failed(id: recordingID,
                                   reason: "Recording stopped before any frame was written."))
            return
        }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        // Watch the finish callback itself: if it never
        // arrives, this recorder stays in the registry forever
        // and the app can never quit (fourth review 1R.2
        // item 8). Detection and a diagnostic only — the
        // finish is never forced, so a merely slow writer is
        // not misreported as failed.
        let watchedID = recordingID
        finishWatchdogID = watchedID
        queue.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, self.finishWatchdogID == watchedID,
                  self.state == .finishing else { return }
            self.onDiagnostic?("recording_finish_stalled",
                               ["id": watchedID.uuidString,
                                "wait_seconds": 60])
        }
        writer.finishWriting {
            // A recording only counts as saved when the writer
            // actually completed. A failed finish used to hand the
            // caller a normal result anyway, putting a "saved"
            // message over a broken file.
            let completed = writer.status == .completed
            let reason = writer.error?.localizedDescription ?? "Writer failed."
            self.queue.async {
                self.clearWriter()
                self.state = .idle
                if completed {
                    let audioDuration = Double(samples) / (self.audioSampleRate ?? 48_000)
                    var audioSpan = audioDuration
                    if let first = self.firstAudioPTS, let last = self.lastAudioPTS {
                        audioSpan = CMTimeGetSeconds(CMTimeSubtract(last, first))
                            + CMTimeGetSeconds(self.lastAudioDuration)
                    }
                    self.deliverOutcome(.saved(Result(id: self.recordingID, url: url, videoFrames: frames,
                                      droppedVideoFrames: dropped,
                                      audioSamples: samples,
                                      droppedAudioSamples: droppedAudio,
                                      durationSeconds: duration,
                                      audioDurationSeconds: audioDuration,
                                      audioSpanSeconds: audioSpan)))
                } else {
                    var errorLogFields: [String: Any] = ["reason": reason]
                    errorLogFields.merge(self.errorFields(writer.error)) { current, _ in current }
                    self.onDiagnostic?("recording_error", errorLogFields)
                    self.deliverOutcome(.failed(id: self.recordingID, reason: reason))
                }
            }
        }
    }

    /// The single delivery path for a recording's outcome
    /// (fourth review 1R.2): every finish — saved, failed,
    /// never written — lands here exactly once. The outcome
    /// goes to every stop request that joined this finish
    /// first, and the registry entry is released only after
    /// delivery, so the app-level quit guard keeps protecting
    /// the recording until its outcome has been recorded
    /// (1R.2 item 7). Runs on the recorder queue.
    private func deliverOutcome(_ outcome: Outcome) {
        finishWatchdogID = nil
        let completions = stopCompletions
        stopCompletions = []
        for completion in completions { completion(outcome) }
        noteRecordingSettled()
    }

    /// Releases the writer and the per-recording state. Runs on the
    /// recorder queue.
    private func clearWriter() {
        writer = nil
        videoInput = nil
        audioInput = nil
        sessionStart = nil
        lastVideoPTS = nil
        ptsGuardVideoDrops = 0
        ptsGuardAudioDrops = 0
        ptsGuardLoggedVideo = false
        ptsGuardLoggedAudio = false
        outputURL = nil
    }

    private func reportFailure(_ writer: AVAssetWriter) {
        guard !failureReported else { return }
        failureReported = true
        var fields: [String: Any] = ["reason": writer.error?.localizedDescription ?? "Writer failed."]
        fields["pts_guard_video_drops"] = ptsGuardVideoDrops
        fields["pts_guard_audio_drops"] = ptsGuardAudioDrops
        fields.merge(errorFields(writer.error)) { current, _ in current }
        onDiagnostic?("recording_error", fields)
    }

    /// Full error identity for the diagnostics log. The
    /// localized description alone ("The operation could not
    /// be completed") hid which component actually failed
    /// when recordings died seconds after starting on a
    /// composited frame (2026-11-28 live failures); domain,
    /// code, and the underlying error are what separate an
    /// encoder refusal from a format mismatch.
    private func errorFields(_ error: Error?) -> [String: Any] {
        guard let error else { return [:] }
        let nsError = error as NSError
        var fields: [String: Any] = ["error_domain": nsError.domain,
                                     "error_code": nsError.code]
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            fields["underlying_domain"] = underlying.domain
            fields["underlying_code"] = underlying.code
        }
        return fields
    }
}
