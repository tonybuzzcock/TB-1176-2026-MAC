// PanelView.mm
// The custom panel for TB 1176: an original drawing laid out like the user's
// photo of a blackface 1176LN: the black 2U face with rack-ear slots, the big
// INPUT and OUTPUT dials (inf 48 36 30 24 18 12 6 0), the small ATTACK (with its
// OFF click) and RELEASE knobs, the RATIO button column (20 / 12 / 8 / 4), the
// backlit VU meter, the METER button column (GR / +8 / +4 / OFF). No maker's logo
// or model badge: the user's TB electronic logo sits above the meter and the
// plugin's name under it. Every push button lights up when it is in.
//
// The plugin strip below the face: REVISION (D / F / G) and MODE (MONO / STEREO /
// DUAL MONO) slide switches with a lamp lit over the engaged position, BYPASS
// (this plugin only, never the host), PRESETS (SAVE and eight named slots) and
// the lime-green readout.
//
// RATIO: click a button to latch it in (the others come out). Option-click (or
// Alt-click) any of them for ALL BUTTONS IN, as on the real unit.
//
// Cocoa, manual retain/release, and only APIs that exist in Mac OS X 10.8.5.
// Everything is drawn in code; no image files.

#import <Cocoa/Cocoa.h>

#include "Editor.h"
#include "Params.h"
#include "Presets.h"
#include "TBLogo.h"
#include "../DSP/Limiter1176.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>

using namespace tb1176;

namespace
{

enum CtlType { kCtlDial, kCtlAttack, kCtlRelease, kCtlRatioButton, kCtlMeterButton, kCtlSlide, kCtlBypass };

struct Ctl
{
    int param;
    int type;
    CGFloat cx, cy, r;     // r: knob radius; slide switches: half width
    int which;             // buttons: position (ratio 0 = 4:1 .. 3 = 20:1; meter 0 = GR .. 3 = OFF)
    const char* label;     // readout name
};

// Geometry: the photo (709 x 138) scaled to 1240 wide; the strip below
const CGFloat kFaceH = 242.0;
const CGFloat kDialR = 36.0, kSmallR = 19.0;
const CGFloat kBtnHalfW = 17.0, kBtnHalfH = 12.0;
const CGFloat kRatioX = 784.0, kMeterX = 1119.0;
const CGFloat kBtnY[4] = { 66.0, 106.0, 146.0, 186.0 };     // top to bottom

// Ratio buttons top to bottom: 20, 12, 8, 4 ; meter: GR, +8, +4, OFF
const Ctl kCtls[] = {
    { kInput,    kCtlDial,     201, 128, kDialR,  0, "INPUT" },
    { kOutput,   kCtlDial,     399, 128, kDialR,  0, "OUTPUT" },
    { kAttack,   kCtlAttack,   616,  74, kSmallR, 0, "ATTACK" },
    { kRelease,  kCtlRelease,  616, 176, kSmallR, 0, "RELEASE" },
    { kRatioSel, kCtlRatioButton, kRatioX, kBtnY[0], kBtnHalfW, 3, "RATIO" },
    { kRatioSel, kCtlRatioButton, kRatioX, kBtnY[1], kBtnHalfW, 2, "RATIO" },
    { kRatioSel, kCtlRatioButton, kRatioX, kBtnY[2], kBtnHalfW, 1, "RATIO" },
    { kRatioSel, kCtlRatioButton, kRatioX, kBtnY[3], kBtnHalfW, 0, "RATIO" },
    { kMeterSel, kCtlMeterButton, kMeterX, kBtnY[0], kBtnHalfW, 0, "METER" },
    { kMeterSel, kCtlMeterButton, kMeterX, kBtnY[1], kBtnHalfW, 1, "METER" },
    { kMeterSel, kCtlMeterButton, kMeterX, kBtnY[2], kBtnHalfW, 2, "METER" },
    { kMeterSel, kCtlMeterButton, kMeterX, kBtnY[3], kBtnHalfW, 3, "METER" },
    // Plugin strip
    { kRevision, kCtlSlide,    108, 304, 52.0, 0, "REVISION" },
    { kModeSel,  kCtlSlide,    300, 304, 66.0, 0, "MODE" },
    { kBypass,   kCtlBypass,   427, 302, 22.0, 0, "BYPASS" },
};
const int kNumCtls = (int) (sizeof (kCtls) / sizeof (kCtls[0]));

const NSRect kMeterRect = { { 846.0, 52.0 }, { 202.0, 132.0 } };
const NSRect kLogoBox   = { { 900.0, 8.0 }, { 94.0, 38.0 } };

// Strip: preset section, then the readout
const CGFloat kStripLabelY = 258.0;
const NSRect kSaveRect = { { 482.0, 284.0 }, { 58.0, 38.0 } };
const CGFloat kSlotX0 = 550.0, kSlotPitch = 41.0, kSlotW = 35.0, kSlotY = 284.0, kSlotH = 38.0;
const NSRect kReadoutRect = { { 892.0, 284.0 }, { 326.0, 38.0 } };

inline NSRect slotRect (int k) { return NSMakeRect (kSlotX0 + k * kSlotPitch, kSlotY, kSlotW, kSlotH); }

// Pointer angles (radians, 0 = up, clockwise positive)
inline CGFloat dialAngle (CGFloat v) { return (CGFloat) ((-150.0 + 300.0 * v) * M_PI / 180.0); }
inline CGFloat attackAngle (CGFloat v)
{
    if (Limiter1176::attackOff (v)) return (CGFloat) (-155.0 * M_PI / 180.0);
    return (CGFloat) ((-110.0 + 220.0 * (v - Limiter1176::kAttackOffEnd) / (1.0 - Limiter1176::kAttackOffEnd)) * M_PI / 180.0);
}
inline CGFloat releaseAngle (CGFloat v) { return (CGFloat) ((-110.0 + 220.0 * v) * M_PI / 180.0); }

inline NSPoint polar (CGFloat cx, CGFloat cy, CGFloat r, CGFloat a)
{
    return NSMakePoint (cx + r * std::sin (a), cy - r * std::cos (a));
}

NSColor* rgb (int r, int g, int b) { return [NSColor colorWithCalibratedRed: r / 255.0 green: g / 255.0 blue: b / 255.0 alpha: 1.0]; }
NSColor* ink()   { return rgb (236, 236, 232); }       // white lettering on the black face
NSColor* stripInk() { return rgb (20, 20, 22); }       // black lettering on the silver strip

NSFont* boldFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica-Bold" size: size];
    return f ? f : [NSFont boldSystemFontOfSize: size];
}
NSFont* plainFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica" size: size];
    return f ? f : [NSFont systemFontOfSize: size];
}
NSFont* lightFont (CGFloat size)
{
    NSFont* f = [NSFont fontWithName: @"Helvetica-Light" size: size];
    return f ? f : plainFont (size);
}

NSDictionary* textAttrs (NSFont* font, NSColor* color, CGFloat kern)
{
    return [NSDictionary dictionaryWithObjectsAndKeys:
              font, NSFontAttributeName, color, NSForegroundColorAttributeName,
              [NSNumber numberWithDouble: kern], NSKernAttributeName, nil];
}

NSSize textSize (const char* s, NSFont* font, CGFloat kern = 0.0)
{
    return [[NSString stringWithUTF8String: s] sizeWithAttributes: textAttrs (font, ink(), kern)];
}

