// Limiter1176.h
// UREI 1176LN Peak Limiter, built from the user's Rev D (S/N suffix "D", 1-9-70) and
// Rev F (3-15-73, updated to S/N suffix "K") drawings. One class holds both channels
// of the plugin so the STEREO mode can link them the way the J1 stereo interconnect
// ties two units' gate storage together.
//
// Signal path per channel (everything at 4x the host rate):
//
//   INPUT attenuator -> input stage           REV D / REV F: "T" attenuator into the
//                                             UTC 0-12 input transformer
//                                             REV G (the Rev F drawing as drawn):
//                                             IC2 balanced op-amp input, R5 10K pot
//   -> R6 27K into the FET Q1 (drain to ground through the channel): a voltage
//      divider whose lower leg is the FET's channel conductance. The LN circuit
//      feeds about half the drain signal back to the gate, cancelling most of the
//      FET's even-order distortion (R16 distortion trim); what is left is a named
//      constant.
//   -> signal preamp Q2-Q4: gain 1 + R21/R14 (Rev F: 7.5K/180) or 1 + R15/R84
//      (Rev D: 6.8K/180)
//   -> OUTPUT attenuator (R27 / R65 front-panel pot)
//   -> line amp + output transformer          REV D: Q4-Q6 class A (2N3053) into UA-5002
//                                             REV F/G: Q5-Q9 push-pull class AB into
//                                             the 163-12614 (LL5402)
//
//   The side chain is fed from the preamp output (before the OUTPUT control), so
//   INPUT sets the amount of limiting and OUTPUT is only make-up gain:
//   preamp out -> R26/R25/R24/R2/R23 divider, tapped by the RATIO buttons (B poles)
//   -> GR control amp Q12-Q15 -> CR3/CR4 voltage doubler (C19/C20) -> threshold set
//   by the R42-R44 bias network (A poles) -> ATTACK (R76 + R77 25K, C22 speed-up)
//   into the gate storage (C27 0.22u) -> RELEASE (R78 5M + R79 270K) back to the
//   "Q" bias (R81) -> FET gate.
//
//   FET channel conductance: g = 2 beta nVt softplus((Vgs - Vp) / nVt): exponential
//   just above pinch-off (where the 1176 works: its ratios stay steady over the
//   first 15-20 dB) turning into the square-law triode conductance at deep
//   reduction (where the real unit's curves flatten off).
//
// Volts in and out, double precision, plain C++98, no allocation after construction.

#ifndef TB1176_LIMITER1176_H
#define TB1176_LIMITER1176_H

#include "Filters.h"
#include "Oversampler4x.h"

namespace tb1176
{

enum Revision { kRevD = 0, kRevF, kRevG, kNumRevisions };
enum Ratio    { kRatio4 = 0, kRatio8, kRatio12, kRatio20, kRatioAll, kNumRatios };
enum Mode     { kModeMono = 0, kModeStereo, kModeDual, kNumModes };

// Input or output transformer: a coupling high-pass, low-frequency core saturation
// (flux = leaky integral of the voltage) and a high-frequency roll-off.
struct Transformer
{
    FirstOrder hp, lp, shelf;
    double phi, leak, phiScale, satK, satV2;
    bool useShelf;

    Transformer() : phi (0.0), leak (1.0), phiScale (0.0), satK (0.0), satV2 (1.0), useShelf (false) {}
    void reset() { hp.reset(); lp.reset(); shelf.reset(); phi = 0.0; }
    void setup (double hpHz, double lpHz, double satVolts, double satAmount,
                double shelfHz, double shelfDb, double fs);
    inline double tick (double x)
    {
        phi = phi * leak + x * phiScale;            // volts at 50 Hz -> phi of the same size
        double y = x - satK * phi * phi * phi / satV2;
        if (useShelf) y = shelf.tick (y);
        return lp.tick (hp.tick (y));
    }
};

// One channel's signal path (the gate storage lives in Limiter1176 so it can be linked)
struct Channel
{
    Transformer inXfmr, outXfmr;
    FirstOrder preLp, icLp, lineLp;
    FirstOrder dcBlock;
    double clampV;          // CR4 / C20 clamp of the voltage doubler
    double lastGain;        // FET divider gain of the last sample (for the GR meter)
    double outSq;           // mean square of the output (VU)
    double drive;           // side-chain drive above threshold this sample
    Oversampler4x up, down;
    void reset();
};

class Limiter1176
{
public:
    Limiter1176();

    void prepare (double sampleRate);
    void reset();

    // Front panel (0..1 rotation; buttons as enums), left to right
    void setInput (double v);           // INPUT dial (inf .. 0 dB attenuation)
    void setOutput (double v);          // OUTPUT dial
    void setAttack (double v);          // 0 = OFF (GR disabled), then 1 .. 7 (7 fastest)
    void setRelease (double v);         // 1 .. 7 (7 fastest)
    void setRatio (int r);              // 4, 8, 12, 20, all buttons in
    // Plugin strip
    void setRevision (int rev);
    void setMode (int m);

    // Stereo in and out (MONO sums the inputs to one unit and feeds both outputs)
    void process (const float* inL, const float* inR, float* outL, float* outR, int n);

    static int latencySamples() { return Oversampler4x::latencySamples(); }

    // Introspection (panel, wrapper, tests)
    static double dialDb (double v);                 // attenuation of the INPUT / OUTPUT dial, dB (<= 0)
    static double dialGain (double v);
    static bool   attackOff (double v) { return v < kAttackOffEnd - 1e-6; }   // float-stored 0.04 is still position 1
    static double attackPos (double v);              // 1 .. 7 on the dial
    static double releasePos (double v);             // 1 .. 7
    static double attackSeconds (double v);
    static double releaseSeconds (double v);
    double grDb (int ch) const;                      // gain reduction now, dB (>= 0)
    double outDbu (int ch) const;                    // output level (RMS, VU integration), dBu
    int    revision() const { return rev; }

    static const double kVoltsPerUnit;               // 1.0 in the host = this many volts peak
    static const double kAttackOffEnd;

private:
    void   configureRevision();
    inline double tickChannel (Channel& c, double x, double gateV);

    double fs, fs4;
    int rev, ratio, mode;
    bool grOn;

    // Smoothed controls
    double inG, inT, outG, outT, smK;
    double atkK, relK;

    // Revision-dependent values
    double preGain, lineGain;
    bool   icInput, classA;

    // Side chain / gate (one storage per channel; STEREO shares channel 0's)
    double vc[2];
    double tap, vth, lambdaQ, atkScale;
    Channel ch[2];

    double u0, clampK, vuK;
};

} // namespace tb1176

#endif
