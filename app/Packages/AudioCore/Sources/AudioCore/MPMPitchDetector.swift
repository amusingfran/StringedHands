import Accelerate
import Foundation

/// McLeod Pitch Method detector (NSDF via FFT autocorrelation).
///
/// One instance belongs to one analysis queue: `detect` reuses internal scratch buffers
/// (allocated once at init for windows up to `maxWindow`) and must not be called concurrently.
public final class MPMPitchDetector: PitchDetector, @unchecked Sendable {
    public static let maxWindow = 8192

    /// Fraction of the global NSDF maximum a key maximum must reach to be chosen (first one wins).
    public var cutoff: Float
    public var minFrequency: Double
    public var maxFrequency: Double
    /// Peaks with NSDF below this are rejected as unpitched.
    public var minClarity: Float = 0.5

    private let maxFFT: Int
    private let setup: FFTSetup
    private let x: UnsafeMutablePointer<Float>
    private let tmp: UnsafeMutablePointer<Float>
    private let re: UnsafeMutablePointer<Float>
    private let im: UnsafeMutablePointer<Float>
    private let nsdf: UnsafeMutablePointer<Float>
    private let mArr: UnsafeMutablePointer<Float>
    private let win: UnsafeMutablePointer<Float>
    private let rho: UnsafeMutablePointer<Float>
    private var preparedN = 0
    private var preparedTaper: Float = -1

    /// Fraction of the window (0...1) tapered with a raised cosine (Tukey); 0 = rectangular (best measured
    /// accuracy and latency). Any taper is compensated by dividing by the window's normalised autocorrelation.
    public var taper: Float = 0
    private let peakIdx: UnsafeMutablePointer<Int>
    private let peakVal: UnsafeMutablePointer<Float>
    private let peakCap: Int

    public init(cutoff: Float = 0.9, minFrequency: Double = 20, maxFrequency: Double = 4500) {
        self.cutoff = cutoff
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        maxFFT = 2 * Self.maxWindow
        setup = vDSP_create_fftsetup(vDSP_Length(maxFFT.trailingZeroBitCount), FFTRadix(kFFTRadix2))!
        x = .allocate(capacity: maxFFT)
        tmp = .allocate(capacity: maxFFT)
        re = .allocate(capacity: maxFFT / 2)
        im = .allocate(capacity: maxFFT / 2)
        nsdf = .allocate(capacity: Self.maxWindow)
        mArr = .allocate(capacity: Self.maxWindow)
        win = .allocate(capacity: Self.maxWindow)
        rho = .allocate(capacity: Self.maxWindow)
        peakCap = Self.maxWindow / 4
        peakIdx = .allocate(capacity: peakCap)
        peakVal = .allocate(capacity: peakCap)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
        x.deallocate(); tmp.deallocate(); re.deallocate(); im.deallocate()
        nsdf.deallocate(); mArr.deallocate(); win.deallocate(); rho.deallocate(); peakIdx.deallocate(); peakVal.deallocate()
    }

    public func detect(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> PitchEstimate? {
        let n = min(samples.count, Self.maxWindow)
        guard n >= 64, let base = samples.baseAddress else { return nil }
        var fftN = 128
        while fftN < 2 * n { fftN <<= 1 }
        let half = fftN / 2
        let log2n = vDSP_Length(fftN.trailingZeroBitCount)

        prepare(n: n, fftN: fftN)
        vDSP_vmul(base, 1, win, 1, x, 1, vDSP_Length(n))
        memset(x + n, 0, (fftN - n) * MemoryLayout<Float>.size)

        var sumSq: Float = 0
        vDSP_svesq(x, 1, &sumSq, vDSP_Length(n))
        guard sumSq > 1e-12 else { return nil }

        var split = DSPSplitComplex(realp: re, imagp: im)
        x.withMemoryRebound(to: DSPComplex.self, capacity: half) {
            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
        }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
        // Power spectrum; bin 0 packs DC (real) and Nyquist (imag).
        let dc = re[0] * re[0], nyq = im[0] * im[0]
        vDSP_zvmags(&split, 1, tmp, 1, vDSP_Length(half))
        memcpy(re, tmp, half * MemoryLayout<Float>.size)
        memset(im, 0, half * MemoryLayout<Float>.size)
        re[0] = dc; im[0] = nyq
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
        tmp.withMemoryRebound(to: DSPComplex.self, capacity: half) {
            vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half))
        }
        let r0 = tmp[0]
        guard r0 > 0 else { return nil }
        let scale = sumSq / r0

        let maxLag = min(n / 2, Int(sampleRate / minFrequency))
        let minLag = max(2, Int(sampleRate / maxFrequency))
        guard maxLag > minLag + 2 else { return nil }

        // NSDF(τ) = 2 r(τ) / m(τ), m(τ) = Σ (x_j² + x_{j+τ}²) via running subtraction.
        var m = 2 * Double(sumSq)
        nsdf[0] = 1
        mArr[0] = Float(m)
        for tau in 1...maxLag {
            let a = Double(x[tau - 1]), b = Double(x[n - tau])
            m -= a * a + b * b
            let den = m * Double(rho[tau])
            mArr[tau] = Float(den)
            nsdf[tau] = den > 1e-12 ? Float(2 * Double(tmp[tau] * scale) / den) : 0
        }