void drawText (const char* s, NSFont* font, NSColor* color, CGFloat cx, CGFloat cy, CGFloat kern = 0.0)
{
    NSString* str = [NSString stringWithUTF8String: s];
    NSDictionary* attrs = textAttrs (font, color, kern);
    const NSSize sz = [str sizeWithAttributes: attrs];
    [str drawAtPoint: NSMakePoint (cx - (sz.width - kern) * 0.5, cy - sz.height * 0.5) withAttributes: attrs];
}

void line (CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat w)
{
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint: NSMakePoint (x0, y0)];
    [p lineToPoint: NSMakePoint (x1, y1)];
    [p setLineWidth: w];
    [p setLineCapStyle: NSRoundLineCapStyle];
    [p stroke];
}

void dot (NSPoint c, CGFloat r)
{
    [[NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - r, c.y - r, 2 * r, 2 * r)] fill];
}

// The VU scale: needle angle for a reading in VU (-20 .. +3), degrees from vertical
CGFloat vuAngleDeg (double vu)
{
    // the classic VU spacing: 0 VU at +23 degrees, -20 at -45, +3 at +45 (rough voltage law)
    if (vu < -22.0) vu = -22.0;
    if (vu > 4.0) vu = 4.0;
    const double v = std::pow (10.0, vu / 20.0);           // 0 VU = 1.0
    const double vmin = std::pow (10.0, -20.0 / 20.0), vmax = std::pow (10.0, 3.0 / 20.0);
    return (CGFloat) (-45.0 + 90.0 * (v - vmin) / (vmax - vmin));
}

} // namespace

//==============================================================================
@interface TB11762026PanelView : NSView <NSTextFieldDelegate>
{
    EditorHost* host;
    float shown[kNumParams];
    float meter[kNumMeters];
    double needle;          // VU needle position, VU
    NSTimer* timer;
    int dragCtl;
    CGFloat dragStartY, dragStartValue;
    int readoutParam;
    bool saveMode;
    int activePreset;
    bool presetUsed[kNumPresetSlots];
    char status[96];
    NSImage* backdrop;      // face, strip and fixed lettering, made once
    NSTextField* nameField; // naming a preset, over the readout
    NSTextField* retiredField;
    int namingSlot;
}
- (id) initWithFrame: (NSRect) frame host: (EditorHost*) h;
- (void) shutdown;
@end

@implementation TB11762026PanelView

- (id) initWithFrame: (NSRect) frame host: (EditorHost*) h
{
    self = [super initWithFrame: frame];
    if (self)
    {
        host = h;
        for (int i = 0; i < kNumParams; ++i) shown[i] = host->getParam (i);
        for (int i = 0; i < kNumMeters; ++i) meter[i] = host->getMeter (i);
        needle = -20.0;
        dragCtl = -1;
        readoutParam = -1;
        saveMode = false;
        activePreset = -1;
        status[0] = 0;
        backdrop = nil;
        nameField = nil;
        retiredField = nil;
        namingSlot = -1;
        host->refreshPresets();
        for (int k = 0; k < kNumPresetSlots; ++k) presetUsed[k] = host->presetExists (k);
        timer = [[NSTimer timerWithTimeInterval: 1.0 / 20.0 target: self selector: @selector (tick:)
                                       userInfo: nil repeats: YES] retain];
        [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSDefaultRunLoopMode];
        [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    }
    return self;
}

- (void) shutdown
{
    [NSObject cancelPreviousPerformRequestsWithTarget: self];
    namingSlot = -1;
    [self dropRetired];
    if (nameField)
    {
        [nameField setDelegate: nil];
        [nameField setTarget: nil];
        [nameField removeFromSuperview];
        [nameField release];
        nameField = nil;
    }
    if (timer) { [timer invalidate]; [timer release]; timer = nil; }
    if (backdrop) { [backdrop release]; backdrop = nil; }
    host = 0;
}

- (void) dealloc
{
    [self shutdown];
    [super dealloc];
}

- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }
- (BOOL) acceptsFirstMouse: (NSEvent*) e { (void) e; return YES; }

// What the needle should read now, in VU
- (double) meterTarget
{
    const int m = stepIndex (shown[kMeterSel], kMeterCount);
    if (m == kMeterGR)    return -meter[kMeterGrDb];
    if (m == kMeterPlus8) return meter[kMeterOutDbu] - 8.0;
    if (m == kMeterPlus4) return meter[kMeterOutDbu] - 4.0;
    return -22.0;                                           // OFF: needle at rest, lamp out
}

// Host-side changes (automation, presets) redraw the panel; the needle moves with VU ballistics.
- (void) tick: (NSTimer*) t
{
    (void) t;
    if (! host) return;
    bool changed = false;
    for (int i = 0; i < kNumParams; ++i)
    {
        const float v = host->getParam (i);
        if (v != shown[i]) { shown[i] = v; changed = true; }
    }
    for (int i = 0; i < kNumMeters; ++i) meter[i] = host->getMeter (i);
    const double target = [self meterTarget];
    const double old = needle;
    needle += (target - needle) * 0.42;                     // ~300 ms to 99 % at 20 Hz
    if (changed) [self setNeedsDisplay: YES];
    else if (std::fabs (needle - old) > 0.01) [self setNeedsDisplayInRect: NSInsetRect (kMeterRect, -4.0, -4.0)];
}

//------------------------------------------------------------------------------
// Drawing

- (void) drawScrewAt: (NSPoint) c radius: (CGFloat) r
{
    NSBezierPath* head = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - r, c.y - r, 2 * r, 2 * r)];
    NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (200, 200, 196) endingColor: rgb (90, 90, 88)] autorelease];
    [g drawInBezierPath: head relativeCenterPosition: NSMakePoint (-0.35, 0.4)];
    [rgb (20, 20, 20) set];
    [head setLineWidth: 0.8];
    [head stroke];
    const CGFloat k = r * 0.6;
    [rgb (40, 40, 40) set];
    line (c.x - k, c.y, c.x + k, c.y, r * 0.25);
    line (c.x, c.y - k, c.x, c.y + k, r * 0.25);
}

// The rack-ear slot (an oblong hole through to the rack rail)
- (void) drawSlotAt: (NSPoint) c
{
    NSBezierPath* s = [NSBezierPath bezierPathWithRoundedRect: NSMakeRect (c.x - 10.0, c.y - 6.0, 20.0, 12.0) xRadius: 6.0 yRadius: 6.0];
    NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (4, 4, 4) endingColor: rgb (34, 34, 34)] autorelease];
    [g drawInBezierPath: s angle: 90.0];
    [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.18] set];
    [s setLineWidth: 0.8];
    [s stroke];
}

// Dial scale: a dot at every marking, the number outside it
- (void) drawDialScaleAt: (NSPoint) c
{
    static const char* const marks[9] = { "\xE2\x88\x9E", "48", "36", "30", "24", "18", "12", "6", "0" };
    [ink() set];
    for (int k = 0; k < 9; ++k)
    {
        const CGFloat a = dialAngle (k / 8.0);
        dot (polar (c.x, c.y, kDialR + 8.0, a), 2.0);
        if (k < 8)
            dot (polar (c.x, c.y, kDialR + 8.0, dialAngle ((k + 0.5) / 8.0)), 1.0);
        const NSPoint p = polar (c.x, c.y, kDialR + 22.0, a);
        drawText (marks[k], k == 0 ? boldFont (17.0) : boldFont (13.0), ink(), p.x, p.y);
    }
}

