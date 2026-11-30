// Limiter1176.cpp
// See Limiter1176.h for the circuit. Values read from the drawings are marked
// (drawing); everything else is a named estimate, listed in the README, to be
// tuned by ear.

#include "Limiter1176.h"

#include <cmath>
#include <cstring>

namespace tb1176
{

const double Limiter1176::kVoltsPerUnit = 8.72;    // 0 dBFS sine = +18 dBu (6.16 V RMS)
const double Limiter1176::kAttackOffEnd = 0.04;    // the ATTACK knob's OFF click

namespace
{
    // ---- FET gain-reduction stage (both drawings)
    const double kR6      = 27000.0;   // R6 / R5 27K series resistor (drawing)
    const double kBeta    = 2.8e-3;    // BF245A / UREI 13-0027: Idss ~4 mA, Vp ~ -1.2 V (estimate)
    const double kVp      = -1.2;
    const double kNVt     = 0.04;      // slope factor x thermal voltage just above pinch-off (estimate)
    const double kRestLossDb = 1.0;    // "Q" bias: the FET just conducting, 1 dB down (calibration procedure)
    const double kLambda  = 0.47;      // LN gate feedback: ~half the drain signal (R16 trim); 0.5 cancels fully
    const double kVMin    = 0.05;      // bounds the even-order term near pinch-off (estimate)
    const double kKg      = 0.10;      // GR amp storage volts -> gate volts (estimate)

    // ---- Signal preamp (drawing): gain 1 + feedback / emitter resistor
    const double kPreGainD = 1.0 + 6800.0 / 180.0;   // R15 6.8K, R84 180
    const double kPreGainF = 1.0 + 7500.0 / 180.0;   // R21 7.5K, R14 180
    const double kPreRail  = 11.0;                   // Q4 swing on the 25.8 V rail
    const double kPreLpHz  = 150000.0;

    // ---- Input stage
    const double kInStepUp   = 1.6;    // UTC 0-12 input transformer voltage step-up (estimate)
    const double kIcRail     = 13.0;   // IC2 (5532) output swing
    const double kInSatV     = 9.0;    // input transformer core: saturation starts (V at 50 Hz)
    const double kInSatAmt   = 0.015;

    // ---- Line amps and output transformers (overall small-signal gain matched across revisions)
    const double kLineGainF  = 4.7;    // F/G: max gain ~ 49 dB with both dials at 0 (estimate)
    const double kCeilF      = 19.0;   // class AB push-pull: about +27 dBu before clipping
    const double kKneeF      = 2.0;
    const double kXoverV     = 0.03;   // class AB crossover region (estimate)
    const double kXoverAmt   = 0.03;
    const double kCeilDPos   = 13.0;   // class A 2N3053: about +23 dBu, earlier on the starved side
    const double kCeilDNeg   = 10.0;
    const double kKneeD      = 3.5;
    const double kH2D        = 0.0006; // class A even harmonic (per volt)
    const double kOutSatAmtD = 0.03, kOutSatVD = 18.0, kShelfHzD = 70.0, kShelfDbD = 1.0;   // UA-5002
    const double kOutSatAmtF = 0.02, kOutSatVF = 26.0;                                     // 163-12614

    // ---- Side chain
    const double kKgr      = 6.1;      // GR control amp Q12-Q15 gain (estimate, sets the thresholds)
    const double kGrRail   = 14.0;     // GR amp output swing
    const double kClampTau = 0.32;     // C20 6.8u x R75 47K
    // RATIO taps of the R26 56K / R25 68K / R24 56K / R2 56K / R23 47K divider (drawing)
    const double kTap[kNumRatios] = {
        47.0 / 283.0, 103.0 / 283.0, 159.0 / 283.0, 227.0 / 283.0,
        2.0 * 227.0 / 283.0              // all buttons: the shorted bias network (estimate)
    };
    // Threshold (doubler volts) per ratio, from the R42-R44 bias network; set so the slope at
    // about 10 dB of reduction is 4, 8, 12 and 20 to 1
    const double kVth[kNumRatios] = { 1.15, 3.82, 6.8, 12.7, 12.7 };
    const double kAllLambda  = 0.38;   // all buttons: the shifted bias leaves more FET distortion
    const double kAllOverU   = 0.9;    // ... and the FET conducting a little more at rest
    const double kAllAttack  = 0.6;    // ... and a quicker attack