        // Key maxima: highest point of each positive lobe after the first zero crossing.
        var pos = 0
        while pos < maxLag && nsdf[pos] > 0 { pos += 1 }
        var count = 0
        var best = 0
        while pos < maxLag, count < peakCap {
            while pos < maxLag && nsdf[pos] <= 0 { pos += 1 }
            if pos >= maxLag { break }
            best = pos
            while pos < maxLag && nsdf[pos] > 0 {
                if nsdf[pos] > nsdf[best] { best = pos }
                pos += 1
            }
            // A lobe cut off by the search limit while still rising has no real maximum: its
            // "peak" is just the limit, which read as a note at minFrequency (57.7 Hz in standard
            // tuning) and won over a weak G string. Skip it.
            if best >= maxLag - 1 { break }
            if best >= minLag && best < maxLag {
                peakIdx[count] = best; peakVal[count] = nsdf[best]; count += 1
            }
        }
        guard count > 0 else { return nil }
        var top: Float = 0
        for i in 0..<count where peakVal[i] > top { top = peakVal[i] }
        guard top >= minClarity else { return nil }
        let thr = cutoff * top
        var chosen = 0
        for i in 0..<count where peakVal[i] >= thr { chosen = i; break }

        let t = peakIdx[chosen]
        let (_, peak) = parabolic(nsdf[t - 1], nsdf[t], nsdf[t + 1])
        let period = refinePeak(around: t, scale: scale)
        guard period > 0 else { return nil }
        return PitchEstimate(frequency: sampleRate / period, clarity: min(1, peak))
    }

    /// Builds the window and its normalised autocorrelation ρ(τ) = 2 Σ w_j w_{j+τ} / Σ (w_j² + w_{j+τ}²).
    private func prepare(n: Int, fftN: Int) {
        guard n != preparedN || taper != preparedTaper else { return }
        preparedN = n; preparedTaper = taper
        let edge = max(0, min(n / 2, Int(Float(n) * taper / 2)))
        for i in 0..<n {
            let d = min(i, n - 1 - i)
            win[i] = d >= edge || edge == 0 ? 1 : 0.5 * (1 - cos(.pi * (Float(d) + 0.5) / Float(edge)))
        }
        let half = fftN / 2, log2n = vDSP_Length(fftN.trailingZeroBitCount)
        memcpy(x, win, n * MemoryLayout<Float>.size)
        memset(x + n, 0, (fftN - n) * MemoryLayout<Float>.size)
        var split = DSPSplitComplex(realp: re, imagp: im)
        x.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
        let dc = re[0] * re[0], nyq = im[0] * im[0]
        vDSP_zvmags(&split, 1, tmp, 1, vDSP_Length(half))
        memcpy(re, tmp, half * MemoryLayout<Float>.size)
        memset(im, 0, half * MemoryLayout<Float>.size)
        re[0] = dc; im[0] = nyq
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
        tmp.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half)) }
        var ss: Float = 0
        vDSP_svesq(win, 1, &ss, vDSP_Length(n))
        let scale = Double(ss) / Double(tmp[0])
        var m = 2 * Double(ss)
        rho[0] = 1
        for tau in 1..<n {
            let a = Double(win[tau - 1]), b = Double(win[n - tau])
            m -= a * a + b * b
            rho[tau] = m > 1e-9 ? max(0.05, Float(2 * Double(tmp[tau]) * scale / m)) : 1
        }
    }

    /// Band-limited refinement: r(τ) is band-limited, so evaluate it between lags with a Hann-windowed
    /// sinc kernel and maximise 2 r(τ) / m(τ) by golden-section search on [t-1, t+1].
    private func refinePeak(around t: Int, scale: Float) -> Double {
        let half = 24
        let r = tmp, s = Double(scale)
        func rAt(_ tau: Double) -> Double {
            let base = Int(tau.rounded(.down))
            var acc = 0.0, norm = 0.0
            for k in (base - half + 1)...(base + half) {
                let x = tau - Double(k)
                let sinc = abs(x) < 1e-9 ? 1 : sin(.pi * x) / (.pi * x)
                let c1 = cos(.pi * x / Double(half)), c2 = 2 * c1 * c1 - 1, c3 = 4 * c1 * c1 * c1 - 3 * c1
                let w = 0.35875 + 0.48829 * c1 + 0.14128 * c2 + 0.01168 * c3
                acc += Double(r[abs(k)]) * sinc * w
                norm += sinc * w
            }
            return acc / norm * s
        }
        func f(_ tau: Double) -> Double {
            let i = Int(tau.rounded(.down)), fr = tau - Double(i)
            let m = Double(mArr[i]) * (1 - fr) + Double(mArr[i + 1]) * fr
            return m > 1e-12 ? 2 * rAt(tau) / m : 0
        }
        let g = 0.6180339887498949
        var a = Double(t) - 1, b = Double(t) + 1
        var c = b - g * (b - a), d = a + g * (b - a)
        var fc = f(c), fd = f(d)
        for _ in 0..<22 {
            if fc > fd { b = d; d = c; fd = fc; c = b - g * (b - a); fc = f(c) }
            else { a = c; c = d; fc = fd; d = a + g * (b - a); fd = f(d) }
        }
        return 0.5 * (a + b)
    }
}

/// Parabolic interpolation around a sample: returns (offset in -0.5...0.5, interpolated value).
@inline(__always)
func parabolic(_ a: Float, _ b: Float, _ c: Float) -> (Float, Float) {
    let den = a - 2 * b + c
    guard abs(den) > 1e-20 else { return (0, b) }
    let d = 0.5 * (a - c) / den
    return (d, b - 0.25 * (a - c) * d)
}