- (void) drawSmallScaleAt: (NSPoint) c attack: (bool) atk
{
    [ink() set];
    for (int k = 1; k <= 7; ++k)
    {
        const CGFloat a = (CGFloat) ((-110.0 + 220.0 * (k - 1) / 6.0) * M_PI / 180.0);
        if (k % 2 == 1)
        {
            char s[4]; std::snprintf (s, sizeof (s), "%d", k);
            const NSPoint p = polar (c.x, c.y, kSmallR + 13.0, a);
            drawText (s, boldFont (12.0), ink(), p.x, p.y);
        }
        else
            dot (polar (c.x, c.y, kSmallR + 7.0, a), 1.4);
    }
    if (atk)
    {
        const NSPoint p = polar (c.x, c.y, kSmallR + 14.0, (CGFloat) (-155.0 * M_PI / 180.0));
        drawText ("OFF", boldFont (10.0), ink(), p.x - 4.0, p.y + 3.0, 0.3);
    }
}

// Face, strip and everything printed on them, drawn once
- (NSImage*) backdropImage
{
    if (backdrop) return backdrop;
    const CGFloat w = [self bounds].size.width;
    const CGFloat h = [self bounds].size.height;
    backdrop = [[NSImage alloc] initWithSize: NSMakeSize (w, h)];
    [backdrop lockFocusFlipped: YES];

    // The black anodised face: fine horizontal brushing, a soft sheen
    const NSRect face = NSMakeRect (0, 0, w, kFaceH);
    NSGradient* fg = [[[NSGradient alloc] initWithColorsAndLocations:
                         rgb (36, 36, 38), 0.0, rgb (22, 22, 24), 0.45, rgb (14, 14, 15), 1.0, nil] autorelease];
    [fg drawInRect: face angle: 90.0];
    unsigned seed = 1176u;
    for (int k = 0; k < 900; ++k)
    {
        seed = seed * 1664525u + 1013904223u; const CGFloat y = (seed >> 8) / 16777216.0 * kFaceH;
        seed = seed * 1664525u + 1013904223u; const CGFloat x = (seed >> 8) / 16777216.0 * w;
        seed = seed * 1664525u + 1013904223u; const double q = (seed >> 8) / 16777216.0;
        [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.015 + 0.03 * q] set];
        NSRectFillUsingOperation (NSMakeRect (x, y, 40.0 + 200.0 * q, 0.7), NSCompositeSourceOver);
    }
    [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.10] set];
    NSRectFillUsingOperation (NSMakeRect (0, 0, w, 1.0), NSCompositeSourceOver);
    [[NSColor colorWithCalibratedWhite: 0.0 alpha: 0.8] set];
    NSRectFillUsingOperation (NSMakeRect (0, kFaceH - 1.0, w, 1.0), NSCompositeSourceOver);

    // Rack-ear slots
    [self drawSlotAt: NSMakePoint (31, 52)];
    [self drawSlotAt: NSMakePoint (31, 190)];
    [self drawSlotAt: NSMakePoint (w - 31, 52)];
    [self drawSlotAt: NSMakePoint (w - 31, 190)];

    NSColor* white = ink();

    // INPUT / OUTPUT dials
    [self drawDialScaleAt: NSMakePoint (201, 128)];
    [self drawDialScaleAt: NSMakePoint (399, 128)];
    drawText ("INPUT", boldFont (13.0), white, 201, 222, 1.0);
    drawText ("OUTPUT", boldFont (13.0), white, 399, 222, 1.0);
    // the little lamp hole between them (as on the photo)
    [rgb (6, 6, 6) set];
    dot (NSMakePoint (300, 176), 3.0);

    // ATTACK / RELEASE
    [self drawSmallScaleAt: NSMakePoint (616, 74) attack: true];
    [self drawSmallScaleAt: NSMakePoint (616, 176) attack: false];
    drawText ("ATTACK", boldFont (11.5), white, 616, 22, 0.8);
    drawText ("RELEASE", boldFont (11.5), white, 616, 224, 0.8);

    // RATIO column: the recessed strip, legends left of the buttons
    {
        const NSRect well = NSMakeRect (kRatioX - kBtnHalfW - 6.0, kBtnY[0] - kBtnHalfH - 8.0, 2 * kBtnHalfW + 12.0, kBtnY[3] - kBtnY[0] + 2 * kBtnHalfH + 16.0);
        [rgb (4, 4, 5) set];
        NSRectFill (well);
        [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.12] set];
        NSFrameRectWithWidth (well, 1.0);
        drawText ("RATIO", boldFont (11.5), white, kRatioX, 22, 0.8);
        const char* const legends[4] = { "20", "12", "8", "4" };
        for (int k = 0; k < 4; ++k) drawText (legends[k], boldFont (13.0), white, kRatioX - 42.0, kBtnY[k]);
    }
    // METER column: legends right of the buttons
    {
        const NSRect well = NSMakeRect (kMeterX - kBtnHalfW - 6.0, kBtnY[0] - kBtnHalfH - 8.0, 2 * kBtnHalfW + 12.0, kBtnY[3] - kBtnY[0] + 2 * kBtnHalfH + 16.0);
        [rgb (4, 4, 5) set];
        NSRectFill (well);
        [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.12] set];
        NSFrameRectWithWidth (well, 1.0);
        drawText ("METER", boldFont (11.5), white, kMeterX, 22, 0.8);
        const char* const legends[4] = { "GR", "+8", "+4", "OFF" };
        for (int k = 0; k < 4; ++k) drawText (legends[k], boldFont (12.0), white, kMeterX + 44.0, kBtnY[k]);
    }

    // The meter's bezel
    {
        const NSRect bz = NSInsetRect (kMeterRect, -7.0, -7.0);
        NSGradient* bg = [[[NSGradient alloc] initWithStartingColor: rgb (58, 58, 60) endingColor: rgb (10, 10, 10)] autorelease];
        [bg drawInRect: bz angle: 90.0];
        [rgb (0, 0, 0) set];
        NSFrameRectWithWidth (bz, 1.0);
    }

    // The TB electronic logo where the maker's logo is, the plugin's name under the meter
    tblogo::drawTBLogo (kLogoBox, ink());      // "electronic" in white on the black face (as on TB 117)
    drawText ("TB 1176   PEAK LIMITER", lightFont (16.0), white, NSMidX (kMeterRect), 207, 1.5);

    // Face screws
    [self drawScrewAt: NSMakePoint (70, 20) radius: 5.0];
    [self drawScrewAt: NSMakePoint (70, 222) radius: 5.0];
    [self drawScrewAt: NSMakePoint (w - 70, 20) radius: 5.0];
    [self drawScrewAt: NSMakePoint (w - 70, 222) radius: 5.0];

    // ---- Plugin strip: brushed silver, black lettering
    const NSRect strip = NSMakeRect (0, kFaceH, w, h - kFaceH);
    NSGradient* sg = [[[NSGradient alloc] initWithColorsAndLocations:
                         rgb (214, 215, 217), 0.0, rgb (188, 190, 193), 0.6, rgb (164, 166, 170), 1.0, nil] autorelease];
    [sg drawInRect: strip angle: 90.0];
    for (int k = 0; k < 500; ++k)
    {
        seed = seed * 1664525u + 1013904223u; const CGFloat y = kFaceH + (seed >> 8) / 16777216.0 * (h - kFaceH);
        seed = seed * 1664525u + 1013904223u; const CGFloat x = (seed >> 8) / 16777216.0 * w;
        seed = seed * 1664525u + 1013904223u; const double q = (seed >> 8) / 16777216.0;
        [[NSColor colorWithCalibratedWhite: q < 0.5 ? 1.0 : 0.0 alpha: 0.05] set];
        NSRectFillUsingOperation (NSMakeRect (x, y, 30.0 + 160.0 * q, 0.7), NSCompositeSourceOver);
    }
    [rgb (40, 40, 42) set];
    NSFrameRectWithWidth (strip, 1.0);

    NSColor* dark = stripInk();
    // Slide switch legends
    for (int i = 0; i < kNumCtls; ++i)
    {
        const Ctl& c = kCtls[i];
        if (c.type != kCtlSlide) continue;
        drawText (c.label, boldFont (12.0), dark, c.cx, kStripLabelY, 0.8);
        const bool rev = c.param == kRevision;
        const char* const names[3] = { rev ? "D" : "MONO", rev ? "F" : "STEREO", rev ? "G" : "DUAL" };
        for (int k = 0; k < 3; ++k)
            drawText (names[k], boldFont (rev ? 12.0 : 9.5), dark, c.cx - c.r + c.r * k, 330.0, 0.3);
    }
    drawText ("BYPASS", boldFont (12.0), dark, 427, kStripLabelY, 0.8);
    drawText ("PRESETS", boldFont (12.0), dark, (NSMinX (kSaveRect) + NSMaxX (slotRect (kNumPresetSlots - 1))) * 0.5, kStripLabelY, 0.8);

    [backdrop unlockFocus];
    return backdrop;
}

