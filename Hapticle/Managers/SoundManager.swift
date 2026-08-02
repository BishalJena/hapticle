import Foundation
import AVFoundation
import AudioToolbox

class SoundManager {
    static let shared = SoundManager()
    
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    
    private var currentFrequency: Float = 100.0
    private var currentVolume: Float = 0.0
    private var sampleRate: Double = 44100.0
    private var isOscillatorRunning = false
    private var phase: Float = 0.0
    private var carrierPhase: Float = 0.0
    private var shaftPhase: Float = 0.0
    
    // MARK: - TICKET Tearing Synth (Ticket fidget: perforation noise-burst texture)
    
    private var tearSourceNode: AVAudioSourceNode?
    private var currentTearRate: Float = 0.0       // perforation crossings per second
    private var currentTearVolume: Float = 0.0
    private var tearPhase: Float = 0.0
    private var tearLP1: Float = 0.0               // wider lowpass (bandpass upper corner)
    private var tearLP2: Float = 0.0               // narrower lowpass (bandpass lower corner)
    private var isTearingActive = false
    
    // MARK: - Blob Liquid Synth (squelch bed + gloop/glug transients)

    private var blobSourceNode: AVAudioSourceNode?
    /// Stretch bed. `squelchCutoff` is a real lowpass corner in Hz; the wetness
    /// comes from the corner opening as the blob thins, never from pitch.
    private var squelchCutoff: Float = 180.0
    private var squelchVolume: Float = 0.0
    private var squelchVolumeSmoothed: Float = 0.0
    private var squelchLP: Float = 0.0
    private var squelchBodyPhase: Float = 0.0
    private var squelchWobblePhase: Float = 0.0

    /// One-shot gloop/glug voice: a resonant lowpass swept *downwards* over the
    /// burst, which is what reads as a suction release rather than a click.
    private var gloopElapsed: Float = 999.0
    private var gloopDuration: Float = 0.12
    private var gloopStartCutoff: Float = 900.0
    private var gloopEndCutoff: Float = 120.0
    private var gloopIntensity: Float = 0.0
    private var gloopLow: Float = 0.0
    private var gloopBand: Float = 0.0

    // MARK: - Pen Click Synth (Procedural Percussion)
    
