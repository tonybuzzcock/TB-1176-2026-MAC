// Params.h
// Parameter table shared by the VST wrapper, the editor and the preset store.
//
// Front-panel controls first, in the 1176LN's left-to-right order (INPUT, OUTPUT,
// ATTACK, RELEASE, the RATIO buttons as one five-way choice including all buttons
// in, the METER buttons), then the plugin strip (REVISION D / F / G, MODE MONO /
// STEREO / DUAL MONO), then BYPASS (this plugin only, not the host's bypass;
// presets leave it alone). New parameters go on the end, so saved sessions and
// presets keep working.

#ifndef TB1176_PARAMS_H
#define TB1176_PARAMS_H

namespace tb1176
{

enum Param
{
    kInput = 0, kOutput, kAttack, kRelease, kRatioSel, kMeterSel,
    kRevision, kModeSel,
    kBypass,
    kNumParams
};

enum Kind { kDial, kAttackKnob, kReleaseKnob, kRatioKind, kMeterKind, kRevKind, kModeKind, kBypassSw };

const char* const kParamNames[kNumParams] = {
    "Input", "Output", "Attack", "Release", "Ratio", "Meter", "Revision", "Mode", "Bypass"
};

const int kParamKind[kNumParams] = {
    kDial, kDial, kAttackKnob, kReleaseKnob, kRatioKind, kMeterKind, kRevKind, kModeKind, kBypassSw
};

const float kDefaults[kNumParams] = {
    0.5f,           // INPUT at 24 (12 o'clock)
    0.5f,           // OUTPUT at 24
    0.36f,          // ATTACK 3
    0.6667f,        // RELEASE 5
    0.0f,           // RATIO 4:1
    0.0f,           // METER GR
    0.5f,           // REV F
    0.5f,           // STEREO
    0.0f            // BYPASS off
};

// Stepped choices stored as 0..1
enum MeterMode { kMeterGR = 0, kMeterPlus8, kMeterPlus4, kMeterOff, kNumMeterModes };

inline int stepIndex (float v, int count)
{
    const int r = (int) (v * (float) (count - 1) + 0.5f);
    return r < 0 ? 0 : (r > count - 1 ? count - 1 : r);
}
inline float stepValue (int i, int count) { return (float) i / (float) (count - 1); }

const int kRatioCount = 5, kMeterCount = 4, kRevCount = 3, kModeCount = 3;

inline bool isOn (float v) { return v >= 0.5f; }

} // namespace tb1176

#endif