- (void) drawBackground
{
    const NSRect b = [self bounds];
    [[self backdropImage] drawInRect: b fromRect: NSZeroRect
                           operation: NSCompositeSourceOver fraction: 1.0 respectFlipped: YES hints: nil];
}

// Big black dial: knurled black skirt, glossy black cap, white pointer line.
// Small knobs: chrome cap over a black skirt, black pointer line.
- (void) drawKnobAt: (NSPoint) c radius: (CGFloat) r angle: (CGFloat) a chrome: (bool) chrome
{
    NSBezierPath* skirt = [NSBezierPath bezierPath];
    const int ridges = chrome ? 24 : 40;
    for (int k = 0; k <= ridges * 4; ++k)
    {
        const CGFloat t = (CGFloat) (2.0 * M_PI * k / (ridges * 4));
        const CGFloat rr = r * (1.0 - 0.04 * (0.5 - 0.5 * std::cos (ridges * t)));
        const NSPoint p = polar (c.x, c.y, rr, t + a);
        if (k == 0) [skirt moveToPoint: p]; else [skirt lineToPoint: p];
    }
    [skirt closePath];
    [NSGraphicsContext saveGraphicsState];
    NSShadow* sh = [[[NSShadow alloc] init] autorelease];
    [sh setShadowOffset: NSMakeSize (2.0, -4.0)];
    [sh setShadowBlurRadius: 6.0];
    [sh setShadowColor: [NSColor colorWithCalibratedWhite: 0.0 alpha: 0.9]];
    [sh set];
    [rgb (10, 10, 10) set];
    [skirt fill];
    [NSGraphicsContext restoreGraphicsState];
    NSGradient* sk = [[[NSGradient alloc] initWithColorsAndLocations:
                         rgb (96, 96, 98), 0.0, rgb (40, 40, 42), 0.45, rgb (8, 8, 8), 1.0, nil] autorelease];
    [sk drawInBezierPath: skirt relativeCenterPosition: NSMakePoint (-0.4, 0.5)];
    for (int k = 0; k < ridges; ++k)
    {
        const CGFloat t = (CGFloat) (2.0 * M_PI * k / ridges) + a;
        // ridges catch the light from the top left
        const double lit = 0.5 + 0.5 * std::cos (t + M_PI * 0.25);
        [[NSColor colorWithCalibratedWhite: 0.26 + 0.2 * lit alpha: 0.7] set];
        line (polar (c.x, c.y, r * 0.82, t).x, polar (c.x, c.y, r * 0.82, t).y,
              polar (c.x, c.y, r * 0.97, t).x, polar (c.x, c.y, r * 0.97, t).y, 0.8);
    }

    const CGFloat rc = r * 0.74;
    NSBezierPath* cap = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - rc, c.y - rc, 2 * rc, 2 * rc)];
    NSGradient* cg = chrome
        ? [[[NSGradient alloc] initWithColorsAndLocations: rgb (252, 252, 252), 0.0, rgb (196, 198, 202), 0.35,
                                                           rgb (120, 122, 126), 0.8, rgb (70, 72, 76), 1.0, nil] autorelease]
        : [[[NSGradient alloc] initWithColorsAndLocations: rgb (120, 120, 122), 0.0, rgb (44, 44, 46), 0.3,
                                                           rgb (14, 14, 14), 0.75, rgb (4, 4, 4), 1.0, nil] autorelease];
    [cg drawInBezierPath: cap relativeCenterPosition: NSMakePoint (-0.35, 0.45)];
    // turned rings on the cap
    [[NSColor colorWithCalibratedWhite: chrome ? 0.0 : 1.0 alpha: 0.10] set];
    for (int k = 1; k <= 3; ++k)
    {
        const CGFloat ri = rc * (0.3 + 0.2 * k);
        NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (c.x - ri, c.y - ri, 2 * ri, 2 * ri)];
        [ring setLineWidth: 0.6];
        [ring stroke];
    }
    [[NSColor colorWithCalibratedWhite: 0.0 alpha: 0.7] set];
    [cap setLineWidth: 0.8];
    [cap stroke];

    // pointer
    [(chrome ? rgb (12, 12, 12) : rgb (248, 248, 244)) set];
    line (polar (c.x, c.y, rc * 0.25, a).x, polar (c.x, c.y, rc * 0.25, a).y,
          polar (c.x, c.y, r * 0.95, a).x, polar (c.x, c.y, r * 0.95, a).y, chrome ? 2.2 : 3.0);
}

// Square latching push button in the column's black well: glows white when in, black when out
- (void) drawPushAt: (NSPoint) c in: (bool) in
{
    const CGFloat sink = in ? 2.0 : 0.0;
    const NSRect cap = NSMakeRect (c.x - kBtnHalfW, c.y - kBtnHalfH + sink, 2 * kBtnHalfW, 2 * kBtnHalfH - sink);
    NSBezierPath* cp = [NSBezierPath bezierPathWithRoundedRect: cap xRadius: 2.0 yRadius: 2.0];
    if (in)
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* glow = [[[NSShadow alloc] init] autorelease];
        [glow setShadowOffset: NSMakeSize (0.0, 0.0)];
        [glow setShadowBlurRadius: 9.0];
        [glow setShadowColor: [NSColor colorWithCalibratedWhite: 1.0 alpha: 0.9]];
        [glow set];
        [rgb (240, 240, 236) set];
        [cp fill];
        [cp fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithColorsAndLocations:
                            rgb (255, 255, 255), 0.0, rgb (240, 240, 236), 0.5, rgb (196, 199, 204), 1.0, nil] autorelease];
        [g drawInBezierPath: cp relativeCenterPosition: NSMakePoint (0.0, 0.0)];
    }
    else
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* sh = [[[NSShadow alloc] init] autorelease];
        [sh setShadowOffset: NSMakeSize (1.0, -2.0)];
        [sh setShadowBlurRadius: 2.5];
        [sh setShadowColor: [NSColor colorWithCalibratedWhite: 0.0 alpha: 0.9]];
        [sh set];
        [rgb (26, 26, 28) set];
        [cp fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (60, 60, 64) endingColor: rgb (16, 16, 18)] autorelease];
        [g drawInBezierPath: cp angle: -90.0];
        [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.16] set];
        NSRectFillUsingOperation (NSMakeRect (NSMinX (cap) + 2.0, NSMinY (cap) + 1.5, cap.size.width - 4.0, 1.0), NSCompositeSourceOver);
    }
    [[NSColor colorWithCalibratedWhite: 0.0 alpha: 0.8] set];
    [cp setLineWidth: 0.8];
    [cp stroke];
}