    private var penSourceNode: AVAudioSourceNode?
    private var penPhase: Float = 1.0 // 1.0 = silent/finished
    // MARK: - Pen Click Synth state (replace the tone/noise vars with these)
    private var penElapsed: Float = 999.0
    private var penFilterLow: Float = 0.0    // SVF integrator state
    private var penFilterBand: Float = 0.0   // SVF resonant output (this IS the click)
    private var penIntensity: Float = 0.0
    private var penSharpness: Float = 0.0
    private var penIsRelease: Bool = false
    
    
    init() {
        configureAudioSession()
        setupAudioEngine()
    }
    
    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // Set the audio session category to .playback with .mixWithOthers option.
            // This prevents iOS from ducking system sounds (like the Digital Crown tick)
            // when the AVAudioEngine is active.
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
    }
    
    private func setupAudioEngine() {
        let engine = AVAudioEngine()
        audioEngine = engine
        sampleRate = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        
        // 1. Create the procedural synthesizer node to simulate physical mechanical clicks (casing resonance)
        sourceNode = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self = self else { return noErr }
            
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let freq = self.currentFrequency // repetition frequency of detent crossings
            let vol = self.currentVolume
            
            // Detent crossing phase step
            let step = (2.0 * Float.pi * freq) / Float(self.sampleRate)
            
            // Mechanical casing resonance frequency (e.g. 1600 Hz)
            let carrierFreq: Float = 1600.0
            let carrierStep = (2.0 * Float.pi * carrierFreq) / Float(self.sampleRate)
            
            // Shaft rotation rate LFO frequency (repetition rate divided by detent count of 24)
            let shaftFreq = freq / 24.0
            let shaftStep = (2.0 * Float.pi * shaftFreq) / Float(self.sampleRate)
            
            // Loop over channels first to handle multi-channel layouts correctly
            for channel in 0..<ablPointer.count {
                let buffer = ablPointer[channel]
                guard let buf = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                
                var channelPhase = self.phase
                var channelCarrierPhase = self.carrierPhase
                var channelShaftPhase = self.shaftPhase
                
                for frame in 0..<Int(frameCount) {
                    // Exponential decay envelope from 1.0 to near 0.0 inside the detent cycle [0, 2pi]
                    let progress = channelPhase / (2.0 * Float.pi)
                    let envelope = exp(-12.0 * progress)
                    
                    // LFO representing shaft rotation eccentricity (subtle 30% amplitude modulation)
                    let lfo = 1.0 + 0.30 * sin(channelShaftPhase)
                    
                    // Add random micro-friction grit to mimic plastic/metallic teeth roughness
                    let grit = Float.random(in: -0.15...0.15)
                    let signal = sin(channelCarrierPhase) + grit
                    
                    // Synthesize final mechanical casing impact with LFO and texture grit
                    buf[frame] = signal * envelope * lfo * vol
                    
                    channelPhase += step
                    if channelPhase >= 2.0 * Float.pi {
                        channelPhase -= 2.0 * Float.pi
                    }
                    
                    channelCarrierPhase += carrierStep
                    if channelCarrierPhase >= 2.0 * Float.pi {
                        channelCarrierPhase -= 2.0 * Float.pi
                    }
                    
                    channelShaftPhase += shaftStep
                    if channelShaftPhase >= 2.0 * Float.pi {
                        channelShaftPhase -= 2.0 * Float.pi
                    }
                }
            }
            
            // Update master phases once after processing all channels
            self.phase += step * Float(frameCount)
            while self.phase >= 2.0 * Float.pi {
                self.phase -= 2.0 * Float.pi
            }
            
            self.carrierPhase += carrierStep * Float(frameCount)
            while self.carrierPhase >= 2.0 * Float.pi {
                self.carrierPhase -= 2.0 * Float.pi
            }
            
            self.shaftPhase += shaftStep * Float(frameCount)
            while self.shaftPhase >= 2.0 * Float.pi {
                self.shaftPhase -= 2.0 * Float.pi
            }
            
            return noErr
        }
        
        guard let sourceNode = sourceNode else { return }
        engine.attach(sourceNode)
        
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(sourceNode, to: engine.mainMixerNode, format: format)
        
        // PEN
        setupPenNode()
        
        do {
            try engine.start()
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }
    
    /// Play a short, crisp transient click sample using the low-latency system sound services.
    func playSystemClick() {
        // SystemSoundID 1104 is the native iOS Digital Crown / selector tick click
        AudioServicesPlaySystemSound(1104)
    }
    
    /// Start the continuous whirr oscillator.
    func startOscillator(frequency: Float, volume: Float) {
        currentFrequency = frequency
        currentVolume = volume
        
        if !isOscillatorRunning {
            isOscillatorRunning = true
            // If engine is not running, attempt restart
            if let engine = audioEngine, !engine.isRunning {
                try? engine.start()
            }
        }
    }
    
    /// Update the continuous oscillator pitch and volume.
    func updateOscillator(frequency: Float, volume: Float) {
        currentFrequency = frequency
        currentVolume = volume
    }
    
    /// Stop/mute the oscillator.
    func stopOscillator() {
        currentVolume = 0.0
        isOscillatorRunning = false
    }
    
    private func setupTearNode() {
        guard let engine = audioEngine, tearSourceNode == nil else { return }
        
        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            
            let rate = max(self.currentTearRate, 0.001)
            let vol = self.currentTearVolume
            let step = (2.0 * Float.pi * rate) / Float(self.sampleRate)
            
            // Bandpass corners in real Hz — tune these directly to change the
            // overall "pitch" of the tearing sound. Lower both = deeper/duller
            // tear (thicker cardstock); raise both = thinner/crisper (tissue paper).
            let bandpassHighHz: Float = 1000.0   // upper corner (was hardcoded via 0.5)
            let bandpassLowHz: Float = 50.0     // lower corner (was hardcoded via 0.02)
            
            // Convert Hz -> one-pole leaky-integrator coefficients
            let highCoeff = 1.0 - exp(-2.0 * Float.pi * bandpassHighHz / Float(self.sampleRate))
            let lowCoeff  = 1.0 - exp(-2.0 * Float.pi * bandpassLowHz / Float(self.sampleRate))
            
            for channel in 0..<ablPointer.count {
                let buffer = ablPointer[channel]
                guard let buf = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                
                var phase = self.tearPhase
                var lp1 = self.tearLP1
                var lp2 = self.tearLP2
                
                for frame in 0..<Int(frameCount) {
                    let progress = phase / (2.0 * Float.pi)
                    let envelope = exp(-12 * progress)
                    
                    let whiteNoise = Float.random(in: -1...1)
                    
                    lp1 += highCoeff * (whiteNoise - lp1)
                    lp2 += lowCoeff  * (whiteNoise - lp2)
                    let bandpassed = (lp1 - lp2) * 2.2
                    
                    var crackle: Float = 0
                    if Float.random(in: 0...1) < 0.015 {
                        crackle = Float.random(in: -1...1) * 0.7
                    }
                    
                    buf[frame] = (bandpassed + crackle) * envelope * vol
                    
                    phase += step
                    if phase >= 2.0 * Float.pi { phase -= 2.0 * Float.pi }
                }
                
                self.tearPhase = phase
                self.tearLP1 = lp1
                self.tearLP2 = lp2
            }
            
            return noErr
        }
        
        engine.attach(node)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(node, to: engine.mainMixerNode, format: format)
        tearSourceNode = node
    }
    
    /// Start/refresh the continuous tearing texture.
    /// `rate` = perforation crossings per second (higher = faster "BRRRT").
    func startTearing(rate: Float, volume: Float) {
        setupTearNode()
        currentTearRate = rate
        currentTearVolume = volume
        if !isTearingActive {
            isTearingActive = true
            if let engine = audioEngine, !engine.isRunning { try? engine.start() }
        }
    }
    
    func updateTearing(rate: Float, volume: Float) {
        currentTearRate = rate
        currentTearVolume = volume
    }
    
    func stopTearing() {
        currentTearVolume = 0.0
        isTearingActive = false
    }
    
    /// Play a heavy, resonant pop for the final ticket severance.
    func playTearSnap() {
        AudioServicesPlaySystemSound(1520)
    }
    
    // PEN
    
    private func setupPenNode() {
        guard let engine = audioEngine, penSourceNode == nil else { return }
        
        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            
            var elapsed = self.penElapsed
            var low = self.penFilterLow
            var band = self.penFilterBand
            let intensity = self.penIntensity
            let sharpness = self.penSharpness
            let isRelease = self.penIsRelease
            
            let dt = 1.0 / Float(self.sampleRate)
            let totalDuration: Float = 0.05
            
            // Resonant frequency = the material's "pitch" when struck (fixed, does NOT sweep).
            // Press hits a smaller/lighter part (higher pitch); release hits a heavier latch (lower).
            let resonantFreq: Float = isRelease ? 6000.0 : (6500.0 + sharpness * 800.0)
            
            // Q = how long/tonal the ring is. Lower Q = short percussive "tock".
            // Higher Q = longer, more musical "ring". Real plastic clicks sit low (3–7).
            let q: Float = isRelease ? 7.0 : 4.5
            
            let f = 2.0 * sin(Float.pi * resonantFreq / Float(self.sampleRate))
            let qInv = 1.0 / q
            
            for channel in 0..<ablPointer.count {
                let buffer = ablPointer[channel]
                guard let buf = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                
                var localElapsed = elapsed
                var localLow = low
                var localBand = band
                
                for frame in 0..<Int(frameCount) {
                    if localElapsed >= totalDuration {
                        buf[frame] = 0.0
                        continue
                    }
                    
                    // Excitation: a very brief noise burst — this is the "strike," not the sound itself.
                    // Short burst = crisp click; longer burst = scrapey/buzzier.
                    let burstEnv = exp(-500.0 * localElapsed)
                    let excitation = Float.random(in: -1...1) * burstEnv
                    
                    // Chamberlin state-variable filter — "band" output naturally rings and
                    // decays at resonantFreq without ever sweeping pitch.
                    localLow += f * localBand
                    let high = excitation - localLow - qInv * localBand
                    localBand += f * high
                    
                    // Extra overall decay so the tail is guaranteed fully dead by totalDuration,
                    // independent of the filter's own damping.
                    let outEnv = exp(-70.0 * localElapsed)
                    
                    let sample = localBand * outEnv * intensity
                    buf[frame] = max(-1.0, min(1.0, sample)) // clip guard
                    
                    localElapsed += dt
                }
                
                if channel == 0 {
                    elapsed = localElapsed
                    low = localLow
                    band = localBand
                }
            }
            
            self.penElapsed = elapsed
            self.penFilterLow = low
            self.penFilterBand = band
            return noErr
        }
        
        engine.attach(node)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(node, to: engine.mainMixerNode, format: format)
        penSourceNode = node
    }
    
    /// `intensity` and `sharpness` arrive in the same 0…1 range the haptics use.
    /// The synth wants a hotter drive than that — the click gets its crunch from
    /// clipping against the guard in the render block — so the audio gain is
    /// applied here rather than asking callers to pass out-of-range values.
    // MARK: - Blob Liquid Voice

    /// One node carries the whole blob palette: a continuous squelch bed for
    /// stretching, plus a one-shot gloop/glug voice for separation and merging.
    ///
    /// The blob used to borrow the dial's oscillator, where `frequency` is a
    /// *detent repetition rate* — it re-triggered a decay envelope 80–400×/s
    /// against a fixed 1600 Hz carrier. Gating a high carrier at audio rate is
    /// exactly how you synthesise a mosquito, which is what it sounded like. Here
    /// there is no carrier and no periodic re-trigger: the sound is filtered
    /// noise, and everything expressive happens at the filter corner.
    private func setupBlobNode() {
        guard let engine = audioEngine, blobSourceNode == nil else { return }

        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let sr = Float(self.sampleRate)

            // Per-sample volume glide, so starting/stopping the bed fades in over
            // ~10ms instead of clicking.
            let volumeGlide = 1.0 - exp(-2.0 * Float.pi * 15.0 / sr)
            let squelchTarget = self.squelchVolume
            let cutoff = max(min(self.squelchCutoff, 4000), 40)
            let squelchCoeff = 1.0 - exp(-2.0 * Float.pi * cutoff / sr)

            // Low body under the noise — the "thickness" of the gloop. Tied to the
            // corner so it lifts slightly as the blob thins, but stays sub-200Hz.
            let bodyFreq = max(min(cutoff * 0.25, 180), 70)
            let bodyStep = (2.0 * Float.pi * bodyFreq) / sr
            let wobbleStep = (2.0 * Float.pi * 4.5) / sr

            let gloopDur = max(self.gloopDuration, 0.001)
            let gloopSpan = self.gloopStartCutoff - self.gloopEndCutoff
            let gloopAmp = self.gloopIntensity
            let dt = 1.0 / sr

            for channel in 0..<ablPointer.count {
                let buffer = ablPointer[channel]
                guard let buf = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }

                var vol = self.squelchVolumeSmoothed
                var lp = self.squelchLP
                var bodyPhase = self.squelchBodyPhase
                var wobblePhase = self.squelchWobblePhase
                var gElapsed = self.gloopElapsed
                var gLow = self.gloopLow
                var gBand = self.gloopBand

                for frame in 0..<Int(frameCount) {
                    // ── Stretch bed ──────────────────────────────────────────
                    vol += volumeGlide * (squelchTarget - vol)

                    lp += squelchCoeff * (Float.random(in: -1...1) - lp)
                    let wobble = 1.0 + 0.35 * sin(wobblePhase)
                    let body = sin(bodyPhase) * 0.5
                    var sample = (lp * 2.4 + body) * wobble * vol

                    bodyPhase += bodyStep
                    if bodyPhase >= 2.0 * Float.pi { bodyPhase -= 2.0 * Float.pi }
                    wobblePhase += wobbleStep
                    if wobblePhase >= 2.0 * Float.pi { wobblePhase -= 2.0 * Float.pi }

                    // ── Gloop / glug one-shot ────────────────────────────────
                    if gElapsed < gloopDur {
                        let p = gElapsed / gloopDur
                        // Corner falls as the burst decays: a rising pitch reads as
                        // a droplet, a falling one as thick suction letting go.
                        let fc = self.gloopEndCutoff + gloopSpan * (1 - p) * (1 - p)
                        let f = 2.0 * sin(Float.pi * min(fc, sr * 0.45) / sr)
                        // Wet, not ringing — enough Q for body, not enough to whistle.
                        let qInv: Float = 0.9

                        let excitation = Float.random(in: -1...1) * exp(-6.0 * p)
                        gLow += f * gBand
                        let high = excitation - gLow - qInv * gBand
                        gBand += f * high

                        let env = sin(Float.pi * min(p, 1)) // swell in, swell out
                        sample += gLow * 3.0 * env * gloopAmp
                        gElapsed += dt
                    }

                    buf[frame] = max(-1.0, min(1.0, sample))
                }

                if channel == 0 {
                    self.squelchVolumeSmoothed = vol
                    self.squelchLP = lp
                    self.squelchBodyPhase = bodyPhase
                    self.squelchWobblePhase = wobblePhase
                    self.gloopElapsed = gElapsed
                    self.gloopLow = gLow
                    self.gloopBand = gBand
                }
            }

            return noErr
        }

        engine.attach(node)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(node, to: engine.mainMixerNode, format: format)
        blobSourceNode = node
    }

    /// Start/refresh the continuous stretch squelch.
    /// - Parameters:
    ///   - tension: 0…1 — how far the blob is stretched. Opens the filter.
    ///   - bigness: 0…1 — larger blobs sit lower and duller.
    func startSquelch(tension: Double, bigness: Double, volume: Double) {
        setupBlobNode()
        updateSquelch(tension: tension, bigness: bigness, volume: volume)
        if let engine = audioEngine, !engine.isRunning { try? engine.start() }
    }

    func updateSquelch(tension: Double, bigness: Double, volume: Double) {
        let t = Float(min(max(tension, 0), 1))
        let size = Float(min(max(bigness, 0), 1))
        // 180Hz slack → ~700Hz at full stretch, shifted down for bigger blobs.
        squelchCutoff = (180 + 520 * t) * (1.0 - 0.35 * size)
        squelchVolume = Float(min(max(volume, 0), 1))
    }

    func stopSquelch() {
        squelchVolume = 0.0
    }

    /// Deep suction release — the blob separating.
    /// - Parameter bigness: 0…1; bigger blobs let go lower and slower.
    func playGloop(intensity: Double, bigness: Double) {
        setupBlobNode()
        let size = Float(min(max(bigness, 0), 1))
        gloopStartCutoff = 1100 - 400 * size
        gloopEndCutoff = 190 - 90 * size
        gloopDuration = 0.11 + 0.05 * size
        gloopIntensity = Float(min(max(intensity, 0), 1)) * 0.9
        gloopLow = 0
        gloopBand = 0
        gloopElapsed = 0
        if let engine = audioEngine, !engine.isRunning { try? engine.start() }
    }

    /// Low swallowing glug — two blobs converging. Slower and darker than a
    /// separation, so merges and sheds stay tellable apart by ear.
    func playGlug(intensity: Double, bigness: Double) {
        setupBlobNode()
        let size = Float(min(max(bigness, 0), 1))
        gloopStartCutoff = 620 - 220 * size
        gloopEndCutoff = 110 - 40 * size
        gloopDuration = 0.18 + 0.08 * size
        gloopIntensity = Float(min(max(intensity, 0), 1)) * 0.95
        gloopLow = 0
        gloopBand = 0
        gloopElapsed = 0
        if let engine = audioEngine, !engine.isRunning { try? engine.start() }
    }

    func playPenClick(intensity: Double, sharpness: Double, isRelease: Bool) {
        self.penIntensity = Float(intensity) * 2.8
        self.penSharpness = Float(sharpness)
        self.penIsRelease = isRelease
        self.penElapsed = 0.0
        self.penFilterLow = 0.0
        self.penFilterBand = 0.0 // reset filter each trigger so clicks don't bleed into each other
        
        if let engine = audioEngine, !engine.isRunning {
            try? engine.start()
        }
    }
}
