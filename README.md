# TB 1176 (2026 MAC)

The **UREI 1176LN Peak Limiter**, Rev D / F / G, for current Macs: **CLAP, VST3 and AU**, universal
(Apple Silicon + Intel), **macOS 11 or later**. For Reaper, FL Studio, Tape16, Logic. Personal,
non-commercial use.

The same plugin as **TB-1176-MOUNTAIN-LION** (the Mac OS X 10.8.5 VST): the same DSP, sample for sample, the
same panel and the same presets (both builds share
`~/Library/Application Support/TB/TB 1176/Presets.txt`). The CLAP is written once and clap-wrapper builds the
VST3 and AU from it. Ad-hoc signed, not notarised: see Install.

Built from the user's Rev D and Rev F drawings (in `Docs/`).

## Front panel (left to right, as on the user's photo)

| Control | What it does |
|---|---|
| **INPUT** | Dial marked inf 48 36 30 24 18 12 6 0 (dB of attenuation). Sets how hard the FET is driven, so it sets the amount of limiting. |
| **OUTPUT** | Same dial. Make-up gain only (the side chain is fed from before it). |
| **ATTACK** | 1 to 7 (7 fastest: 800 us to 20 us). Fully down clicks **OFF**: gain reduction off, the unit as a line amp. |
| **RELEASE** | 1 to 7 (7 fastest: 1.1 s to 50 ms). |
| **RATIO** | 20 / 12 / 8 / 4 latching buttons. **Option-click** (Alt-click) any of them for **all buttons in**. |
| **METER** | GR / +8 / +4 / OFF. The backlit VU shows gain reduction, or the output with 0 VU at +8 or +4 dBu. OFF turns the meter lamps and needle off (not the audio). |

## Plugin strip

- **REVISION D / F / G** (slide switch, lamp lit over the engaged position)
  - **D**: the "T" attenuator into the UTC 0-12 input transformer; class A line amp (2N3053) into the UA-5002
  - **F**: the same input transformer; push-pull class AB line amp (the 1109-style amp) into the 163-12614
  - **G**: the Rev F drawing exactly as drawn: the IC2 balanced op-amp input (no input transformer), class AB line amp
- **MODE MONO / STEREO / DUAL MONO**
  - MONO: both inputs summed into one unit, its output on both sides
  - STEREO: two units with their gate storage tied together, like two 1176s on the J1 stereo interconnect (the louder side drives both)
  - DUAL MONO: two independent units