// Red push key (BYPASS, SAVE): 0 dull, 1 unlit, 2 lit
- (void) drawRedKey: (NSRect) r state: (int) state
{
    NSBezierPath* bp = [NSBezierPath bezierPathWithRoundedRect: r xRadius: 2.0 yRadius: 2.0];
    if (state == 2)
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* glow = [[[NSShadow alloc] init] autorelease];
        [glow setShadowOffset: NSMakeSize (0.0, 0.0)];
        [glow setShadowBlurRadius: 9.0];
        [glow setShadowColor: [NSColor colorWithCalibratedRed: 1.0 green: 0.1 blue: 0.05 alpha: 1.0]];
        [glow set];
        [rgb (255, 40, 24) set];
        [bp fill];
        [bp fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithColorsAndLocations:
                            rgb (255, 150, 128), 0.0, rgb (240, 60, 40), 0.5, rgb (232, 34, 22), 1.0, nil] autorelease];
        [g drawInBezierPath: bp relativeCenterPosition: NSMakePoint (0.0, 0.0)];
    }
    else
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* sh = [[[NSShadow alloc] init] autorelease];
        [sh setShadowOffset: NSMakeSize (1.0, -2.0)];
        [sh setShadowBlurRadius: 2.5];
        [sh setShadowColor: [NSColor colorWithCalibratedWhite: 0.0 alpha: 0.6]];
        [sh set];
        [rgb (110, 18, 14) set];
        [bp fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (128, 24, 20) endingColor: rgb (66, 8, 6)] autorelease];
        [g drawInBezierPath: bp angle: -90.0];
    }
    [rgb (20, 12, 12) set];
    [bp setLineWidth: 1.0];
    [bp stroke];
}

// Preset slot: 0 empty (silver), 1 saved (charcoal), 2 in use (orange)
- (void) drawSlot: (NSRect) r state: (int) state
{
    NSBezierPath* bp = [NSBezierPath bezierPathWithRoundedRect: r xRadius: 2.0 yRadius: 2.0];
    if (state == 2)
    {
        [NSGraphicsContext saveGraphicsState];
        NSShadow* glow = [[[NSShadow alloc] init] autorelease];
        [glow setShadowOffset: NSMakeSize (0.0, 0.0)];
        [glow setShadowBlurRadius: 9.0];
        [glow setShadowColor: rgb (255, 150, 40)];
        [glow set];
        [rgb (255, 150, 40) set];
        [bp fill];
        [NSGraphicsContext restoreGraphicsState];
        NSGradient* g = [[[NSGradient alloc] initWithStartingColor: rgb (255, 196, 110) endingColor: rgb (240, 130, 24)] autorelease];
        [g drawInBezierPath: bp relativeCenterPosition: NSMakePoint (0.0, 0.0)];
    }
    else
    {
        NSGradient* g = state == 1
            ? [[[NSGradient alloc] initWithStartingColor: rgb (84, 86, 90) endingColor: rgb (40, 42, 44)] autorelease]
            : [[[NSGradient alloc] initWithStartingColor: rgb (238, 239, 241) endingColor: rgb (196, 198, 202)] autorelease];
        [g drawInBezierPath: bp angle: -90.0];
    }
    [rgb (40, 40, 42) set];
    [bp setLineWidth: 1.0];
    [bp stroke];
}

// Three-position slide switch, with a lamp over each position: the engaged one lit red
- (void) drawSlide: (const Ctl&) c
{
    const int pos = stepIndex (shown[c.param], 3);
    const NSRect slot = NSMakeRect (c.cx - c.r - 10.0, c.cy - 6.0, 2 * c.r + 20.0, 12.0);
    NSBezierPath* sp = [NSBezierPath bezierPathWithRoundedRect: slot xRadius: 6.0 yRadius: 6.0];
    NSGradient* sg = [[[NSGradient alloc] initWithStartingColor: rgb (14, 14, 16) endingColor: rgb (60, 60, 64)] autorelease];
    [sg drawInBezierPath: sp angle: 90.0];
    for (int k = 0; k < 3; ++k)
    {
        const CGFloat x = c.cx - c.r + c.r * k;
        const bool lit = k == pos;
        const NSPoint lp = NSMakePoint (x, c.cy - 18.0);
        if (lit)
        {
            NSGradient* halo = [[[NSGradient alloc] initWithColorsAndLocations:
                                   [NSColor colorWithCalibratedRed: 1.0 green: 0.15 blue: 0.1 alpha: 0.7], 0.0,
                                   [NSColor colorWithCalibratedRed: 1.0 green: 0.15 blue: 0.1 alpha: 0.0], 1.0, nil] autorelease];
            [halo drawInBezierPath: [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (lp.x - 10, lp.y - 10, 20, 20)]
                  relativeCenterPosition: NSMakePoint (0.0, 0.0)];
        }
        NSBezierPath* lens = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect (lp.x - 4.0, lp.y - 4.0, 8.0, 8.0)];
        NSGradient* lg = lit
            ? [[[NSGradient alloc] initWithStartingColor: rgb (255, 200, 180) endingColor: rgb (240, 30, 20)] autorelease]
            : [[[NSGradient alloc] initWithStartingColor: rgb (120, 50, 46) endingColor: rgb (60, 20, 18)] autorelease];
        [lg drawInBezierPath: lens relativeCenterPosition: NSMakePoint (-0.3, 0.4)];
        [rgb (30, 20, 20) set];
        [lens setLineWidth: 0.7];
        [lens stroke];
    }
    // the lever
    const CGFloat lx = c.cx - c.r + c.r * pos;
    const NSRect lever = NSMakeRect (lx - 9.0, c.cy - 9.0, 18.0, 18.0);
    NSBezierPath* lv = [NSBezierPath bezierPathWithRoundedRect: lever xRadius: 2.5 yRadius: 2.5];
    NSGradient* lvg = [[[NSGradient alloc] initWithStartingColor: rgb (70, 70, 74) endingColor: rgb (12, 12, 14)] autorelease];
    [lvg drawInBezierPath: lv angle: -90.0];
    [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.25] set];
    for (int k = -1; k <= 1; ++k) line (lx + 4.0 * k, c.cy - 5.0, lx + 4.0 * k, c.cy + 5.0, 1.0);
}