    // ATTACK 20 us (7) .. 800 us (1), RELEASE 50 ms (7) .. 1.1 s (1) (UREI specification)
    const double kAtkFast = 20e-6, kAtkSlow = 800e-6, kRelFast = 0.05, kRelSlow = 1.1;

    inline double softplus (double u)
    {
        if (u > 30.0) return u;
        if (u < -30.0) return std::exp (u);
        return std::log (1.0 + std::exp (u));
    }
    inline double clampd (double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }

    // Class A: soft, asymmetric (the side the 2N3053 runs out of current on goes first)
    inline double classAStage (double x, double ceilP, double ceilN, double knee, double h2)
    {
        x += h2 * x * x;
        if (x >= 0.0)
        {
            const double k = ceilP - knee;
            return x <= k ? x : k + knee * std::tanh ((x - k) / knee);
        }
        const double k = ceilN - knee;
        return -x <= k ? x : -(k + knee * std::tanh ((-x - k) / knee));
    }
    // Class AB: a trace of crossover, then symmetric clipping
    inline double classAB (double x, double ceil, double knee, double xo, double amt)
    {
        x -= amt * xo * std::tanh (x / xo);
        const double a = std::fabs (x), k = ceil - knee;
        if (a <= k) return x;
        const double c = k + knee * std::tanh ((a - k) / knee);
        return x < 0.0 ? -c : c;
    }
}

//==============================================================================
void Transformer::setup (double hpHz, double lpHz, double satVolts, double satAmount,
                         double shelfHz, double shelfDb, double fs)
{
    hp.highpass (hpHz, fs);
    lp.lowpass (lpHz < 0.45 * fs ? lpHz : 0.45 * fs, fs);
    leak = 1.0 - 2.0 * kPi * 5.0 / fs;                // the core's flux decays below ~5 Hz
    phiScale = 2.0 * kPi * 50.0 / fs;
    satK = satAmount;
    satV2 = satVolts * satVolts;
    useShelf = shelfDb != 0.0;
    if (useShelf)
    {
        const double g = std::pow (10.0, shelfDb / 20.0), w = 2.0 * kPi * shelfHz;
        shelf.setAnalog (1.0, g * w, 1.0, w, fs);      // (s + g w) / (s + w): +shelfDb below shelfHz
    }
}

void Channel::reset()
{
    inXfmr.reset(); outXfmr.reset();
    preLp.reset(); icLp.reset(); lineLp.reset(); dcBlock.reset();
    clampV = 0.0; lastGain = 1.0; outSq = 0.0; drive = 0.0;
    up.reset(); down.reset();
}

//==============================================================================
Limiter1176::Limiter1176()
    : fs (44100.0), fs4 (176400.0), rev (kRevF), ratio (kRatio4), mode (kModeStereo), grOn (true),
      inG (0.0), inT (0.0), outG (0.0), outT (0.0), smK (0.001), atkK (0.1), relK (0.0001),
      tap (kTap[0]), vth (kVth[0]), lambdaQ (kLambda), atkScale (1.0)
{
    vc[0] = vc[1] = 0.0;
    setInput (0.5); setOutput (0.5); setAttack (0.36); setRelease (0.667);
    prepare (44100.0);
}

void Limiter1176::prepare (double sampleRate)
{
    fs = sampleRate > 1000.0 ? sampleRate : 1000.0;
    fs4 = fs * 4.0;
    smK = 1.0 - std::exp (-1.0 / (0.02 * fs));          // dials settle in ~20 ms
    clampK = 1.0 - std::exp (-1.0 / (kClampTau * fs4));
    vuK = 1.0 - std::exp (-1.0 / (0.065 * fs));        // VU integration (the panel adds the needle)
    {
        const double restG = (std::pow (10.0, kRestLossDb / 20.0) - 1.0) / kR6;
        u0 = std::log (std::exp (restG / (2.0 * kBeta * kNVt)) - 1.0);
    }
    configureRevision();
    reset();
}

void Limiter1176::reset()
{
    for (int c = 0; c < 2; ++c) { ch[c].reset(); vc[c] = 0.0; }
    inG = inT; outG = outT;
}

void Limiter1176::configureRevision()
{
    classA  = rev == kRevD;
    icInput = rev == kRevG;
    preGain = rev == kRevD ? kPreGainD : kPreGainF;
    lineGain = kLineGainF * kPreGainF / preGain;        // same overall gain on every revision
    for (int c = 0; c < 2; ++c)
    {
        Channel& h = ch[c];
        h.inXfmr.setup (3.0, 100000.0, kInSatV, kInSatAmt, 0.0, 0.0, fs4);
        h.icLp.lowpass (clampd (100000.0, 1.0, 0.45 * fs4), fs4);
        h.preLp.lowpass (clampd (kPreLpHz, 1.0, 0.45 * fs4), fs4);
        if (classA) h.outXfmr.setup (6.0, 70000.0, kOutSatVD, kOutSatAmtD, kShelfHzD, kShelfDbD, fs4);
        else        h.outXfmr.setup (3.0, 120000.0, kOutSatVF, kOutSatAmtF, 0.0, 0.0, fs4);
        h.dcBlock.highpass (2.0, fs4);
    }
}

//==============================================================================
double Limiter1176::dialDb (double v)
{
    // INPUT / OUTPUT dial markings, evenly spaced: inf 48 36 30 24 18 12 6 0
    static const double marks[9] = { -200.0, -48.0, -36.0, -30.0, -24.0, -18.0, -12.0, -6.0, 0.0 };
    v = clampd (v, 0.0, 1.0) * 8.0;
    int i = (int) v;
    if (i >= 8) return 0.0;
    const double f = v - i;
    if (i == 0)
    {
        // from off up to -48 dB: linear in amplitude
        const double g = f * std::pow (10.0, -48.0 / 20.0);
        return g > 1e-10 ? 20.0 * std::log10 (g) : -200.0;
    }
    return marks[i] + (marks[i + 1] - marks[i]) * f;
}
double Limiter1176::dialGain (double v)
{
    const double d = dialDb (v);
    return d <= -199.0 ? 0.0 : std::pow (10.0, d / 20.0);
}
double Limiter1176::attackPos (double v)  { return 1.0 + 6.0 * clampd ((v - kAttackOffEnd) / (1.0 - kAttackOffEnd), 0.0, 1.0); }
double Limiter1176::releasePos (double v) { return 1.0 + 6.0 * clampd (v, 0.0, 1.0); }
double Limiter1176::attackSeconds (double v)
{
    return kAtkSlow * std::pow (kAtkFast / kAtkSlow, (attackPos (v) - 1.0) / 6.0);
}
double Limiter1176::releaseSeconds (double v)
{
    return kRelSlow * std::pow (kRelFast / kRelSlow, (releasePos (v) - 1.0) / 6.0);
}

void Limiter1176::setInput (double v)  { inT = dialGain (v); }
void Limiter1176::setOutput (double v) { outT = dialGain (v); }
void Limiter1176::setAttack (double v)
{
    grOn = ! attackOff (v);
    atkK = 1.0 - std::exp (-1.0 / (attackSeconds (v) * atkScale * fs4));
}
void Limiter1176::setRelease (double v)
{
    relK = 1.0 - std::exp (-1.0 / (releaseSeconds (v) * fs4));
}
void Limiter1176::setRatio (int r)
{
    ratio = r < 0 ? 0 : (r >= kNumRatios ? kNumRatios - 1 : r);
    tap = kTap[ratio];
    vth = kVth[ratio];
    lambdaQ = ratio == kRatioAll ? kAllLambda : kLambda;
    const double newScale = ratio == kRatioAll ? kAllAttack : 1.0;
    if (newScale != atkScale)
    {
        // keep the attack time in step with the new scale
        const double sec = -1.0 / (std::log (1.0 - atkK) * fs4) / atkScale;
        atkScale = newScale;
        atkK = 1.0 - std::exp (-1.0 / (sec * atkScale * fs4));
    }
}
void Limiter1176::setRevision (int r)
{
    r = r < 0 ? 0 : (r >= kNumRevisions ? kNumRevisions - 1 : r);
    if (r == rev) return;
    rev = r;
    configureRevision();         // filter states are kept, so the switch is click-free
}
void Limiter1176::setMode (int m)
{
    m = m < 0 ? 0 : (m >= kNumModes ? kNumModes - 1 : m);
    if (m == mode) return;
    if (m == kModeStereo) vc[1] = vc[0] = (vc[0] > vc[1] ? vc[0] : vc[1]);
    if (m == kModeMono || mode == kModeMono) ch[1] = ch[0], vc[1] = vc[0];
    mode = m;
}

double Limiter1176::grDb (int c) const
{
    const double rest = std::pow (10.0, -kRestLossDb / 20.0);
    const double g = ch[c & 1].lastGain;
    return g > 1e-9 ? clampd (20.0 * std::log10 (rest / g), 0.0, 60.0) : 60.0;
}
double Limiter1176::outDbu (int c) const
{
    const double rms = std::sqrt (ch[c & 1].outSq);
    return rms > 1e-9 ? 20.0 * std::log10 (rms / 0.7746) : -180.0;
}

//==============================================================================
inline double Limiter1176::tickChannel (Channel& c, double x, double gateV)
{
    // Input stage
    double vs;
    if (icInput) vs = c.icLp.tick (railClip (x, kIcRail)) * kInStepUp;   // level-matched to the transformer
    else         vs = c.inXfmr.tick (x * kInStepUp);
    vs *= inG;

    // FET divider. Channel conductance from the gate (storage + Q bias), even-order
    // term from the uncancelled part of the drain signal on the gate.
    static const double G6 = 1.0 / kR6;
    double u = u0 + kKg * gateV / kNVt + (ratio == kRatioAll ? kAllOverU : 0.0);
    u = u > (-kVp + 0.3) / kNVt ? (-kVp + 0.3) / kNVt : u;            // gate diode conducts
    const double v = kNVt * softplus (u);
    const double g = 2.0 * kBeta * v;
    const double A = g * (2.0 * lambdaQ - 1.0) / (2.0 * (v + kVMin));
    const double B = g + G6;
    const double cc = vs * G6;
    double disc = B * B + 4.0 * A * cc;
    if (disc < 0.0) disc = 0.0;
    const double vd = 2.0 * cc / (B + std::sqrt (disc));
    c.lastGain = G6 / B;

    // Preamp
    const double pre = c.preLp.tick (railClip (preGain * vd, kPreRail));

    // Side chain: RATIO tap, GR amp, voltage doubler, threshold
    const double sc = railClip (kKgr * tap * pre, kGrRail);
    double cl = c.clampV + (sc - c.clampV) * clampK;
    if (cl > sc) cl = sc;
    c.clampV = cl;
    c.drive = (sc - cl) - vth;

    // OUTPUT dial, line amp, output transformer
    const double line = outG * pre * lineGain;
    double y = classA ? classAStage (line, kCeilDPos, kCeilDNeg, kKneeD, kH2D) : classAB (line, kCeilF, kKneeF, kXoverV, kXoverAmt);
    y = c.dcBlock.tick (y);
    return c.outXfmr.tick (y);
}

//==============================================================================
void Limiter1176::process (const float* inL, const float* inR, float* outL, float* outR, int n)
{
    const double toV = kVoltsPerUnit, fromV = 1.0 / kVoltsPerUnit;
    const bool two = mode != kModeMono;
    for (int i = 0; i < n; ++i)
    {
        inG += (inT - inG) * smK;
        outG += (outT - outG) * smK;

        double xl = inL[i] * toV, xr = inR[i] * toV;
        if (! two) xl = 0.5 * (xl + xr);
        double ul[4], ur[4], yl[4], yr[4];
        ch[0].up.upsample (xl, ul);
        if (two) ch[1].up.upsample (xr, ur);

        for (int k = 0; k < 4; ++k)
        {
            yl[k] = tickChannel (ch[0], ul[k], vc[0]);
            if (two) yr[k] = tickChannel (ch[1], ur[k], vc[1]);

            // Gate storage: charged through ATTACK while the doubler is above threshold,
            // always discharged through RELEASE towards the Q bias
            if (! grOn) { vc[0] = vc[1] = 0.0; continue; }
            if (mode == kModeStereo)
            {
                const double d = ch[0].drive > ch[1].drive ? ch[0].drive : ch[1].drive;
                double s = vc[0];
                if (d > s) s += (d - s) * atkK;
                s -= s * relK;
                vc[0] = vc[1] = s;
            }
            else
            {
                const int nc = two ? 2 : 1;
                for (int c = 0; c < nc; ++c)
                {
                    double s = vc[c];
                    const double d = ch[c].drive;
                    if (d > s) s += (d - s) * atkK;
                    s -= s * relK;
                    vc[c] = s;
                }
            }
        }

        const double ol = ch[0].down.downsample (yl);
        ch[0].outSq += (ol * ol - ch[0].outSq) * vuK;
        outL[i] = (float) (ol * fromV);
        if (two)
        {
            const double orr = ch[1].down.downsample (yr);
            ch[1].outSq += (orr * orr - ch[1].outSq) * vuK;
            outR[i] = (float) (orr * fromV);
        }
        else
        {
            outR[i] = outL[i];
            ch[1].outSq = ch[0].outSq;
            ch[1].lastGain = ch[0].lastGain;
        }
    }
}

} // namespace tb1176
