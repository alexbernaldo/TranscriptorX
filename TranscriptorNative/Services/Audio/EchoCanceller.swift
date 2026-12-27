import Accelerate

/// Takes out of the microphone what the loudspeakers play, knowing exactly what the Mac plays.
///
/// It is a Kalman filter in blocks and in the frequency domain (Enzner and Vary, 2006): it learns the way of the sound through the
/// room and subtracts it. The one of macOS also turns down the voice of the user when both speak at once, and words are lost.
/// This one only subtracts, so it does not touch it.
final class EchoCanceller {
    private static let block = 256
    private static let size = 2 * block
    private static let bins = block + 1
    /// The sound of the Mac can arrive after its own echo: the microphone waits for it.
    private static let leadBlocks = 15
    /// 0.6 s of room, with the wait.
    private static let parts = 36
    private static let memory: Float = 0.9995
    private static let smallest: Float = 1e-8
    /// When what is left is this much below the echo, nobody speaks at the microphone and it is only the rest of the echo.
    private static let restShare: Float = 0.03
    private static let restGain: Float = 0.1
    private static let smoothing: Float = 0.7

    /// With headphones there is no echo to take out.
    var isBypassed = false
    /// Energy of the microphone while the Mac plays, before and after.
    private(set) var before: Double = 0
    private(set) var after: Double = 0

    private let fourier = RealFourier(size: EchoCanceller.size)
    private var played: [Float] = []
    private var heard: [Float] = []
    private var isStarted = false
    private var lastPlayed = [Float](repeating: 0, count: EchoCanceller.block)
    /// Spectra of the last blocks that the Mac has played, in a ring; the way of the room; and how sure it is.
    private let x = Spectra(count: EchoCanceller.parts, bins: EchoCanceller.bins)
    private let h = Spectra(count: EchoCanceller.parts, bins: EchoCanceller.bins)
    private let doubt = Numbers(repeating: 0.03, count: EchoCanceller.parts * EchoCanceller.bins)
    private let noise = Numbers(repeating: 1e-2, count: EchoCanceller.bins)
    private let total = Numbers(count: EchoCanceller.bins)
    private let sum = Spectra(count: 1, bins: EchoCanceller.bins)
    private let step = Spectra(count: 1, bins: EchoCanceller.bins)
    private let wave = Numbers(count: EchoCanceller.size)
    private var newest = 0
    private var restEnergy: Float = 0
    private var echoEnergy: Float = 0
    private var gain: Float = 1

    struct Output {
        var clean: [Float] = []
        /// As it was heard, at the same time as the others.
        var microphone: [Float] = []
        var system: [Float] = []
    }

    /// Both have to last the same. What comes out is late, and `flush` gives the rest.
    func process(microphone: [Float], system: [Float]) -> Output {
        heard += microphone
        played += system
        if !isStarted, played.count >= Self.leadBlocks * Self.block {
            isStarted = true
            for index in 0..<Self.leadBlocks { hear(played: Array(played[index * Self.block..<(index + 1) * Self.block])) }
        }
        guard isStarted else { return Output() }
        var output = Output(), start = 0
        let lead = Self.leadBlocks * Self.block
        while heard.count - start >= Self.block, played.count - start >= lead + Self.block {
            let microphone = Array(heard[start..<start + Self.block])
            hear(played: Array(played[start + lead..<start + lead + Self.block]))
            output.clean += clean(microphone)
            output.microphone += microphone
            output.system += played[start..<start + Self.block]
            start += Self.block
        }
        heard.removeFirst(start)
        played.removeFirst(start)
        return output
    }

    func flush() -> Output {
        let rest = heard.count
        guard rest > 0 else { return Output() }
        let silence = [Float](repeating: 0, count: (Self.leadBlocks + 2) * Self.block)
        let output = process(microphone: silence, system: silence)
        (heard, played) = ([], [])
        return Output(clean: Array(output.clean.prefix(rest)), microphone: Array(output.microphone.prefix(rest)), system: Array(output.system.prefix(rest)))
    }

    private func hear(played block: [Float]) {
        newest = (newest + Self.parts - 1) % Self.parts
        let start = newest * Self.bins
        fourier.forward(lastPlayed + block, real: x.real.first + start, imaginary: x.imaginary.first + start)
        lastPlayed = block
    }

    private func clean(_ microphone: [Float]) -> [Float] {
        let echo = expectedEcho()
        let rest = zip(microphone, echo).map { $0 - $1 }
        learn(from: rest)

        let energies = [microphone, echo, rest].map { samples in samples.reduce(Float(0)) { $0 + $1 * $1 } }
        guard !isBypassed else { return microphone }
        if energies[1] > Self.smallest {
            before += Double(energies[0])
            after += Double(energies[2])
        }
        // The filter is lost: better with echo than worse.
        guard energies[2] <= 1.5 * energies[0] else { return microphone }
        restEnergy = Self.smoothing * restEnergy + (1 - Self.smoothing) * energies[2]
        echoEnergy = Self.smoothing * echoEnergy + (1 - Self.smoothing) * energies[1]
        let target: Float = restEnergy < Self.restShare * echoEnergy ? Self.restGain : 1
        let step = (target - gain) / Float(Self.block), start = gain
        gain = target
        return rest.enumerated().map { $1 * (start + step * Float($0)) }
    }

