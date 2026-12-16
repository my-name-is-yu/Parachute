#pragma once
#include <algorithm>
#include <cmath>

namespace dock {
// The two halves of Clouds.png wrap horizontally. The rear plane is
// opaque. The front plane has separate upper and lower banks of clouds.
constexpr int panoramaWidth=768, skyHeight=206, inset=25;
constexpr double launchDuration=.63, returnDuration=.91, cloudInterval=.125;

// Soft Display P3 wash behind the count. Coordinates are measured from
// the top of the 256-pixel tile, slightly below the optical center.
struct CountTint {
    static constexpr int x=128, y=136, radiusX=116, radiusY=105;
    static constexpr double red=.10156, green=.21289, blue=.67773;
    static double opacity(double radius) {
        double t=std::clamp((1-radius)/.78,0.,1.);
        return .31*t*t*(3-2*t);
    }
};

inline double wrap(double x) {
    double u=std::fmod(x,panoramaWidth);
    if (u<0) u+=panoramaWidth;
    return u==panoramaWidth ? 0 : u;
}

struct Wind {
    double phase=1.6, speed=0;

    // Integrate the smoothstep velocity, so a reversal changes neither the
    // position nor the speed. Once landed, the phase stays fixed indefinitely.
    Wind advance(double elapsed, bool flying) const {
        double duration=flying ? launchDuration : returnDuration;
        double u=std::clamp(elapsed/duration,0.,1.);
        double goal=flying ? 1 : 0;
        double integral=u*u*u*(1-.5*u);
        return {phase+duration*(speed*u+(goal-speed)*integral)+goal*std::max(0.,elapsed-duration),
                speed+(goal-speed)*u*u*(3-2*u)};
    }

    double opacity() const { return .37+.63*speed; }
    double lift(double y) const {
        double t=1-opacity();
        return (y<100 ? 12 : -21)*t*t;
    }
};

// Factor sin(time + height) into a fixed table per scanline and two
// sin/cos pairs per frame. All three banks travel in the same direction.
struct SkyRow {
    double s0,c0,s1,c1;
    explicit SkyRow(double y=0)
        : s0(std::sin(y*.038)), c0(std::cos(y*.038)),
          s1(std::sin(y*.033)), c1(std::cos(y*.033)) {}
};

struct Drift {
    double rear,upper,lower,s0,c0,s1,c1;
    explicit Drift(double t)
        : rear(wrap(251-13*t)),upper(wrap(140-22*t)),lower(wrap(140-31*t)),
          s0(2*std::sin(t*.5)),c0(2*std::cos(t*.5)),
          s1(4*std::sin(t*.31)),c1(4*std::cos(t*.31)) {}

    double back(const SkyRow &r) const { return rear+r.c0*s0+r.s0*c0; }
    double front(const SkyRow &r,double y) const { return (y<100 ? upper : lower)+r.c1*s1+r.s1*c1; }
};
}