- (void) drawMeter
{
    const NSRect r = kMeterRect;
    const bool on = stepIndex (shown[kMeterSel], kMeterCount) != kMeterOff;
    // the cream face, warm when the lamps are on
    NSGradient* face = on
        ? [[[NSGradient alloc] initWithColorsAndLocations: rgb (255, 236, 178), 0.0, rgb (246, 214, 140), 0.6, rgb (214, 172, 96), 1.0, nil] autorelease]
        : [[[NSGradient alloc] initWithColorsAndLocations: rgb (150, 140, 116), 0.0, rgb (120, 110, 88), 1.0, nil] autorelease];
    [face drawInBezierPath: [NSBezierPath bezierPathWithRect: r] relativeCenterPosition: NSMakePoint (0.0, 0.6)];

    const NSPoint pivot = NSMakePoint (NSMidX (r) + 4.0, NSMaxY (r) + 34.0);
    const CGFloat arcR = 112.0;
    // scale arc, red from 0 VU up
    NSColor* blk = rgb (24, 20, 16);
    NSColor* red = rgb (200, 30, 24);
    // scale arc: black from -20 to 0 VU, a thick red band from 0 to +3
    {
        NSBezierPath* arc = [NSBezierPath bezierPath];
        NSBezierPath* redArc = [NSBezierPath bezierPath];
        const CGFloat a0 = vuAngleDeg (-20.0), a1 = vuAngleDeg (0.0), a2 = vuAngleDeg (3.0);
        for (int k = 0; k <= 60; ++k)
        {
            const CGFloat a = (CGFloat) ((a0 + (a1 - a0) * k / 60.0) * M_PI / 180.0);
            const NSPoint q = polar (pivot.x, pivot.y, arcR, a);
            if (k == 0) [arc moveToPoint: q]; else [arc lineToPoint: q];
        }
        for (int k = 0; k <= 20; ++k)
        {
            const CGFloat a = (CGFloat) ((a1 + (a2 - a1) * k / 20.0) * M_PI / 180.0);
            const NSPoint q = polar (pivot.x, pivot.y, arcR + 2.0, a);
            if (k == 0) [redArc moveToPoint: q]; else [redArc lineToPoint: q];
        }
        [blk set];
        [arc setLineWidth: 1.4];
        [arc stroke];
        [red set];
        [redArc setLineWidth: 4.0];
        [redArc stroke];
    }

    static const double marks[] = { -20, -10, -7, -5, -3, -2, -1, 0, 1, 2, 3 };
    for (int k = 0; k < 11; ++k)
    {
        const CGFloat a = (CGFloat) (vuAngleDeg (marks[k]) * M_PI / 180.0);
        [(marks[k] > 0 ? red : blk) set];
        line (polar (pivot.x, pivot.y, arcR, a).x, polar (pivot.x, pivot.y, arcR, a).y,
              polar (pivot.x, pivot.y, arcR + 7.0, a).x, polar (pivot.x, pivot.y, arcR + 7.0, a).y, 1.3);
        char s[8];
        std::snprintf (s, sizeof (s), marks[k] > 0 ? "+%.0f" : "%.0f", std::fabs (marks[k]) < 0.5 ? 0.0 : marks[k]);
        if (marks[k] < 0) std::snprintf (s, sizeof (s), "%.0f", -marks[k]);
        if (marks[k] == -2 || marks[k] == -1) continue;      // as on the meter: no figures at 2 and 1 below zero
        const NSPoint p = polar (pivot.x, pivot.y, arcR + 14.0, a);
        drawText (s, boldFont (9.5), marks[k] > 0 ? red : blk, p.x, p.y);
    }
    drawText ("VU", boldFont (16.0), blk, NSMinX (r) + 24.0, NSMinY (r) + 22.0);
    // percent scale under the arc
    static const int pct[] = { 0, 20, 40, 60, 80, 100 };
    for (int k = 0; k < 6; ++k)
    {
        const double vu = pct[k] == 0 ? -20.0 : 20.0 * std::log10 (pct[k] / 100.0);
        const CGFloat a = (CGFloat) (vuAngleDeg (vu) * M_PI / 180.0);
        const NSPoint p = polar (pivot.x, pivot.y, arcR - 12.0, a);
        char s[8]; std::snprintf (s, sizeof (s), "%d", pct[k]);
        if (pct[k] > 0) drawText (s, plainFont (7.5), blk, p.x, p.y);
    }

    // needle
    NSRect clip = NSInsetRect (r, 1.0, 1.0);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip (clip);
    const CGFloat na = (CGFloat) (vuAngleDeg (needle) * M_PI / 180.0);
    [NSGraphicsContext saveGraphicsState];
    NSShadow* sh = [[[NSShadow alloc] init] autorelease];
    [sh setShadowOffset: NSMakeSize (2.0, -2.0)];
    [sh setShadowBlurRadius: 2.0];
    [sh setShadowColor: [NSColor colorWithCalibratedWhite: 0.0 alpha: 0.35]];
    [sh set];
    [rgb (16, 14, 12) set];
    line (pivot.x, pivot.y, polar (pivot.x, pivot.y, arcR + 6.0, na).x, polar (pivot.x, pivot.y, arcR + 6.0, na).y, 1.4);
    [NSGraphicsContext restoreGraphicsState];
    // the pivot's dark cover along the bottom
    NSGradient* cover = [[[NSGradient alloc] initWithStartingColor: rgb (40, 36, 32) endingColor: rgb (14, 12, 10)] autorelease];
    [cover drawInRect: NSMakeRect (NSMinX (r), NSMaxY (r) - 16.0, r.size.width, 16.0) angle: 90.0];
    [NSGraphicsContext restoreGraphicsState];

    // glass highlight
    [[NSColor colorWithCalibratedWhite: 1.0 alpha: 0.10] set];
    NSRectFillUsingOperation (NSMakeRect (NSMinX (r), NSMinY (r), r.size.width, r.size.height * 0.35), NSCompositeSourceOver);
    [rgb (0, 0, 0) set];
    NSFrameRectWithWidth (r, 1.0);
}

- (void) drawReadout
{
    const NSRect box = kReadoutRect;
    NSBezierPath* p = [NSBezierPath bezierPathWithRect: box];
    NSGradient* glow = [[[NSGradient alloc] initWithStartingColor: rgb (214, 255, 120)
                                                      endingColor: rgb (176, 236, 62)] autorelease];
    [glow drawInBezierPath: p relativeCenterPosition: NSMakePoint (0.0, 0.0)];
    [rgb (50, 54, 40) set];
    [p setLineWidth: 1.0];
    [p stroke];

    char text[128] = { 0 };
    if (status[0])
        std::snprintf (text, sizeof (text), "%s", status);
    else if (readoutParam >= 0 && host)
    {
        char disp[16] = { 0 };
        host->getParamDisplay (readoutParam, disp);
        const float v = shown[readoutParam];
        switch (readoutParam)
        {
            case kInput: case kOutput:
                std::snprintf (text, sizeof (text), "%s   %s%s", readoutParam == kInput ? "INPUT" : "OUTPUT", disp, std::strcmp (disp, "-inf") ? " dB" : "");
                break;
            case kAttack:
                if (Limiter1176::attackOff (v)) std::snprintf (text, sizeof (text), "ATTACK   OFF  (NO LIMITING)");
                else std::snprintf (text, sizeof (text), "ATTACK   %s   %.0f us", disp, Limiter1176::attackSeconds (v) * 1e6);
                break;
            case kRelease:
                std::snprintf (text, sizeof (text), "RELEASE   %s   %.0f ms", disp, Limiter1176::releaseSeconds (v) * 1e3);
                break;
            case kRatioSel:
                if (stepIndex (v, kRatioCount) == kRatioAll) std::snprintf (text, sizeof (text), "RATIO   ALL BUTTONS IN");
                else std::snprintf (text, sizeof (text), "RATIO   %s   (OPTION-CLICK: ALL IN)", disp);
                break;
            case kMeterSel:
            {
                static const char* const names[kMeterCount] = { "GAIN REDUCTION", "OUTPUT  +8 dBu = 0 VU", "OUTPUT  +4 dBu = 0 VU", "OFF" };
                std::snprintf (text, sizeof (text), "METER   %s", names[stepIndex (v, kMeterCount)]);
                break;
            }
            case kRevision:
            {
                static const char* const names[kRevCount] = { "REV D   CLASS A, INPUT TRANSFORMER", "REV F   CLASS AB, INPUT TRANSFORMER", "REV G   CLASS AB, OP-AMP INPUT" };
                std::snprintf (text, sizeof (text), "%s", names[stepIndex (v, kRevCount)]);
                break;
            }
            case kModeSel:
            {
                static const char* const names[kModeCount] = { "MODE   MONO", "MODE   STEREO (LINKED)", "MODE   DUAL MONO" };
                std::snprintf (text, sizeof (text), "%s", names[stepIndex (v, kModeCount)]);
                break;
            }
            case kBypass:
                std::snprintf (text, sizeof (text), "%s", isOn (shown[kBypass]) ? "BYPASSED" : "LIMITER IN");
                break;
            default: break;
        }
    }
    else
        std::snprintf (text, sizeof (text), "TB 1176");

    // the largest size that fits the box (a 40-character preset name included)
    CGFloat size = 17.0;
    while (size > 9.0 && textSize (text, boldFont (size)).width > box.size.width - 12.0) size -= 0.5;
    drawText (text, boldFont (size), [NSColor blackColor], NSMidX (box), NSMidY (box));
}