- **BYPASS**: this plugin only (never the host's bypass, so PatchWork is unaffected). Dry is delayed by the plugin's latency so it lines up. Presets leave it alone.
- **PRESETS**: SAVE, then a slot; type a name (up to 40 characters) and press Return. Click the readout to rename the preset in use.
- Readout: the last control touched, in words.

## How it's modelled

Everything runs at 4x the host rate (latency 40 samples, reported to the host).

1. **Input**: Rev D/F transformer (LF core saturation, wide bandwidth); Rev G op-amp (clips at its rails).
2. **FET gain reduction** (Q1, BF245A / UREI 13-0027): R6 27K into the FET's channel, a voltage divider.
   The channel conductance follows the gate voltage, exponential just above pinch-off and square-law
   further on. That is why the ratios hold steady over the first 15-20 dB of reduction and soften past that. The LN
   circuit's gate feedback (about half the drain signal) cancels most of the FET's 2nd harmonic; the
   remainder is left in.
3. **Preamp** Q2-Q4: gain 1 + R21/R14 (Rev F, 42.7) or 1 + R15/R84 (Rev D, 38.8), from the drawings.
4. **Side chain** from the preamp output: the RATIO tap on R26/R25/R24/R2/R23 (56K/68K/56K/56K/47K), the
   GR control amp, the CR3/CR4 voltage doubler (C19/C20), a threshold per ratio (the R42-R44 bias network),
   ATTACK into the gate storage, RELEASE back to the Q bias. Feedback limiting: the reduced signal is what
   is measured.
5. **OUTPUT**, then the **line amp**: Rev D class A (soft, asymmetric, 2nd-harmonic rich, about +23 dBu
   before clipping) or Rev F/G class AB (a trace of crossover, about +27 dBu before clipping), then the output
   transformer (Rev D's UA-5002 with a touch more low end).

The revisions are level-matched at small signals, so the switch compares character rather than loudness.

### Measured (tests)

- Calibration (0 dBu in, both dials at 12 o'clock, attack OFF): +1.1 dBu out on every revision (the
  calibration procedure's +1 VU)
- 20:1 at the same settings: about 9.4 dB of gain reduction (the procedure's 10 dB)
- Ratios measured near 10 dB of reduction: 4.5 / 8.4 / 12.6 / 20.8
- Driven to +19 dBu out: Rev D 2.9 % THD (mostly 2nd harmonic), Rev F/G 0.6 %
- Response (attack OFF): Rev F/G within 0.7 dB from 20 Hz to 20 kHz; Rev D about +0.6 dB at 40 Hz
- CPU: about 3.5 % of one core for stereo at 44.1 kHz on the test machine

## Estimates (named constants in `Source/DSP/Limiter1176.cpp`, to tune by ear)

| Constant | Value | Notes |
|---|---|---|
| `kBeta`, `kVp`, `kNVt` | 2.8 mA/V², -1.2 V, 0.04 V | BF245A |
| `kRestLossDb` | 1 dB | Q bias: the FET just conducting (calibration procedure) |
| `kLambda` | 0.47 | LN gate feedback (0.5 cancels the FET's 2nd harmonic fully) |
| `kKg`, `kKgr` | 0.10, 6.1 | storage-to-gate scaling, GR amp gain: these set where limiting starts |
| `kVth[]` | 1.15 / 3.82 / 6.8 / 12.7 | threshold per ratio, set so the slopes are 4 / 8 / 12 / 20 |
| all buttons in | tap x2, `kAllLambda` 0.38, `kAllOverU` 0.9, `kAllAttack` 0.6 | the shorted bias network: more reduction, more distortion, quicker attack |
| `kInStepUp` | 1.6 | input transformer step-up (and Rev G's level match) |
| line amps | D: +13 / -10 V ceilings, `kH2D` 0.0006; F: 19 V, crossover 0.03 | |
| output transformers | D: +1 dB shelf below 70 Hz; saturation amounts 0.03 / 0.02 | |
| attack / release ranges | 20-800 us, 50 ms-1.1 s | UREI specification |
| `kVoltsPerUnit` | 8.72 V | 0 dBFS sine = +18 dBu |

## Install

Download: GitHub -> **Actions** -> the newest green run -> **Artifacts** -> `TB-1176-mac`.

```
TB 1176 - CLAP, VST3 and AU for macOS 11 or later
(Apple Silicon and Intel)

1. Copy each plugin into ONE of the two Library plug-in folders on your Mac
   (in Finder: Go menu > Go to Folder..., then paste the path):

   Main Library (for every user on the Mac; Finder asks for your password):
     TB 1176.vst3       ->  /Library/Audio/Plug-Ins/VST3/
     TB 1176.component  ->  /Library/Audio/Plug-Ins/Components/
     TB 1176.clap       ->  /Library/Audio/Plug-Ins/CLAP/

   or your own user Library (the path starts with ~):
     TB 1176.vst3       ->  ~/Library/Audio/Plug-Ins/VST3/
     TB 1176.component  ->  ~/Library/Audio/Plug-Ins/Components/
     TB 1176.clap       ->  ~/Library/Audio/Plug-Ins/CLAP/

   Put them wherever your other plugins already are. Create a folder if it
   does not exist. You only need the formats your DAW uses: Reaper and
   FL Studio load VST3 (Reaper also loads CLAP and AU), Logic and GarageBand
   load AU.

2. These plugins are not notarised by Apple, so macOS quarantines them after
   download and will not let a DAW load them. Quit your DAW, open Terminal,
   and paste these lines one at a time, pressing Return after each.

   If you used the main Library (/Library):

     cd /Library/Audio/Plug-Ins
     ls */ | grep -i 1176
     sudo xattr -cr */"TB 1176".*
     sudo codesign --force --deep --sign - */"TB 1176".*
     killall -9 AudioComponentRegistrar

   If you used your user Library (~/Library), the same without sudo:

     cd ~/Library/Audio/Plug-Ins
     ls */ | grep -i 1176
     xattr -cr */"TB 1176".*
     codesign --force --deep --sign - */"TB 1176".*
     killall -9 AudioComponentRegistrar

   The "ls" line should list the plugin files; if it lists nothing, they are
   in the other folder. "sudo" asks for your Mac login password (nothing
   shows as you type). The lines remove macOS's download tags, re-sign the
   plugins on your Mac, and make macOS look at the AU again.

3. Open your DAW and rescan. In Reaper: Settings > Plug-ins > VST and CLAP,
   "Clear cache/re-scan". The plugin appears as "TB 1176" by TB.

Presets (with their names) are kept in
  ~/Library/Application Support/TB/TB 1176/Presets.txt
and are shared by all three formats.
```

## Build and tests

`cmake -B build && cmake --build build` builds the CLAP and the tests (on Linux too: `build/preset_test`,
`build/limiter_test renders`, `build/clap_host_test "build/plugins/TB 1176.clap"`). On the Mac it also builds the
VST3 and AU. CI builds universal binaries on GitHub's Macs, checks both architectures and macOS 11 as the minimum,
runs the CLAP host test, drives the panel offscreen (screenshots in the `gui-preview` branch), and runs auval,
clap-validator and pluginval.

The panel is an original drawing laid out like the user's photo; the TB electronic logo replaces the
maker's logo. No manufacturer artwork or photos are in this repository.
