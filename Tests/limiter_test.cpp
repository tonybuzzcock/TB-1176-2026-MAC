// limiter_test.cpp
// DSP tests for TB 1176 with numeric pass/fail. Usage: limiter_test [render-dir]
// Levels in dBu (0 dBu = 0.7746 V RMS); the plugin's 1.0 is Limiter1176::kVoltsPerUnit volts peak.

#include "../Source/DSP/Limiter1176.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <vector>
#include <string>

using namespace tb1176;

namespace
{
int failures = 0, checks = 0;
void check (bool ok, const char* what, double value)
{
    ++checks;
    std::printf ("%s  %-64s %.4g\n", ok ? "ok  " : "FAIL", what, value);
    if (! ok) ++failures;
}

const double kFs = 48000.0;
const double kPi2 = 6.283185307179586;

double dbuToUnit (double dbu) { return 0.7746 * std::sqrt (2.0) * std::pow (10.0, dbu / 20.0) / Limiter1176::kVoltsPerUnit; }
double unitRmsToDbu (double rms) { return 20.0 * std::log10 (rms * Limiter1176::kVoltsPerUnit / 0.7746 + 1e-30); }

struct Setup
{
    int rev, ratio, mode;
    double in, out, atk, rel;
    Setup() : rev (kRevF), ratio (kRatio4), mode (kModeDual), in (0.5), out (0.5), atk (0.36), rel (0.667) {}
};

Limiter1176* make (const Setup& s, double fs = kFs)
{
    Limiter1176* L = new Limiter1176();
    L->setRevision (s.rev); L->setRatio (s.ratio); L->setMode (s.mode);
    L->setInput (s.in); L->setOutput (s.out); L->setAttack (s.atk); L->setRelease (s.rel);
    L->prepare (fs);
    return L;
}

void run (Limiter1176& L, std::vector<float>& l, std::vector<float>& r, std::vector<float>& ol, std::vector<float>& orr)
{
    const int n = (int) l.size();
    ol.assign (n, 0.0f); orr.assign (n, 0.0f);
    for (int i = 0; i < n; i += 256)
    {
        const int k = (n - i) < 256 ? (n - i) : 256;
        L.process (&l[i], &r[i], &ol[i], &orr[i], k);
    }
}

double rms (const std::vector<float>& v, int a, int b)
{
    double s = 0.0;
    for (int i = a; i < b; ++i) s += (double) v[i] * v[i];
    return std::sqrt (s / (b - a));
}

// Steady output (dBu) of a sine at inDbu
double steady (const Setup& s, double inDbu, double hz = 1000.0, double* grOut = 0, std::vector<float>* keep = 0)
{
    Limiter1176* L = make (s);
    const int n = (int) (kFs * 1.5);
    std::vector<float> a (n), ol, orr;
    const double A = dbuToUnit (inDbu);
    for (int i = 0; i < n; ++i) a[i] = (float) (A * std::sin (kPi2 * hz * i / kFs));
    run (*L, a, a, ol, orr);
    if (grOut) *grOut = L->grDb (0);
    if (keep) *keep = ol;
    delete L;
    return unitRmsToDbu (rms (ol, n / 2, n));
}

// Harmonic amplitudes (relative to the fundamental) by correlation over whole cycles
double harmonic (const std::vector<float>& v, int a, int b, double hz, int h)
{
    double c = 0.0, s = 0.0, c1 = 0.0, s1 = 0.0;
    for (int i = a; i < b; ++i)
    {
        const double ph = kPi2 * hz * i / kFs;
        c += v[i] * std::cos (h * ph); s += v[i] * std::sin (h * ph);
        c1 += v[i] * std::cos (ph);    s1 += v[i] * std::sin (ph);
    }
    return std::sqrt (c * c + s * s) / std::sqrt (c1 * c1 + s1 * s1);
}
double thd (const std::vector<float>& v, double hz)
{
    const int a = (int) v.size() / 2, b = a + (int) (kFs / hz) * (int) (hz / 2);   // ~0.5 s of whole cycles
    double s = 0.0;
    for (int h = 2; h <= 7; ++h) { const double x = harmonic (v, a, b, hz, h); s += x * x; }
    return std::sqrt (s);
}

void writeWav (const std::string& path, const std::vector<float>& l, const std::vector<float>& r)
{
    FILE* f = std::fopen (path.c_str(), "wb");
    if (! f) return;
    const unsigned n = (unsigned) l.size(), bytes = n * 4;
    const unsigned hdr[] = { 0x46464952u, 36 + bytes, 0x45564157u, 0x20746d66u, 16, 0x00020001u, (unsigned) kFs, (unsigned) kFs * 4, 0x00100004u, 0x61746164u, bytes };
    std::fwrite (hdr, 4, 11, f);
    for (unsigned i = 0; i < n; ++i)
    {
        short s[2];
        for (int c = 0; c < 2; ++c)
        {
            double x = (c ? r[i] : l[i]) * 32767.0;
            x = x > 32767.0 ? 32767.0 : (x < -32768.0 ? -32768.0 : x);
            s[c] = (short) x;
        }
        std::fwrite (s, 2, 2, f);
    }
    std::fclose (f);
}

// Gain reduction trace for a level step (low -> high at t0, back at t1)
std::vector<double> stepTrace (const Setup& s, double lowDbu, double highDbu, double t0, double t1, double total, double toneHz = 3000.0)
{
    Limiter1176* L = make (s);
    std::vector<double> gr;
    const int n = (int) (kFs * total);
    const double lo = dbuToUnit (lowDbu), hi = dbuToUnit (highDbu);
    float a, b, o1, o2;
    for (int i = 0; i < n; ++i)
    {
        const double t = i / kFs;
        const double A = (t >= t0 && t < t1) ? hi : lo;
        a = b = (float) (A * std::sin (kPi2 * toneHz * t));
        L->process (&a, &b, &o1, &o2, 1);
        gr.push_back (L->grDb (0));
    }
    delete L;
    return gr;
}
// Seconds from index i0 until the trace crosses 'level'
double timeTo (const std::vector<double>& g, int i0, double level, bool rising)
{
    for (int i = i0; i < (int) g.size(); ++i)
        if (rising ? g[i] >= level : g[i] <= level) return (i - i0) / kFs;
    return 99.0;
}
} // namespace