- (void) drawPresets
{
    [self drawRedKey: kSaveRect state: saveMode ? 2 : 1];
    drawText ("SAVE", boldFont (14.5), saveMode ? rgb (60, 10, 6) : [NSColor whiteColor], NSMidX (kSaveRect), NSMidY (kSaveRect));
    for (int k = 0; k < kNumPresetSlots; ++k)
    {
        const NSRect r = slotRect (k);
        const int state = (k == activePreset) ? 2 : (presetUsed[k] ? 1 : 0);
        [self drawSlot: r state: state];
        NSColor* text = state == 1 ? [NSColor whiteColor] : rgb (24, 24, 26);
        char num[4];
        std::snprintf (num, sizeof (num), "%d", k + 1);
        drawText (num, boldFont (16.0), text, NSMidX (r), NSMidY (r));
    }
}

- (void) drawRect: (NSRect) dirty
{
    (void) dirty;
    [self drawBackground];
    const int ratio = stepIndex (shown[kRatioSel], kRatioCount);
    const int meterSel = stepIndex (shown[kMeterSel], kMeterCount);

    for (int i = 0; i < kNumCtls; ++i)
    {
        const Ctl& c = kCtls[i];
        const NSPoint p = NSMakePoint (c.cx, c.cy);
        switch (c.type)
        {
            case kCtlDial:    [self drawKnobAt: p radius: c.r angle: dialAngle (shown[c.param]) chrome: false]; break;
            case kCtlAttack:  [self drawKnobAt: p radius: c.r angle: attackAngle (shown[c.param]) chrome: true]; break;
            case kCtlRelease: [self drawKnobAt: p radius: c.r angle: releaseAngle (shown[c.param]) chrome: true]; break;
            case kCtlRatioButton: [self drawPushAt: p in: ratio == kRatioAll || ratio == c.which]; break;
            case kCtlMeterButton: [self drawPushAt: p in: meterSel == c.which]; break;
            case kCtlSlide:   [self drawSlide: c]; break;
            case kCtlBypass:
            {
                const NSRect r = NSMakeRect (c.cx - c.r, c.cy - 18.0, 2 * c.r, 36.0);
                [self drawRedKey: r state: isOn (shown[kBypass]) ? 2 : 1];
                break;
            }
            default: break;
        }
    }
    [self drawMeter];
    [self drawPresets];
    [self drawReadout];
}

//------------------------------------------------------------------------------
// Mouse

- (int) ctlAtPoint: (NSPoint) p
{
    for (int i = 0; i < kNumCtls; ++i)
    {
        const Ctl& c = kCtls[i];
        const CGFloat dx = p.x - c.cx, dy = p.y - c.cy;
        switch (c.type)
        {
            case kCtlRatioButton: case kCtlMeterButton:
                if (std::fabs (dx) <= kBtnHalfW + 3.0 && std::fabs (dy) <= kBtnHalfH + 3.0) return i;
                break;
            case kCtlSlide:
                if (std::fabs (dx) <= c.r + 16.0 && std::fabs (dy) <= 26.0) return i;
                break;
            case kCtlBypass:
                if (std::fabs (dx) <= c.r + 3.0 && std::fabs (dy) <= 21.0) return i;
                break;
            default:
                if (dx * dx + dy * dy < (c.r + 8.0) * (c.r + 8.0)) return i;
                break;
        }
    }
    return -1;
}

- (void) setParam: (int) param value: (float) v
{
    if (! host) return;
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    host->guiSetParam (param, v);
    shown[param] = host->getParam (param);
    readoutParam = param;
    [self setNeedsDisplay: YES];
}

- (void) clickParam: (int) param value: (float) v
{
    host->guiBeginEdit (param);
    [self setParam: param value: v];
    host->guiEndEdit (param);
}

//------------------------------------------------------------------------------
// Preset names: after a save, or a click on the readout while a preset is in
// use, the readout becomes a text box. Return keeps the name, Esc leaves the
// old one, a click elsewhere keeps what was typed.

- (void) showPreset: (int) slot verb: (const char*) verb
{
    char name[kMaxPresetName + 8] = { 0 };
    if (host) host->presetName (slot, name, (int) sizeof (name));
    if (name[0]) std::snprintf (status, sizeof (status), "%d   %s", slot + 1, name);
    else         std::snprintf (status, sizeof (status), "PRESET %d %s", slot + 1, verb);
    [self setNeedsDisplay: YES];
}

- (void) dropRetired
{
    if (! retiredField) return;
    [retiredField setDelegate: nil];
    [retiredField setTarget: nil];
    [retiredField removeFromSuperview];
    [retiredField release];
    retiredField = nil;
    if (! nameField && [self window]) [[self window] makeFirstResponder: self];
    [self setNeedsDisplay: YES];
}

- (void) startNaming: (int) slot
{
    if (! host || slot < 0) return;
    if (nameField) [self finishNaming: YES];
    namingSlot = slot;
    char name[kMaxPresetName + 8] = { 0 };
    host->presetName (slot, name, (int) sizeof (name));

    nameField = [[NSTextField alloc] initWithFrame: NSInsetRect (kReadoutRect, 5.0, 8.0)];
    [nameField setBezeled: NO];
    [nameField setBordered: NO];
    [nameField setDrawsBackground: YES];
    [nameField setBackgroundColor: rgb (200, 248, 100)];
    [nameField setTextColor: [NSColor blackColor]];
    [nameField setFont: boldFont (13.0)];
    [nameField setAlignment: NSCenterTextAlignment];
    [nameField setFocusRingType: NSFocusRingTypeNone];
    [nameField setStringValue: [NSString stringWithUTF8String: name]];
    char hint[64];
    std::snprintf (hint, sizeof (hint), "NAME PRESET %d, THEN RETURN", slot + 1);
    [[nameField cell] setPlaceholderString: [NSString stringWithUTF8String: hint]];
    [[nameField cell] setScrollable: YES];
    [nameField setTarget: self];
    [nameField setAction: @selector (nameEntered:)];
    [nameField setDelegate: self];
    [self addSubview: nameField];
    status[0] = 0;
    readoutParam = -1;
    [[self window] makeFirstResponder: nameField];
    [self setNeedsDisplay: YES];
}