    private func expectedEcho() -> [Float] {
        let real = sum.real.first, imaginary = sum.imaginary.first
        for bin in 0..<Self.bins { (real[bin], imaginary[bin]) = (0, 0) }
        for part in 0..<Self.parts {
            let (a, b, c, d) = spectra(of: part)
            for bin in 0..<Self.bins {
                real[bin] += a[bin] * c[bin] - b[bin] * d[bin]
                imaginary[bin] += a[bin] * d[bin] + b[bin] * c[bin]
            }
        }
        fourier.inverse(real: real, imaginary: imaginary, into: wave.first)
        return Array(UnsafeBufferPointer(start: wave.first + Self.block, count: Self.block))
    }

    /// What the Mac played some blocks ago, and the way of the room for it.
    private func spectra(of part: Int) -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) {
        let sound = (newest + part) % Self.parts * Self.bins, way = part * Self.bins
        return (x.real.first + sound, x.imaginary.first + sound, h.real.first + way, h.imaginary.first + way)
    }

    private func learn(from rest: [Float]) {
        let real = sum.real.first, imaginary = sum.imaginary.first, stepReal = step.real.first, stepImaginary = step.imaginary.first
        let noise = noise.first, total = total.first
        fourier.forward([Float](repeating: 0, count: Self.block) + rest, real: real, imaginary: imaginary)
        for bin in 0..<Self.bins {
            noise[bin] = 0.8 * noise[bin] + 0.2 * (real[bin] * real[bin] + imaginary[bin] * imaginary[bin])
            total[bin] = noise[bin] + Self.smallest
        }
        for part in 0..<Self.parts {
            let (a, b, _, _) = spectra(of: part), doubt = doubt.first + part * Self.bins
            for bin in 0..<Self.bins { total[bin] += 0.5 * doubt[bin] * (a[bin] * a[bin] + b[bin] * b[bin]) }
        }
        let keeping = Self.memory * Self.memory
        for part in 0..<Self.parts {
            let (a, b, c, d) = spectra(of: part), doubt = doubt.first + part * Self.bins
            for bin in 0..<Self.bins {
                let trust = doubt[bin] / total[bin]
                stepReal[bin] = trust * (a[bin] * real[bin] + b[bin] * imaginary[bin])
                stepImaginary[bin] = trust * (a[bin] * imaginary[bin] - b[bin] * real[bin])
                doubt[bin] *= keeping * (1 - 0.5 * trust * (a[bin] * a[bin] + b[bin] * b[bin]))
            }
            // The way of the room is only as long as a block.
            fourier.inverse(real: stepReal, imaginary: stepImaginary, into: wave.first)
            for index in Self.block..<Self.size { wave.first[index] = 0 }
            fourier.forward(wave.first, real: stepReal, imaginary: stepImaginary)
            for bin in 0..<Self.bins {
                c[bin] += stepReal[bin]
                d[bin] += stepImaginary[bin]
                doubt[bin] += (1 - keeping) * (c[bin] * c[bin] + d[bin] * d[bin]) + 1e-10
            }
        }
    }

    /// Without the checks of an array, which take longer than the sums.
    private final class Numbers {
        let first: UnsafeMutablePointer<Float>

        init(repeating value: Float = 0, count: Int) {
            first = .allocate(capacity: count)
            first.initialize(repeating: value, count: count)
        }

        deinit { first.deallocate() }
    }

    private final class Spectra {
        let real: Numbers
        let imaginary: Numbers

        init(count: Int, bins: Int) { (real, imaginary) = (Numbers(count: count * bins), Numbers(count: count * bins)) }
    }
}

/// The Fourier transform of real samples.
private final class RealFourier {
    private let size: Int
    private let order: vDSP_Length
    private let setup: FFTSetup

    init(size: Int) {
        self.size = size
        order = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2))!
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// `real` and `imaginary` have room for half the size and one more.
    func forward(_ samples: UnsafePointer<Float>, real: UnsafeMutablePointer<Float>, imaginary: UnsafeMutablePointer<Float>) {
        let half = size / 2
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        samples.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(setup, &split, 1, order, FFTDirection(FFT_FORWARD))
        // vDSP puts the last frequency in the place of the imaginary part of the first, and its transform is twice the usual one.
        (real[half], imaginary[half], imaginary[0]) = (imaginary[0], 0, 0)
        for bin in 0...half { (real[bin], imaginary[bin]) = (0.5 * real[bin], 0.5 * imaginary[bin]) }
    }

    /// It uses `real` and `imaginary` to work, and their values are lost.
    func inverse(real: UnsafeMutablePointer<Float>, imaginary: UnsafeMutablePointer<Float>, into samples: UnsafeMutablePointer<Float>) {
        let half = size / 2, scale = 1 / Float(size)
        imaginary[0] = real[half]
        var split = DSPSplitComplex(realp: real, imagp: imaginary)
        vDSP_fft_zrip(setup, &split, 1, order, FFTDirection(FFT_INVERSE))
        samples.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half)) }
        for index in 0..<size { samples[index] *= scale }
    }
}