int main (int argc, char** argv)
{
    const std::string dir = argc > 1 ? argv[1] : ".";
    const char* const revName[3] = { "D", "F", "G" };

    // 1. Calibration (the 1176LN calibration procedure): 0 dBu, dials at 12 o'clock, GR off -> about +1 VU
    for (int r = 0; r < 3; ++r)
    {
        Setup s; s.rev = r; s.atk = 0.0;
        char t[96]; std::snprintf (t, sizeof (t), "Rev %s: 0 dBu in, dials at noon, attack OFF -> dBu out (~+1)", revName[r]);
        const double o = steady (s, 0.0);
        check (o > 0.0 && o < 2.5, t, o);
    }
    {
        Setup s; s.atk = 0.0; s.rev = kRevD; const double d = steady (s, -10.0);
        s.rev = kRevG; const double g = steady (s, -10.0);
        s.rev = kRevF; const double f = steady (s, -10.0);
        check (std::fabs (d - f) < 0.3 && std::fabs (g - f) < 0.3, "small-signal level matched across D / F / G (max dB diff)",
               std::fabs (d - f) > std::fabs (g - f) ? std::fabs (d - f) : std::fabs (g - f));
    }

    // 2. 20:1 at the calibration settings: about 10 dB of reduction
    {
        Setup s; s.ratio = kRatio20; double gr;
        steady (s, 0.0, 1000.0, &gr);
        check (gr > 7.0 && gr < 13.0, "20:1, 0 dBu, dials at noon: GR dB (~10)", gr);
    }

    // 3. Ratios: slope over 3 dB steps around 10 dB of reduction, every revision
    const double target[4] = { 4.0, 8.0, 12.0, 20.0 };
    for (int r = 0; r < 3; ++r)
        for (int q = 0; q < 4; ++q)
        {
            Setup s; s.rev = r; s.ratio = q;
            double lvl = -30.0, gr = 0.0;
            while (gr < 8.5 && lvl < 20.0) { lvl += 1.0; steady (s, lvl, 1000.0, &gr); }
            const double o1 = steady (s, lvl), o2 = steady (s, lvl + 3.0);
            const double ratio = 3.0 / (o2 - o1);
            char t[96]; std::snprintf (t, sizeof (t), "Rev %s ratio %2.0f:1 measured near 10 dB GR", revName[r], target[q]);
            check (ratio > target[q] * 0.8 && ratio < target[q] * 1.25, t, ratio);
        }
    {
        Setup s; s.ratio = kRatio20; double g20, gall;
        steady (s, 0.0, 1000.0, &g20);
        s.ratio = kRatioAll; steady (s, 0.0, 1000.0, &gall);
        check (gall > g20 + 3.0, "all buttons in: more reduction than 20:1 at the same input (dB)", gall - g20);
        std::vector<float> a, b;
        s.ratio = kRatio20; steady (s, 0.0, 1000.0, 0, &a);
        s.ratio = kRatioAll; steady (s, 0.0, 1000.0, 0, &b);
        check (thd (b, 1000.0) > thd (a, 1000.0) * 1.5, "all buttons in: more distortion than 20:1 (THD ratio)", thd (b, 1000.0) / thd (a, 1000.0));
    }
    {
        Setup s; s.ratio = kRatio4; double gr;
        steady (s, -30.0, 1000.0, &gr);
        check (gr < 0.2, "below threshold: no gain reduction (dB)", gr);
        s.atk = 0.0; steady (s, 10.0, 1000.0, &gr);
        check (gr < 0.2, "ATTACK OFF: gain reduction disabled even when hot (dB)", gr);
    }

    // 4. INPUT sets the limiting, OUTPUT is make-up only
    {
        Setup s; s.ratio = kRatio8; double g1, g2;
        const double o1 = steady (s, 0.0, 1000.0, &g1);
        s.out = 0.75; const double o2 = steady (s, 0.0, 1000.0, &g2);
        check (std::fabs (g1 - g2) < 0.3, "OUTPUT dial does not change the gain reduction (dB diff)", std::fabs (g1 - g2));
        check (o2 - o1 > 10.0 && o2 - o1 < 14.0, "OUTPUT 24 -> 12: about +12 dB (dB)", o2 - o1);
        Setup t; t.ratio = kRatio8; double ga, gb;
        steady (t, 0.0, 1000.0, &ga); t.in = 0.625; steady (t, 0.0, 1000.0, &gb);
        check (gb > ga + 3.0, "INPUT 24 -> 18: more gain reduction (dB)", gb - ga);
        double prev = -1e9; bool mono = true;
        for (int i = 0; i <= 40; ++i) { const double d = Limiter1176::dialDb (i / 40.0); if (d < prev) mono = false; prev = d; }
        check (mono && Limiter1176::dialDb (1.0) == 0.0 && Limiter1176::dialDb (0.5) == -24.0, "dial law monotonic, 0 at full, 24 at noon", prev);
    }

    // 5. Attack (8 kHz tone so the waveform doesn't hide the attack) and release (3 kHz), 20:1
    {
        Setup s; s.ratio = kRatio20; s.rel = 0.667;
        s.atk = 1.0; std::vector<double> fast = stepTrace (s, -20.0, 10.0, 0.2, 0.6, 0.6, 8000.0);
        s.atk = Limiter1176::kAttackOffEnd + 1e-6; std::vector<double> slow = stepTrace (s, -20.0, 10.0, 0.2, 0.6, 0.6, 8000.0);
        const int i0 = (int) (0.2 * kFs) + Limiter1176::latencySamples() / 2;   // the upsampler's delay
        const double fin = fast.back(), fin2 = slow.back();
        const double tf = timeTo (fast, i0, fin * 0.63, true), ts = timeTo (slow, i0, fin2 * 0.63, true);
        check (tf < 0.1e-3, "ATTACK 7: 63% of the reduction within (s, < 100 us)", tf);
        check (ts > tf * 3.0 + 1e-4, "ATTACK 1 much slower than ATTACK 7 (ratio)", ts / tf);
        check (ts > 0.15e-3 && ts < 4e-3, "ATTACK 1: 63% of the reduction (s, 0.15 - 4 ms)", ts);
        check (fin > 15.0, "+10 dBu at 20:1: deep reduction (dB)", fin);
    }
    {
        Setup s; s.ratio = kRatio20; s.atk = 1.0;
        const int i1 = (int) (0.5 * kFs);
        s.rel = 1.0; std::vector<double> fast = stepTrace (s, -40.0, 4.0, 0.1, 0.5, 1.5);
        s.rel = 0.0; std::vector<double> slow = stepTrace (s, -40.0, 4.0, 0.1, 0.5, 4.5);
        const double g0 = fast[i1 - 1], g1 = slow[i1 - 1];
        const double tf = timeTo (fast, i1, g0 * 0.37, false), ts = timeTo (slow, i1, g1 * 0.37, false);
        check (tf > 0.02 && tf < 0.2, "RELEASE 7: recovers 63% (s, ~50 ms)", tf);
        check (ts > 0.5 && ts < 3.0, "RELEASE 1: recovers 63% (s, ~1.1 s)", ts);
    }

    // 6. Revisions: the class A Rev D distorts earlier and with more 2nd harmonic; F/G go cleaner and louder
    {
        Setup s; s.atk = 0.0; s.in = 0.625; s.out = 0.75;      // hot line amp (about +19 dBu), no limiting
        std::vector<float> d, f, g;
        s.rev = kRevD; const double od = steady (s, 0.0, 1000.0, 0, &d);
        s.rev = kRevF; const double of = steady (s, 0.0, 1000.0, 0, &f);
        s.rev = kRevG; steady (s, 0.0, 1000.0, 0, &g);
        const int a = (int) d.size() / 2, b = a + 24000;
        std::printf ("      hot line amp: D %.1f dBu THD %.2f%% (h2 %.2f%%), F %.1f dBu THD %.2f%%, G THD %.2f%%\n",
                     od, thd (d, 1000.0) * 100.0, harmonic (d, a, b, 1000.0, 2) * 100.0, of, thd (f, 1000.0) * 100.0, thd (g, 1000.0) * 100.0);
        check (thd (d, 1000.0) > thd (f, 1000.0) * 2.0, "Rev D class A distorts more than Rev F when driven (ratio)", thd (d, 1000.0) / thd (f, 1000.0));
        check (harmonic (d, a, b, 1000.0, 2) > harmonic (d, a, b, 1000.0, 3) * 0.5, "Rev D: strong 2nd harmonic (h2 / h3)", harmonic (d, a, b, 1000.0, 2) / harmonic (d, a, b, 1000.0, 3));
        Setup n; n.atk = 0.0; std::vector<float> nf;
        n.rev = kRevF; steady (n, 0.0, 1000.0, 0, &nf);
        check (thd (nf, 1000.0) < 0.005, "Rev F at +1 dBu out, no limiting: THD (< 0.5%)", thd (nf, 1000.0));
        Setup m; m.ratio = kRatio8; std::vector<float> mf;
        steady (m, 0.0, 1000.0, 0, &mf);
        check (thd (mf, 1000.0) < 0.03, "Rev F, 8:1, ~10 dB GR: FET distortion (< 3%)", thd (mf, 1000.0));
        Setup lo; lo.atk = 0.0; lo.rev = kRevD;
        const double l50 = steady (lo, -10.0, 40.0), l1k = steady (lo, -10.0, 1000.0);
        check (l50 - l1k > 0.3 && l50 - l1k < 2.0, "Rev D output transformer: a little more low end at 40 Hz (dB)", l50 - l1k);
        lo.rev = kRevF;
        const double f50 = steady (lo, -10.0, 40.0), f1k = steady (lo, -10.0, 1000.0);
        check (std::fabs (f50 - f1k) < 0.4, "Rev F: flat at 40 Hz (dB)", f50 - f1k);
        const double f20k = steady (lo, -10.0, 18000.0);
        check (std::fabs (f20k - f1k) < 1.0, "Rev F: flat at 18 kHz (dB)", f20k - f1k);
    }

    // 7. Modes
    {
        const int n = (int) (kFs * 1.0);
        std::vector<float> l (n), r (n, 0.0f), ol, orr;
        for (int i = 0; i < n; ++i) l[i] = (float) (dbuToUnit (6.0) * std::sin (kPi2 * 1000.0 * i / kFs));
        std::vector<float> rq (n);
        for (int i = 0; i < n; ++i) rq[i] = (float) (dbuToUnit (-30.0) * std::sin (kPi2 * 500.0 * i / kFs));
        Setup s; s.ratio = kRatio8;
        s.mode = kModeStereo; Limiter1176* L = make (s); run (*L, l, rq, ol, orr);
        const double grS = L->grDb (1); delete L;
        s.mode = kModeDual; L = make (s); run (*L, l, rq, ol, orr);
        const double grD = L->grDb (1); delete L;
        check (grS > 5.0, "STEREO: a hot left side pulls the quiet right side down too (dB)", grS);
        check (grD < 0.2, "DUAL MONO: the quiet right side is left alone (dB)", grD);
        s.mode = kModeMono; L = make (s); run (*L, l, r, ol, orr);
        double diff = 0.0; for (int i = 0; i < n; ++i) diff += std::fabs (ol[i] - orr[i]);
        check (diff == 0.0 && rms (ol, n / 2, n) > 1e-3, "MONO: one unit fed from both inputs, the same on both outputs", diff);
        delete L;
    }

    // 8. Revision / ratio / mode switching while playing: no NaN, no jumps beyond the signal's size
    {
        Setup s; Limiter1176* L = make (s);
        bool ok = true; double peak = 0.0;
        for (int blk = 0; blk < 400; ++blk)
        {
            float a[64], b[64], o1[64], o2[64];
            for (int i = 0; i < 64; ++i) { const double t = (blk * 64 + i) / kFs; a[i] = (float) (0.3 * std::sin (kPi2 * 220.0 * t)); b[i] = (float) (0.3 * std::sin (kPi2 * 330.0 * t)); }
            L->setRevision (blk % 3); L->setRatio ((blk / 3) % 5); L->setMode ((blk / 7) % 3);
            L->setInput ((blk % 11) / 10.0); L->setOutput ((blk % 13) / 12.0); L->setAttack ((blk % 9) / 8.0); L->setRelease ((blk % 7) / 6.0);
            L->process (a, b, o1, o2, 64);
            for (int i = 0; i < 64; ++i) { if (! (o1[i] == o1[i]) || ! (o2[i] == o2[i])) ok = false; peak = std::max (peak, (double) std::fabs (o1[i])); }
        }
        check (ok && peak < 6.0, "automating every control while playing: finite, bounded (peak)", peak);
        delete L;
    }

    // 9. Stability: random settings x levels x sample rates, loud noise, DC, silence settles
    {
        std::srand (1176);
        const double rates[] = { 8000.0, 22050.0, 44100.0, 96000.0, 192000.0, 384000.0 };
        bool ok = true; double worst = 0.0;
        for (int t = 0; t < 60; ++t)
        {
            Setup s; s.rev = std::rand() % 3; s.ratio = std::rand() % 5; s.mode = std::rand() % 3;
            s.in = (std::rand() % 1001) / 1000.0; s.out = (std::rand() % 1001) / 1000.0;
            s.atk = (std::rand() % 1001) / 1000.0; s.rel = (std::rand() % 1001) / 1000.0;
            const double fs = rates[t % 6];
            Limiter1176* L = make (s, fs);
            const double amp = std::pow (10.0, -(std::rand() % 60) / 20.0) * 4.0;
            const int n = (int) (fs * 0.25);
            for (int i = 0; i < n; i += 128)
            {
                float a[128], b[128], o1[128], o2[128];
                for (int k = 0; k < 128; ++k)
                {
                    const double noise = ((std::rand() % 2001) - 1000) / 1000.0;
                    a[k] = (float) (amp * (t % 4 == 0 ? noise : std::sin (kPi2 * (41.0 + 37.0 * t) * (i + k) / fs)));
                    b[k] = (float) (t % 5 == 0 ? amp : -a[k]);     // DC on some runs
                }
                L->process (a, b, o1, o2, 128);
                for (int k = 0; k < 128; ++k)
                {
                    if (! (o1[k] == o1[k]) || ! (o2[k] == o2[k]) || std::fabs (o1[k]) > 1e3) ok = false;
                    worst = std::max (worst, (double) std::fabs (o1[k]));
                }
            }
            delete L;
        }
        check (ok, "random settings, 8 kHz .. 384 kHz, noise / sines / DC up to +30 dBu: stable (peak)", worst);

        Setup s; Limiter1176* L = make (s);
        float a[256], b[256], o1[256], o2[256];
        for (int i = 0; i < 256; ++i) a[i] = b[i] = (float) ((i % 2) ? 1.0 : -1.0);
        L->process (a, b, o1, o2, 256);
        std::memset (a, 0, sizeof (a)); std::memset (b, 0, sizeof (b));
        double tail = 0.0;
        for (int k = 0; k < 400; ++k) { L->process (a, b, o1, o2, 256); }
        for (int i = 0; i < 256; ++i) tail = std::max (tail, (double) std::fabs (o1[i]));
        check (tail < 1e-6, "silence settles to silence (peak)", tail);
        delete L;
    }

    // 10. Meters
    {
        Setup s; s.atk = 0.0;
        Limiter1176* L = make (s);
        const int n = (int) kFs;
        std::vector<float> a (n), ol, orr;
        for (int i = 0; i < n; ++i) a[i] = (float) (dbuToUnit (0.0) * std::sin (kPi2 * 1000.0 * i / kFs));
        run (*L, a, a, ol, orr);
        const double vu = L->outDbu (0), real = unitRmsToDbu (rms (ol, n / 2, n));
        check (std::fabs (vu - real) < 0.5, "VU level reading matches the output (dB diff)", vu - real);
        delete L;
    }

    // 11. CPU: seconds of stereo audio per second
    {
        Setup s; s.ratio = kRatio8; s.mode = kModeStereo;
        Limiter1176* L = make (s, 44100.0);
        const int n = 44100 * 10;
        std::vector<float> a (n), b (n), ol, orr;
        for (int i = 0; i < n; ++i) { a[i] = (float) (0.3 * std::sin (i * 0.05)); b[i] = (float) (0.3 * std::sin (i * 0.031)); }
        const std::clock_t t0 = std::clock();
        run (*L, a, b, ol, orr);
        const double sec = (double) (std::clock() - t0) / CLOCKS_PER_SEC;
        check (sec < 5.0, "CPU: 10 s of stereo at 44.1 kHz (s)", sec);
        delete L;
    }

    // 12. Demo renders: a decaying drum-like burst pattern, raw and through each revision at 20:1 / 4:1 / all-in
    {
        const int n = (int) (kFs * 4.0);
        std::vector<float> l (n), r (n);
        unsigned seed = 7;
        for (int i = 0; i < n; ++i)
        {
            const double t = std::fmod (i / kFs, 0.5);
            const double env = std::exp (-t * 9.0);
            seed = seed * 1664525u + 1013904223u;
            const double noise = ((seed >> 9) / 4194304.0 - 1.0);
            const double kick = std::sin (kPi2 * (55.0 + 120.0 * std::exp (-t * 30.0)) * t) * std::exp (-t * 6.0);
            l[i] = r[i] = (float) (0.25 * (0.7 * kick + 0.3 * noise * env));
        }
        writeWav (dir + "/raw.wav", l, r);
        struct { int rev, ratio; double in; const char* name; } cases[] = {
            { kRevD, kRatio4, 0.62, "revD_4to1.wav" }, { kRevF, kRatio4, 0.62, "revF_4to1.wav" },
            { kRevG, kRatio4, 0.62, "revG_4to1.wav" }, { kRevF, kRatio20, 0.62, "revF_20to1.wav" },
            { kRevD, kRatioAll, 0.68, "revD_all_buttons.wav" } };
        for (int c = 0; c < 5; ++c)
        {
            Setup s; s.rev = cases[c].rev; s.ratio = cases[c].ratio; s.in = cases[c].in; s.out = 0.5; s.atk = 0.7; s.rel = 0.8; s.mode = kModeStereo;
            Limiter1176* L = make (s);
            std::vector<float> ol, orr;
            run (*L, l, r, ol, orr);
            writeWav (dir + "/" + cases[c].name, ol, orr);
            delete L;
        }
    }

    std::printf ("\n%d checks, %d failures\n", checks, failures);
    return failures ? 1 : 0;
}