- (void) finishNaming: (BOOL) keep
{
    const int slot = namingSlot;
    if (slot < 0) return;
    namingSlot = -1;                       // only once (Return, then end of editing)
    if (keep && host && nameField)
    {
        const char* utf8 = [[nameField stringValue] UTF8String];
        host->renamePreset (slot, utf8 ? utf8 : "");
    }
    [self showPreset: slot verb: "SAVED"];
    [self dropRetired];
    retiredField = nameField;
    nameField = nil;
    [retiredField setDelegate: nil];
    [retiredField setTarget: nil];
    [self performSelector: @selector (dropRetired) withObject: nil afterDelay: 0.0];
}

- (void) nameEntered: (id) sender
{
    (void) sender;
    [self finishNaming: YES];
}

- (void) controlTextDidEndEditing: (NSNotification*) n
{
    (void) n;
    [self finishNaming: YES];
}

- (BOOL) control: (NSControl*) c textView: (NSTextView*) tv doCommandBySelector: (SEL) sel
{
    (void) c; (void) tv;
    if (sel == @selector (cancelOperation:)) { [self finishNaming: NO]; return YES; }
    return NO;
}

// SAVE button and preset slots. Returns YES if the click was handled here.
- (BOOL) presetClick: (NSPoint) p
{
    if (NSPointInRect (p, kSaveRect))
    {
        saveMode = ! saveMode;
        std::snprintf (status, sizeof (status), "%s", saveMode ? "SAVE: CLICK A SLOT" : "");
        [self setNeedsDisplay: YES];
        return YES;
    }
    for (int k = 0; k < kNumPresetSlots; ++k)
    {
        if (! NSPointInRect (p, slotRect (k))) continue;
        if (saveMode)
        {
            const bool ok = host->savePreset (k);
            saveMode = false;
            host->refreshPresets();
            for (int j = 0; j < kNumPresetSlots; ++j) presetUsed[j] = host->presetExists (j);
            if (ok)
            {
                activePreset = k;
                std::snprintf (status, sizeof (status), "PRESET %d SAVED", k + 1);
                [self setNeedsDisplay: YES];
                [self startNaming: k];
                return YES;
            }
            std::snprintf (status, sizeof (status), "COULD NOT SAVE PRESET %d", k + 1);
        }
        else
        {
            host->refreshPresets();
            for (int j = 0; j < kNumPresetSlots; ++j) presetUsed[j] = host->presetExists (j);
            if (presetUsed[k] && host->loadPreset (k))
            {
                for (int j = 0; j < kNumParams; ++j) shown[j] = host->getParam (j);
                activePreset = k;
                [self showPreset: k verb: "LOADED"];
            }
            else
                std::snprintf (status, sizeof (status), "PRESET %d IS EMPTY", k + 1);
        }
        [self setNeedsDisplay: YES];
        return YES;
    }
    return NO;
}

- (void) mouseDown: (NSEvent*) e
{
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    if (! host) return;
    if (nameField) [self finishNaming: YES];
    if (NSPointInRect (p, kReadoutRect) && activePreset >= 0)
    {
        [self startNaming: activePreset];
        return;
    }
    if ([self presetClick: p]) return;
    const int i = [self ctlAtPoint: p];
    if (i < 0) return;
    const Ctl& c = kCtls[i];
    shown[c.param] = host->getParam (c.param);   // the live value, even between timer ticks
    readoutParam = c.param;
    status[0] = 0;
    if (c.param != kMeterSel && c.param != kBypass)
        activePreset = -1;     // settings are being changed away from the preset

    switch (c.type)
    {
        case kCtlRatioButton:
        {
            const bool all = ([e modifierFlags] & NSAlternateKeyMask) != 0;
            [self clickParam: kRatioSel value: stepValue (all ? (int) kRatioAll : c.which, kRatioCount)];
            return;
        }
        case kCtlMeterButton:
            [self clickParam: kMeterSel value: stepValue (c.which, kMeterCount)];
            return;
        case kCtlSlide:
        {
            // click a position (or the lever's left / right) to move it there
            int pos = (int) std::floor ((p.x - (c.cx - c.r * 1.5)) / c.r);
            pos = pos < 0 ? 0 : (pos > 2 ? 2 : pos);
            [self clickParam: c.param value: stepValue (pos, 3)];
            return;
        }
        case kCtlBypass:
            [self clickParam: kBypass value: isOn (shown[kBypass]) ? 0.0f : 1.0f];
            return;
        default: break;
    }

    host->guiBeginEdit (c.param);
    if ([e clickCount] == 2)
        [self setParam: c.param value: kDefaults[c.param]];   // double-click: back to default
    dragCtl = i;
    dragStartY = p.y;
    dragStartValue = shown[c.param];
    [self setNeedsDisplay: YES];
}

- (void) mouseDragged: (NSEvent*) e
{
    if (dragCtl < 0 || ! host) return;
    const Ctl& c = kCtls[dragCtl];
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    const bool fine = ([e modifierFlags] & NSShiftKeyMask) != 0;
    const CGFloat perPixel = fine ? 1.0 / 1000.0 : 1.0 / 200.0;
    CGFloat v = dragStartValue + (dragStartY - p.y) * perPixel;
    if (c.type == kCtlAttack && v < Limiter1176::kAttackOffEnd) v = 0.0;   // the OFF click
    [self setParam: c.param value: (float) v];
}

- (void) mouseUp: (NSEvent*) e
{
    (void) e;
    if (dragCtl >= 0 && host) host->guiEndEdit (kCtls[dragCtl].param);
    dragCtl = -1;
}

- (void) scrollWheel: (NSEvent*) e
{
    const NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    const int i = [self ctlAtPoint: p];
    if (i < 0 || ! host) return;
    const Ctl& c = kCtls[i];
    if (c.type != kCtlDial && c.type != kCtlAttack && c.type != kCtlRelease) return;
    const CGFloat d = [e deltaY];
    if (d == 0.0) return;
    status[0] = 0;
    activePreset = -1;
    CGFloat v = shown[c.param] + d * 0.01;
    if (c.type == kCtlAttack && v < Limiter1176::kAttackOffEnd) v = 0.0;
    [self clickParam: c.param value: (float) v];
}

@end

//==============================================================================
namespace tb1176
{

// Both calls use their own autorelease pool, so nothing of this plugin's is
// left waiting in the host's pool when the editor closes or the plugin unloads.
void* editorOpen (void* parentView, EditorHost* host)
{
    NSView* parent = (NSView*) parentView;
    if (! parent || ! host) return 0;
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    TB11762026PanelView* v = [[TB11762026PanelView alloc]
                            initWithFrame: NSMakeRect (0, 0, kEditorWidth, kEditorHeight) host: host];
    if (v) [parent addSubview: v];
    [pool release];
    return (void*) v;    // retained until editorClose
}

void editorClose (void* handle)
{
    TB11762026PanelView* v = (TB11762026PanelView*) handle;
    if (! v) return;
    NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];
    [v shutdown];
    [v removeFromSuperview];
    [v release];
    [pool release];
}

} // namespace tb1176
