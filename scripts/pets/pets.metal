// Pip, Moss, Ember, Iris and Bolt, and the light they stand in.
//
// The pets are models, not drawings. Each is a handful of simple shapes melted
// together, so a change to a pose, a colour or an ear reaches every frame. The
// picture is taken by walking along each ray until it meets the surface.
//
//     units     the ground is y = 0, a body is about 1.6 wide, faces look along +z
//     figure    the shapes of a pet, then gear: what it wears
//     skin      its colours, with the face painted on so it follows every squash
//     shade     light, and the materials of everything that is not skin
//
// Settings such as U(yaw) come from studio.swift, which decides how a pet moves.
#include <metal_stdlib>
using namespace metal;
#define U(x) u[P_##x]
constant float PI = 3.14159265;

// ---- shapes
static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * h * k / 6.0; }
static float smax(float a, float b, float k) { return -smin(-a, -b, k); }
static float ball(float3 p, float3 r) { float a = length(p / r), b = length(p / (r * r)); return a * (a - 1.0) / max(b, 1e-4); }
static float cone(float3 p, float3 a, float3 b, float ra, float rb) {
    float3 pa = p - a, ba = b - a; float h = saturate(dot(pa, ba) / dot(ba, ba)); return length(pa - ba * h) - mix(ra, rb, h);
}
static float rbox(float3 p, float3 b, float r) { float3 q = abs(p) - b + r; return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - r; }
static float rrect(float2 p, float2 b, float r) { float2 q = abs(p) - b + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }
static float dot2(float3 v) { return dot(v, v); }
static float2 curve(float3 pos, float3 A, float3 B, float3 C) {   // distance to a bend, and how far along it
    float3 a = B - A, b = A - 2.0 * B + C, c = a * 2.0, d = A - pos;
    float kk = 1.0 / max(dot(b, b), 1e-5), kx = kk * dot(a, b), ky = kk * (2.0 * dot(a, a) + dot(d, b)) / 3.0, kz = kk * dot(d, a);
    float p = ky - kx * kx, p3 = p * p * p, q = kx * (2.0 * kx * kx - 3.0 * ky) + kz, h = q * q + 4.0 * p3;
    if (h >= 0.0) {
        h = sqrt(h); float2 x = (float2(h, -h) - q) / 2.0, uv = sign(x) * pow(abs(x), float2(1.0 / 3.0));
        float t = saturate(uv.x + uv.y - kx); return float2(sqrt(dot2(d + (c + b * t) * t)), t);
    }
    float z = sqrt(-p), v = acos(clamp(q / (p * z * 2.0), -1.0, 1.0)) / 3.0, m = cos(v), n = sin(v) * 1.732050808;
    float2 t = saturate(float2(m + m, -n - m) * z - kx);
    float d1 = dot2(d + (c + b * t.x) * t.x), d2 = dot2(d + (c + b * t.y) * t.y);
    return d1 < d2 ? float2(sqrt(d1), t.x) : float2(sqrt(d2), t.y);
}
static float lens(float3 p, float3 a, float3 b, float w) {   // pointed at both ends
    float3 c = (a + b) * 0.5; float l = length(b - a); float3 v = (b - a) / l; float y = dot(p - c, v);
    float2 q = float2(length(p - c - y * v), abs(y)); float r = 0.5 * l, d = 0.5 * (r * r - w * w) / w;
    float3 h = (r * q.x < d * (q.y - r)) ? float3(0, r, 0) : float3(-d, 0, d + w);
    return length(q - h.xy) - h.z;
}

// ---- pose
static float3 local(float3 p, constant float *u) {
    p.xy -= float2(U(moveX), U(moveY));
    float cr = cos(U(roll)), sr = sin(U(roll)); float2 q = p.xy - float2(0, 0.8);
    p.xy = float2(q.x * cr + q.y * sr, -q.x * sr + q.y * cr) + float2(0, 0.8);
    p.x -= U(lean) * p.y * p.y * 0.30;
    float c = cos(U(yaw)), s = sin(U(yaw));
    p = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
    return p / (float3(U(sqX), U(sqY), U(sqX)) * U(scale));
}

enum { SKIN = 0, LEAF = 1, DARK = 2, LAMP = 3, PAD = 4, WALL = 5, NOTCH = 6, METAL = 7, BADGE = 8, DROP = 9, GEAR = 10, TRIM = 11 };

static float feet(float3 p, float3 r, float x, float z, constant float *u) {
    float l = ball(p - float3(-x + U(fLx), r.y * 0.9 + U(fLy), z + U(fLz)), r), k = ball(p - float3(x + U(fRx), r.y * 0.9 + U(fRy), z + U(fRz)), r);
    return min(l, k);
}
// An arm grows out of the body only when it is needed.
static float arm(float3 p, float side, float raise, float3 root, float len) {
    if (raise <= 0.001) return 1e3;
    len *= smoothstep(0.0, 0.25, raise); float a = mix(-1.0, 1.05, raise); float3 tip = root + float3(side * cos(a), sin(a), 0.25) * len;
    return cone(p, root, tip, 0.17, 0.135);
}

static float pip(float3 p, constant float *u) {
    float a = atan2(p.x, p.z), y = p.y - 0.12, wave = cos(a * 7.0 + PI) + 0.35 * sin(a * 2.0 + U(time));
    p.x -= U(e3) * smoothstep(1.0, 0.0, y);                                         // the hem trails behind
    a = atan2(p.x, p.z); wave = cos(a * 7.0 + PI) + 0.35 * sin(a * 2.0 + U(time));
    float r = 0.74 + 0.15 * smoothstep(1.05, 0.10, y) + 0.022 * wave * -smoothstep(0.6, 0.1, y);
    float3 q = p; q.y = y - clamp(y, 0.0, 1.10); float d = length(q) - r;
    d = smax(d, (0.22 + 0.10 * wave - y) * 0.8, 0.22);
    d = smin(d, arm(p, -1, U(armL), float3(-0.66, 0.92, 0.12), 0.30), 0.16); d = smin(d, arm(p, 1, U(armR), float3(0.66, 0.92, 0.12), 0.30), 0.16);
    float2 t = curve(p, float3(-0.10, 1.80, -0.16), float3(-0.10, 2.12, -0.16), float3(0.17 + U(e1), 2.14, -0.12));
    return smin(d, t.x - mix(0.20, 0.060, t.y), 0.26);
}
static float moss(float3 p, constant float *u) {
    float d = smin(ball(p - float3(0, 0.78, 0), float3(0.86, 0.78, 0.78)), ball(p - float3(0, 1.30, 0), float3(0.56, 0.52, 0.52)), 0.62);
    d = smin(d, feet(p, float3(0.22, 0.145, 0.25), 0.30, 0.42, u), 0.06);
    d = smin(d, arm(p, -1, U(armL), float3(-0.72, 0.86, 0.15), 0.27), 0.14);
    return smin(d, arm(p, 1, U(armR), float3(0.72, 0.86, 0.15), 0.27), 0.14);
}
static float leaves(float3 p, constant float *u) {
    float2 stem = curve(p, float3(0, 1.72, 0), float3(0.0, 1.88, 0), float3(0.03, 1.98, 0));
    float d = stem.x - 0.052;
    float a = 0.62 + U(e1) - 1.15 * U(droop), b = 2.42 + U(e1) * 0.8 + 1.05 * U(droop);     // angles of the two leaves
    float3 q = p - float3(0.03, 1.95, 0);
    float2 da = float2(cos(a), sin(a)), db = float2(cos(b), sin(b));
    float bendA = dot(q.xy, da), bendB = dot(q.xy, db);
    float3 qa = float3(q.x, q.y + 0.30 * bendA * bendA, (q.z - 0.10 * bendA) * 2.6), qb = float3(q.x, q.y + 0.30 * bendB * bendB, (q.z - 0.10 * bendB) * 2.6);
    float la = lens(qa, float3(0), float3(da * 0.74, 0), 0.225) * 0.42, lb = lens(qb, float3(0), float3(db * 0.54, 0), 0.175) * 0.42;
    return smin(d, min(la, lb), 0.05);
}
static float flame(float3 p, constant float *u) {
    float sway = U(e1), h = U(e2);
    float v = max((p.y - 0.78) / (1.44 * h), 0.0), w = min(v, 1.0);
    float3 q = p; q.x -= -0.15 * sin(w * PI) * w + (0.20 + sway) * w * w; q.z /= 0.92;
    float prof = 0.86 * pow(1.0 - w, 1.75) * (1.0 + 1.75 * w), d = p.y > 0.78 ? (length(q.xz) - prof) * 0.72 - 0.018 * w * w : ball(p - float3(0, 0.78, 0), float3(0.86, 0.78, 0.86 * 0.92)) * 0.72;
    if (v > 1.0) d = max(d, length(float3(q.x, p.y - 0.78 - 1.44 * h, q.z)) * 0.8 - 0.02);
    return d;
}
static float ember(float3 p, constant float *u) {
    float sway = U(e1), h = U(e2), d = flame(p, u);
    float2 s = curve(p, float3(-0.50, 0.82, 0), float3(-0.98, 1.02, 0), float3(-0.80 + sway * 0.7, 0.92 + 0.62 * h, 0));
    if (U(e3) < 0.5) d = smin(d, s.x - mix(0.36, 0.028, pow(s.y, 0.8)), 0.13);
    float2 r = curve(p, float3(0.52, 0.80, 0), float3(0.94, 0.95, 0), float3(0.90 + sway * 0.6, 0.84 + 0.40 * h, 0));
    if (U(e3) < 0.5) d = smin(d, r.x - mix(0.33, 0.028, pow(r.y, 0.8)), 0.13);
    return smin(d, feet(p, float3(0.23, 0.15, 0.27), 0.36, 0.14, u), 0.10);
}
// A soft triangle, a little hollow in front.
static float ear(float3 e) {
    float2 q = float2(abs(e.x), e.y + 0.10); const float2 n = normalize(float2(0.74, 0.36));
    float d2 = smax(dot(q, n) - 0.86 * n.y - 0.02, -q.y, 0.34);
    d2 = smax(d2, q.y - 0.80, 0.16);
    float z = abs(e.z) - 0.105 + 0.05 * saturate(q.y); float2 w = float2(d2 + 0.09, z + 0.075);
    return (length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - 0.085) * 0.9;
}
static float iris(float3 p, constant float *u) {
    float d = ball(p - float3(0, 0.80, 0), float3(0.92, 0.80, 0.78));
    for (int i = 0; i < 2; i++) {
        float s = i ? 1.0 : -1.0, a = U(e1) + (i ? U(e3) : U(e4));      // ears: outwards and down when positive
        float3 e = p - float3(s * 0.475, 1.17, 0.0); float t = 0.27 + a, c = cos(t), k = sin(t); e.x *= s;
        e = float3(e.x * c - e.y * k, e.x * k + e.y * c, e.z + 0.10 * (e.x * k + e.y * c));        // upright in its own frame
        d = smin(d, ear(e), 0.15);
    }
    float w = U(e5);
    float2 t = curve(p, float3(0.45, 0.30, -0.42), float3(1.30, 0.06, -0.42), float3(1.03 + 0.14 * w, 0.92 + 0.05 * w, -0.34));
    if (U(e2) > 0.5) d = smin(d, t.x - mix(0.13, 0.150, smoothstep(0.2, 1.0, t.y)), 0.10);
    d = smin(d, feet(p, float3(0.21, 0.15, 0.24), 0.30, 0.52, u), 0.09);
    d = smin(d, arm(p, -1, U(armL), float3(-0.74, 0.72, 0.25), 0.27), 0.13);
    return smin(d, arm(p, 1, U(armR), float3(0.74, 0.72, 0.25), 0.27), 0.13);
}
static float bolt(float3 p, constant float *u) {
    float3 q = p - float3(0, 0.92, 0);
    float d = rbox(q, float3(0.90, 0.74, 0.68), 0.46);
    float v = rrect(q.xy - float2(0, 0.03), float2(0.70, 0.46), 0.34);
    d = q.z > 0 ? smax(d, -max(v, -(q.z - 0.60)) , 0.05) : d;            // a recess for the screen
    d = smin(d, feet(p, float3(0.24, 0.17, 0.28), 0.40, 0.10, u), 0.06);
    d = smin(d, arm(p, -1, U(armL), float3(-0.80, 0.66, 0.2), 0.27), 0.08);
    return smin(d, arm(p, 1, U(armR), float3(0.80, 0.66, 0.2), 0.27), 0.08);
}

static float disc(float3 q, float r, float half_, float soft) { float2 k = float2(length(q.yz), abs(q.x)) - float2(r, half_) + soft; return length(max(k, 0.0)) + min(max(k.x, k.y), 0.0) - soft; }
static float3 knot() { return float3(0.585, 1.37, -0.16); }
static float ribbon(float3 p, float3 b, float3 c) { float3 z = float3(1, 1, 2.6); float2 t = curve(p * z, knot() * z, b * z, c * z); return (t.x - mix(0.050, 0.105, t.y)) * 0.42; }
static float3 buckleSpace(float3 p) { float3 k = p - float3(0, 0.385, 0.625); float c = cos(0.42), s = sin(0.42); return float3(k.x, k.y * c - k.z * s, k.y * s + k.z * c); }
// What each of them wears.
static float gear(float3 p, constant float *u, thread int &id) {
    int pet = int(U(pet)); float d = 1e3; id = GEAR;
    if (pet == 0) {                                                                  // headphones
        float3 q = p - float3(0, 1.24, 0.12); d = max(rrect(float2(length(q.xy) - 0.765, q.z), float2(0.050, 0.095), 0.048), -q.y);
        float3 c = float3(abs(q.x) - 0.86, q.y + 0.02, q.z + 0.02); d = min(d, disc(c, 0.265, 0.095, 0.07));
        float soft = disc(c + float3(0.115, 0, 0), 0.225, 0.075, 0.065); if (soft < d) { d = soft; id = TRIM; }
    } else if (pet == 1) {                                                           // its pot
        float r = length(p.xz / float2(1, 0.95)), wall = mix(0.60, 0.80, saturate((p.y - 0.10) / 0.40));
        d = smax((r - wall) * 0.90, max(0.12 - p.y, p.y - 0.52), 0.07); d = smin(d, rrect(float2(r - 0.80, p.y - 0.545), float2(0.115, 0.088), 0.055), 0.03);
    } else if (pet == 2) {                                                           // a headband, knotted at the side
        float side = U(e5) > 0.5 ? -1.0 : 1.0; float3 f0 = p; p.x *= side;
        d = smax(flame(f0, u) - 0.030, abs(p.y - 1.315 - 0.09 * p.x) - 0.088, 0.03); d = smin(d, ball(p - knot(), float3(0.105, 0.115, 0.10)), 0.04);
        float w = U(e4), f = sin(U(time)), g = sin(U(time) + 1.4); float3 k = knot();
        d = min(d, ribbon(p, k + mix(float3(0.26, 0.20 + 0.04 * f, -0.10), float3(0.16, 0.10, -0.34), w), k + mix(float3(0.50, 0.05 + 0.09 * g, -0.12), float3(0.20, 0.10 + 0.14 * g, -0.74), w)));
        d = min(d, ribbon(p, k + mix(float3(0.24, -0.02 + 0.04 * g, -0.16), float3(0.10, -0.06, -0.30), w), k + mix(float3(0.40, -0.20 + 0.07 * f, -0.18), float3(0.12, -0.14 + 0.12 * f, -0.62), w)));
    } else if (pet == 3) {                                                           // a collar with a bell
        d = smax(ball(p - float3(0, 0.80, 0), float3(0.92, 0.80, 0.78)) - 0.032, abs(p.y - 0.505 + 0.07 * p.z) - 0.062, 0.025);
        float3 b = p - float3(0.03 * U(e5), 0.335, 0.74); float ring = rrect(float2(length(b.xz) - 0.142, b.y - 0.012), float2(0.024, 0.020), 0.018);
        float bell = min(min(length(b) - 0.142, ring), length(b - float3(0, 0.145, -0.01)) - 0.045); if (bell < d) { d = bell; id = TRIM; }
    } else {                                                                         // a belt with a buckle
        d = smax(rbox(p - float3(0, 0.92, 0), float3(0.90, 0.74, 0.68), 0.46) - 0.030, abs(p.y - 0.375) - 0.085, 0.03);
        float3 k = buckleSpace(p); float buckle = rbox(k, float3(0.205, 0.145, 0.060), 0.050); if (buckle < d) { d = buckle; id = TRIM; }
    }
    return d;
}
static float figure(float3 w, constant float *u, thread int &id) {
    float3 p = local(w, u); int pet = int(U(pet)); float d; id = SKIN;
    if (pet == 0) d = pip(p, u);
    else if (pet == 1) { d = moss(p, u); float l = leaves(p, u); if (l < d) { d = l; id = LEAF; } }
    else if (pet == 2) d = ember(p, u);
    else if (pet == 3) d = iris(p, u);
    else {
        d = bolt(p, u); float3 q = p - float3(0, 0.92, 0);
        float glass = max(rbox(q - float3(0, 0.03, 0), float3(0.72, 0.48, 0.655), 0.36), rrect(q.xy - float2(0, 0.03), float2(0.69, 0.45), 0.33));
        if (glass < d) { d = glass; id = DARK; }
        float3 e = q; e.x = abs(e.x) - 0.92; float2 c = float2(length(e.yz - float2(0.02, 0)), abs(e.x)) - float2(0.27, 0.10) + 0.06;
        float pad = length(max(c, 0.0)) + min(max(c.x, c.y), 0.0) - 0.06; if (pad < d) { d = pad; id = PAD; }
        float2 a = curve(p, float3(0, 1.60, 0), float3(0, 1.86, 0), float3(U(e1), 2.04, 0)); if (a.x - 0.036 < d) { d = a.x - 0.036; id = PAD; }
        float bulb = length(p - float3(U(e1) * 1.15, 2.13, 0)) - 0.135; if (bulb < d) { d = bulb; id = LAMP; }
    }
    int worn; float g = gear(p, u, worn); if (g < d) { d = g; id = worn; }
    return d * min(U(sqX), U(sqY)) * U(scale) * 0.86;
}
static float2 lidPlane(float3 w, thread float &z) {      // the lid leans towards us
    float3 h = w - float3(0, 0.08, 1.20); float c = cos(0.16), s = sin(0.16); z = -h.y * s + h.z * c; return float2(h.x, h.y * c + h.z * s);
}
static float3 badgeAt(constant float *u) { return float3(-0.90, 1.86 + 0.6 * U(moveY), 0.34); }
static float props(float3 w, constant float *u, thread int &id) {
    float d = 1e3; id = METAL;
    if (U(prop) > 0.5) {
        d = rbox(w - float3(0, 0.05, 0.96), float3(0.62, 0.036, 0.28), 0.035);
        float z; float2 h = lidPlane(w, z), e = float2(rrect(h - float2(0, 0.25), float2(0.60, 0.27), 0.09), abs(z) - 0.020);
        d = min(d, length(max(e, 0.0)) + min(max(e.x, e.y), 0.0) - 0.022);
    }
    if (U(badge) > 0.5) { float r = 0.29 * U(badgeS), b = ball(w - badgeAt(u), float3(r, r, r * 0.5)); if (b < d) { d = b; id = BADGE; } }
    if (U(drop) > 0.001) {
        float r = 0.10 * sqrt(sin(PI * clamp(U(drop), 0.02, 0.98))); float3 q = w - float3(0.70, 1.62 - 0.42 * U(drop), 0.50);
        float b = cone(q, float3(0), float3(-0.02, r * 2.3, 0), r, 0.012); if (b < d) { d = b; id = DROP; }
    }
    return d;
}
static float map(float3 p, constant float *u, thread int &id) {
    int k = int(U(scene)); if (k == 0) { float d = figure(p, u, id); int i; float e = props(p, u, i) * 0.92; if (e < d) { d = e; id = i; } return d; }
    float d = p.z + 1.25, b; id = WALL;
    if (k == 1) {                                                                  // the notch itself, awake
        b = rbox(p - float3(0, 1.90, 0), float3(0.80, 1.10, 0.50), 0.44);
        b = smin(b, rbox(p - float3(0, 2.92, -0.06), float3(4, 0.74, 0.50), 0.42), 0.62);
        if (U(e3) > 0.5) {
            float2 t = curve(p, float3(0.40, 1.02, -0.16), float3(0.34, 0.40, -0.16), float3(0.66, 0.39, -0.12)), v = curve(p, float3(0.66, 0.39, -0.12), float3(0.96, 0.38, -0.08), float3(0.86, 0.72, -0.04));
            b = smin(b, min(t.x - mix(0.125, 0.105, t.y), v.x - mix(0.105, 0.088, v.y)), 0.14);
        }
        if (U(e4) > 0.5) { float3 q = float3(abs(p.x) - 0.30, p.y - 0.70, p.z - 0.30); b = smin(b, ball(q, float3(0.17, 0.13, 0.22)), 0.06); }
    } else {
        b = rbox(p - float3(0, 2.42, U(e6)), float3(U(notchW), 0.46, 0.34), 0.20);
        int i; float f = figure(p, u, i); if (f < d) { d = f; id = i; }
    }
    if (b * 0.9 < d) { d = b * 0.9; id = NOTCH; }
    return d;
}
static float dist(float3 p, constant float *u) { int i; return map(p, u, i); }

// ---- colour
static float3 lin(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
static float3 hex(int h) { return lin(float3(float(h >> 16 & 255), float(h >> 8 & 255), float(h & 255)) / 255.0); }
static float3 toLab(float3 c) {
    float3 l = float3(dot(c, float3(0.4122214708, 0.5363325363, 0.0514459929)), dot(c, float3(0.2119034982, 0.6806995451, 0.1073969566)), dot(c, float3(0.0883024619, 0.2817188376, 0.6299787005)));
    l = pow(max(l, 0.0), float3(1.0 / 3.0));
    return float3(dot(l, float3(0.2104542553, 0.7936177850, -0.0040720468)), dot(l, float3(1.9779984951, -2.4285922050, 0.4505937099)), dot(l, float3(0.0259040371, 0.7827717662, -0.8086757660)));
}
static float3 fromLab(float3 c) {
    float3 l = float3(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, c.x - 0.0894841775 * c.y - 1.2914855480 * c.z);
    l = l * l * l;
    return max(float3(dot(l, float3(4.0767416621, -3.3077115913, 0.2309699292)), dot(l, float3(-1.2684380046, 2.6097574011, -0.3413193965)), dot(l, float3(-0.0041960863, -0.7034186147, 1.7076147010))), 0.0);
}
static float3 blend(float3 a, float3 b, float t) { return fromLab(mix(toLab(a), toLab(b), t)); }
// Shade the way a painter does: darker, richer and turned a little, never grey.
static float3 deepen(float3 c, float dark, float turn, float rich) {
    float3 l = toLab(c); float s = sin(turn), k = cos(turn);
    return fromLab(float3(l.x * (1.0 - dark), float2(l.y * k - l.z * s, l.y * s + l.z * k) * rich));
}

struct Skin { float3 base, deep, glow; float rough, shine; float3 light; };

static float bar(float2 p, float2 a, float2 b) { float2 q = p - a, d = b - a; return length(q - d * saturate(dot(q, d) / dot(d, d))); }
static float eye(float2 q, float style, float open, float out) {   // below 1 is inside
    if (style == 1) { float2 a = q + float2(0, 0.075); float t = clamp(atan2(a.y, a.x), 0.42, PI - 0.42); return length(a - 0.135 * float2(cos(t), sin(t))) / 0.043; }   // happy
    if (style == 3) return min(bar(q, float2(-0.10, -0.10), float2(0.10, 0.10)), bar(q, float2(-0.10, 0.10), float2(0.10, -0.10))) / 0.040;     // out cold
    float k = length(q / (float2(0.122, 0.208 * max(open, 0.13)) * (style == 4 ? 1.12 : 1.0)));
    return style == 2 && q.y > 0.055 - 0.62 * q.x * out ? 2.0 : k;                  // sad: the lid falls outwards
}
static float ask(float2 g) {      // a question mark
    float2 a = g - float2(0, 0.24); float t = atan2(a.y, a.x); t = t < -2.2 ? PI : clamp(t, -0.85, PI);
    float d = length(a - 0.255 * float2(cos(t), sin(t))); d = min(d, bar(g, float2(0.168, 0.048), float2(0.0, -0.10))); d = min(d, bar(g, float2(0, -0.10), float2(0, -0.19)));
    return min(d - 0.088, length(g - float2(0, -0.47)) - 0.108);
}

static Skin skin(float3 p, float3 q, int id, thread float3 &n, constant float *u) {
    Skin s; s.rough = 0.42; s.shine = 1.0; s.light = 0; int pet = int(U(pet)); float turn = 0.35, dark = 0.30, rich = 1.12;
    float g = saturate(q.y / 2.1), side = q.x * 0.5;
    float2 face = float2(0, 0.98); float gap = 0.215; float3 ink = hex(0x14101C), cheek = hex(0xFF6F91);
    if (pet == 0) {
        s.base = blend(hex(0x8FA2FF), hex(0xE6E9FF), smoothstep(0.04, 0.46, g));
        s.base = blend(s.base, hex(0xFFB9E0), 0.85 * smoothstep(0.05, 0.75, side + 0.35 * (g - 0.35)));
        s.base = blend(s.base, hex(0xB4E8FF), 0.80 * smoothstep(0.05, 0.75, -side - 0.2 * (g - 0.5)));
        face = float2(0.03, 1.22); dark = 0.24; turn = 0.15; rich = 1.9; ink = hex(0x1B1838);
    } else if (pet == 1) {
        s.base = blend(hex(0x13B56B), hex(0x74E04B), smoothstep(0.02, 0.42, g)); s.base = blend(s.base, hex(0xD9F65C), smoothstep(0.40, 0.86, g));
        face = float2(0.02, 1.02); turn = 0.30; ink = hex(0x0B2417);
        if (id == LEAF) { s.base = blend(hex(0x59D545), hex(0xD4FA5A), smoothstep(0.0, 0.5, length(q.xy - float2(0.03, 1.95)))); dark = 0.24;
            float2 k = q.xy - float2(0.03, 1.95); float ang = 0.62 + U(e1) - 1.15 * U(droop), bng = 2.42 + U(e1) * 0.8 + 1.05 * U(droop); float2 da = k.x > 0 ? float2(cos(ang), sin(ang)) : float2(cos(bng), sin(bng)); float along = dot(k, da), off = abs(dot(k, float2(-da.y, da.x)) + 0.30 * along * along * da.x);
            s.base = mix(s.base, hex(0xF3FFB8), 0.55 * smoothstep(0.022, 0.006, off) * smoothstep(0.02, 0.12, along)); }
    } else if (pet == 2) {
        s.base = blend(hex(0xFFC52E), hex(0xFF7A1C), smoothstep(0.12, 0.50, g)); s.base = blend(s.base, hex(0xFF2F6E), smoothstep(0.42, 0.95, g));
        float core = length((q.xy - float2(0.0, 0.62)) / float2(0.80, 0.66)); s.base = blend(s.base, hex(0xFFE071), 0.80 * smoothstep(1.05, 0.10, core));
        face = float2(0.02, 0.92); turn = -0.30; dark = 0.26; ink = hex(0x34100F);
    } else if (pet == 3) {
        s.base = blend(hex(0x7A4DFF), hex(0xB08BFF), smoothstep(0.02, 0.48, g)); s.base = blend(s.base, hex(0xD6B4FF), smoothstep(0.52, 1.05, g));
        s.base = blend(s.base, hex(0xFF9CE0), 0.55 * smoothstep(0.55, 1.25, q.x));
        if (q.z > 0 && q.y > 1.1) {
            float sd = sign(q.x), t = 0.27 + U(e1) + (sd > 0 ? U(e3) : U(e4)); float3 e = q - float3(sd * 0.475, 1.17, 0.0); e.x *= sd;
            float2 k = float2(abs(e.x * cos(t) - e.y * sin(t)), e.x * sin(t) + e.y * cos(t));
            s.base = blend(s.base, hex(0xFF8FD0), 0.92 * smoothstep(0.015, -0.025, dot(k, normalize(float2(0.74, 0.36))) - 0.215) * smoothstep(0.10, 0.20, k.y) * smoothstep(0.20, 0.125, e.z + 0.10 * k.y));
        }
        face = float2(0.02, 0.98); turn = 0.10; ink = hex(0x1D1038); gap = 0.235;
    } else {
        s.base = blend(hex(0xFF9D0A), hex(0xFFC928), smoothstep(0.05, 0.50, g)); s.base = blend(s.base, hex(0xFFE469), smoothstep(0.45, 0.80, g));
        turn = -0.35; dark = 0.28; s.rough = 0.30; face = float2(0, 0.96); gap = 0.25;
        if (id == PAD) { s.base = hex(0x3A3C4A); s.rough = 0.35; dark = 0.4; }
        if (id == LAMP) { bool off = U(eye) == 3; s.base = off ? hex(0xFF6B78) : hex(0x7DF3FF); s.light = (off ? hex(0xFF3348) : hex(0x4FE6FF)) * 0.75; s.rough = 0.2; }
        if (id == DARK) { s.base = hex(0x0B0D19); s.rough = 0.30; s.shine = 0.35; }
    }
    if (id != LAMP && id != DARK) s.base = pet == 2 ? blend(s.base, blend(blend(hex(0x4A4664), hex(0x6B5F86), smoothstep(0.05, 0.45, g)), hex(0xFF7A45), smoothstep(0.52, 0.86, g)), min(1.0, 1.28 * U(gloom))) : pet == 4 ? blend(s.base, hex(0x8A5A4E), 0.44 * U(gloom)) : blend(s.base, hex(0x565C78), 0.40 * U(gloom));
    s.deep = deepen(s.base, dark, turn, rich); s.glow = deepen(s.base, -0.10, -turn * 0.4, 1.15);

    float3 tint = pet == 0 ? hex(0x6A6CF5) : s.deep;
    // the face is painted on, so it follows every squash and turn
    if (q.z > 0 && (id == SKIN || id == DARK)) {
        float2 f = q.xy - face, look = float2(U(gazeX), U(gazeY)); bool lamp = pet == 4;
        if (lamp && id == SKIN) return s;
        float2 c = f - look * float2(0.16, 0.12);
        for (int i = 0; i < 2; i++) {
            float2 e = c - float2(i ? gap : -gap, 0); e.x /= 1.0 - 0.16 * abs(look.x) * ((i ? 1.0 : -1.0) == sign(look.x) ? 1.0 : 0.0);
            float k = eye(e, U(eye), U(open), i ? 1.0 : -1.0);
            if (k < 1.0) {
                if (lamp) { bool off = U(eye) == 3; s.light = blend(off ? hex(0xFF4358) : hex(0x35D9FF), off ? hex(0xFFB3B8) : hex(0xD6FBFF), smoothstep(1.0, 0.15, k)) * 1.15; return s; }
                s.base = ink; s.deep = ink * 0.6; s.glow = ink * 0.5; s.rough = 0.12; s.shine = 0.0;
                if (U(eye) != 1 && U(eye) != 3) {
                    float low = smoothstep(0.06, -0.20, e.y / max(U(open), 0.3)); s.base = mix(ink * 0.60, tint * 0.80, low * 0.80); s.deep = s.base * 0.85; s.glow = s.base * 0.4;
                    if (U(open) > 0.5) {
                        if (length((e - float2(-0.034, 0.088)) / float2(0.048, 0.060)) < 1.0) s.light = 1.0;
                        else if (length((e - float2(0.044, -0.100)) / float2(0.022, 0.026)) < 1.0) s.light = 0.60;
                    }
                }
                return s;
            }
        }
        if (lamp) { // a screen has lines
            float slant = f.x + f.y * 0.55; s.light = hex(0x24386F) * (0.12 + 0.06 * step(0.5, fract(q.y * 15.0))) * smoothstep(0.80, 0.0, length(f)) + hex(0x9FB4FF) * 0.055 * (smoothstep(-0.62, -0.58, slant) - smoothstep(-0.36, -0.32, slant) + 0.6 * smoothstep(-0.29, -0.26, slant) - 0.6 * smoothstep(-0.22, -0.19, slant)); return s;
        }
        if (U(mouth) > 0.5) {
            float2 m = c - float2(0, -0.205); bool cat = pet == 3 && U(mouth) < 1.5; float3 paint = -1;
            if (cat) {
                m = c - float2(0, -0.165); float2 a = float2(abs(m.x) - 0.062, m.y + 0.062); float t = clamp(atan2(a.y, a.x), -PI + 0.05, -0.30);
                if (length(m / float2(0.052, 0.036)) < 1.0) { float l = length((m - float2(-0.014, 0.012)) / float2(0.026, 0.012)); s.base = blend(hex(0xFFD3EC), hex(0xFF74BE), smoothstep(0.35, 1.25, l)); s.deep = hex(0xE0559F); s.glow = hex(0xFF9CD2) * 0.4; s.rough = 0.3; s.shine = 0.2; return s; }
                if (length(a - 0.062 * float2(cos(t), sin(t))) < 0.019) paint = ink;
            }
            else if (U(mouth) == 3) { float2 a = m + float2(0, 0.115); float t = clamp(atan2(a.y, a.x), 0.70, PI - 0.70); if (length(a - 0.105 * float2(cos(t), sin(t))) < 0.024) paint = ink; }
            else if (U(mouth) == 4) { if (length((m + float2(0, 0.02)) / float2(0.046, 0.058)) < 1.0) paint = hex(0x4A1024); }
            else if (U(mouth) < 1.5) { float2 a = m - float2(0, 0.075); float t = clamp(atan2(a.y, a.x), -PI + 0.62, -0.62); if (length(a - 0.105 * float2(cos(t), sin(t))) < 0.024) paint = ink; }
            else {
                // open: rounded corners, dark at the back, the tongue in front
                float2 r = m - float2(0, 0.012); float o = max(length(r / float2(0.112, 0.138)) - 1.0, (r.y - 0.012 + 0.10 * r.x * r.x) * 8.0);
                if (o < 0.0) { float2 g = (r - float2(0.004, -0.132)) / float2(0.076, 0.074); float l = length(g); paint = l < 1.0 ? blend(hex(0xFF8A96), hex(0xF4506E), smoothstep(0.25, 1.0, l)) : blend(hex(0x7A1630), hex(0x3A0A1C), smoothstep(-0.11, 0.0, r.y)); }
            }
            if (paint.x >= 0) { s.base = paint; s.deep = paint * 0.72; s.glow = paint * 0.25; s.rough = 0.45; s.shine = 0.12; return s; }
        }
        float2 b = float2(abs(c.x) - gap * 2.05, c.y + 0.165); s.base = blend(s.base, cheek, U(blush) * 0.42 * exp(-dot(b / float2(0.13, 0.085), b / float2(0.13, 0.085))));
    }
    return s;
}

// ---- light: a small photo studio
static float pane(float3 d, float3 to, float2 size, float r, float soft) {
    float3 k = normalize(to), x = normalize(cross(float3(0, 1, 0), k)), y = cross(k, x); float f = dot(d, k);
    if (f <= 0.02) return 0; return smoothstep(soft, -soft, rrect(float2(dot(d, x), dot(d, y)) / f, size, r));
}
static float3 studio(float3 d, float rough, float behind) {
    float s = 0.03 + rough * 0.95; float3 c = mix(float3(0.10, 0.10, 0.13), float3(0.55, 0.58, 0.66), smoothstep(-0.5, 1.0, d.y));
    c += 6.5 * pane(d, float3(-0.60, 0.78, 0.72), float2(0.40, 0.30), 0.14, s);
    c += 3.2 * float3(1.0, 0.94, 0.97) * pane(d, float3(1.0, 0.25, 0.12), float2(0.14, 0.75), 0.1, s);
    c += behind * pane(d, float3(0.10, 0.62, -0.80), float2(1.1, 0.30), 0.1, s);
    return c;
}
static float3 normalAt(float3 p, constant float *u) {
    const float2 e = float2(1, -1) * 0.0012;
    return normalize(e.xyy * dist(p + e.xyy, u) + e.yyx * dist(p + e.yyx, u) + e.yxy * dist(p + e.yxy, u) + e.xxx * dist(p + e.xxx, u));
}
static float shadow(float3 p, float3 l, constant float *u) {
    float r = 1, t = 0.03; for (int i = 0; i < 28 && t < 2.4; i++) { float h = dist(p + l * t, u); r = min(r, 7.0 * h / t); if (r < 0.01) break; t += clamp(h, 0.03, 0.2); } return smoothstep(0.0, 1.0, saturate(r));
}
static float open(float3 p, float3 n, constant float *u) {
    float o = 0, w = 1; for (int i = 1; i <= 5; i++) { float h = 0.02 + 0.085 * i; o += (h - dist(p + n * h, u)) * w; w *= 0.72; } return saturate(1.0 - 1.15 * o);
}
static float3 ground(float3 p, constant float *u) {
    int k = int(U(hue)) % 4; float g = saturate(p.y / 2.2 + 0.10 * p.x); float3 a, b, c;
    if (k == 0) { a = hex(0xFF3D77); b = hex(0xFF7A3C); c = hex(0xFFC24A); }            // sunrise
    else if (k == 1) { a = hex(0x3B1FD6); b = hex(0x7A3CFF); c = hex(0xC05BFF); }        // violet
    else if (k == 2) { a = hex(0x5FE34A); b = hex(0x9BF04E); c = hex(0xD6FA63); }        // lime
    else { a = hex(0x0B49E8); b = hex(0x2F8BFF); c = hex(0x6FD0FF); }                    // sky
    float3 x = blend(blend(a, b, smoothstep(0.0, 0.55, g)), c, smoothstep(0.45, 1.05, g));
    return U(hue) < 4 ? x : blend(blend(x, a, 0.65), hex(0x05070A), 0.68);                 // 4 and up: the same, at night
}
static float3 shade(float3 p, float3 rd, constant float *u) {
    int id; map(p, u, id); float3 n = normalAt(p, u), q = local(p, u); Skin s;
    if (id == WALL) {
        // A clean ground: light in the middle, one soft shadow in its own colour.
        float3 b = ground(p, u); b = blend(b, float3(1), 0.20 * smoothstep(1.6, 0.0, length((p.xy - float2(-0.25, 0.9)) * float2(0.9, 1.0))));
        float h = dist(p + float3(-0.10, 0.20, 0.62), u), near = dist(p + float3(-0.05, 0.10, 0.85), u);
        float dim = 0.62 * exp(-max(h + 0.10, 0.0) * 3.4) + 0.30 * exp(-max(near + 0.05, 0.0) * 9.0);
        return mix(b, deepen(b, 0.42, 0.10, 1.10), saturate(dim));
    }
    if (id == NOTCH) {
        s.base = hex(0x08080A); s.deep = hex(0x030304); s.glow = ground(p, u) * 0.035; s.rough = 0.24; s.shine = 0.80; s.light = 0;
        if (int(U(scene)) == 1 && p.z > 0) {
            float2 c = p.xy - float2(0.0, 1.40) - float2(U(gazeX), U(gazeY)) * float2(0.16, 0.12);
            for (int i = 0; i < 2; i++) { float2 e = c - float2(i ? 0.25 : -0.25, 0); float k = length(e / float2(0.162, 0.272 * U(open)));
                if (k < 1.0) { s.base = blend(hex(0xFFFFFF), hex(0xD9DCF2), smoothstep(-0.35, 1.0, e.y / 0.272) * 0.55); s.deep = hex(0xBFC4E2); s.light = 0.16; s.rough = 0.25; s.shine = 0.5; s.glow = 0.3; } }
        }
    } else if (id == METAL) {
        s.base = blend(hex(0x6C7288), hex(0xA9AFC2), smoothstep(0.05, 0.60, p.y)); s.deep = hex(0x3B3F4E); s.glow = hex(0x7E859B); s.rough = 0.42; s.shine = 0.75; s.light = 0;
        float z; float2 h = lidPlane(p, z) - float2(0, 0.25); if (z > 0 && length(float2(abs(h.x) - 0.072, h.y) / float2(0.044, 0.078)) < 1.0) s.light = float3(0.95);
    } else if (id == BADGE) {
        bool yes = U(badge) > 1.5; float2 g = (p - badgeAt(u)).xy / (0.29 * U(badgeS)); s.base = yes ? hex(0x16C98D) : hex(0xFFB01F); s.rough = 0.32; s.shine = 0.8; s.light = 0;
        s.deep = deepen(s.base, 0.26, yes ? 0.2 : -0.3, 1.1); s.glow = s.base;
        float mark = yes ? min(bar(g, float2(-0.40, 0.0), float2(-0.12, -0.28)), bar(g, float2(-0.12, -0.28), float2(0.40, 0.28))) - 0.098 : ask(g);
        if (mark < 0) { s.base = yes ? float3(1) : hex(0x3A2000); s.deep = yes ? hex(0xDFF5EC) : hex(0x241300); s.light = yes ? 0.25 : 0.0; s.shine = 0.2; }
    } else if (id == GEAR || id == TRIM) {
        int pet = int(U(pet)); bool trim = id == TRIM; s.light = 0; s.rough = 0.45; s.shine = 0.8;
        if (pet == 0) { s.base = trim ? hex(0xFFE3D6) : hex(0xFF6A4D); s.deep = trim ? hex(0xE8A08C) : hex(0xC92F4E); }
        else if (pet == 1) { s.base = blend(hex(0xDB6238), hex(0xF58F5E), smoothstep(0.10, 0.62, q.y)); s.deep = hex(0x9A3426); s.rough = 0.70; s.shine = 0.45; }
        else if (pet == 2) { s.base = hex(0x3C6CFF); s.deep = hex(0x1F2FBE); s.rough = 0.62; s.shine = 0.45; }
        else if (pet == 3 && !trim) { s.base = hex(0x18D8B5); s.deep = hex(0x078E92); s.rough = 0.5; s.shine = 0.6; }
        else if (pet == 3) {
            s.base = hex(0xFFCB3D); s.deep = hex(0xD97F06); s.rough = 0.16; s.shine = 1.7; float2 b = q.xy - float2(0.03 * U(e5), 0.335);
            if (q.z > 0.74 && (length(b - float2(0, -0.028)) < 0.030 || (abs(b.x) < 0.012 && b.y < -0.03))) { s.base = hex(0x4A2503); s.deep = s.base * 0.6; s.shine = 0.1; }
        } else if (!trim) { s.base = hex(0x343849); s.deep = hex(0x171926); s.rough = 0.5; s.shine = 0.7; }
        else {
            float3 k = buckleSpace(q); bool plate = k.z > 0.03 && rrect(k.xy, float2(0.165, 0.105), 0.03) < 0.0; float2 b = k.xy / 0.108; bool in = false;
            s.base = plate ? hex(0x1A2142) : hex(0xE2E7F4); s.deep = plate ? hex(0x0D1126) : hex(0x7C849E); s.rough = 0.24; s.shine = plate ? 0.5 : 1.4;
            const float2 v[6] = { float2(0.30, 0.90), float2(-0.62, -0.14), float2(-0.06, -0.14), float2(-0.30, -0.90), float2(0.62, 0.14), float2(0.06, 0.14) };
            for (int i = 0, j = 5; i < 6; j = i++) if ((v[i].y > b.y) != (v[j].y > b.y) && b.x < (v[j].x - v[i].x) * (b.y - v[i].y) / (v[j].y - v[i].y) + v[i].x) in = !in;
            if (in && plate) { bool off = U(eye) == 3; s.base = off ? hex(0xFF6B78) : hex(0x8DF2FF); s.deep = s.base; s.light = (off ? hex(0xFF3348) : hex(0x35D9FF)) * 0.55; s.shine = 0.2; }
        }
        s.base = blend(s.base, hex(0x565C78), 0.25 * U(gloom)); s.deep = blend(s.deep, hex(0x343850), 0.25 * U(gloom)); s.glow = s.base * 0.8;
    } else if (id == DROP) { s.base = hex(0x7CCBFF); s.deep = hex(0x2B7BEA); s.glow = hex(0xCDEBFF); s.rough = 0.12; s.shine = 1.6; s.light = 0.05; }
    else s = skin(p, q, id, n, u);
    float3 L = normalize(float3(-0.52, 0.80, 0.66)); float sh = shadow(p + n * 0.015, L, u), ao = open(p, n, u);
    float lit = saturate((dot(n, L) + 0.42) / 1.42); lit = min(lit, mix(0.30, 1.0, sh)); lit = smoothstep(0.02, 0.92, lit);
    float3 c = mix(s.deep, s.base, lit) * (0.80 + 0.32 * lit);
    c *= mix(pow(s.deep / max(max(s.deep.x, s.deep.y), max(s.deep.z, 0.05)), 0.7) * 0.55, float3(1), ao);           // corners keep their colour
    c += s.glow * 0.30 * saturate(0.35 - n.y * 0.65) * ao;                                                        // light from below
    float thin = saturate(1.0 + dist(p - n * 0.16, u) / 0.16); c += s.glow * thin * 0.35;                       // thin parts let light through
    float f = 1.0 - saturate(dot(n, -rd)), edge = pow(f, 2.6);
    c += mix(s.glow, float3(1), 0.30) * edge * (int(U(scene)) > 0 ? 0.55 : 1.0) * (0.85 * saturate(dot(n, normalize(float3(-0.75, 0.45, -0.45)))) + 0.75 * saturate(dot(n, normalize(float3(0.85, 0.35, -0.35)))) + 0.10);
    if (U(glow) > 0 && id != METAL) { float3 k = float3(0, 0.42, 1.10) - p; float r2 = dot(k, k); c += (s.base * 0.8 + 0.06) * hex(0xBFE2FF) * U(glow) * saturate(dot(n, k / sqrt(r2)) * 0.8 + 0.2) / (0.45 + 1.6 * r2); }
    float3 r = reflect(rd, n); float F = 0.042 + 0.958 * pow(f, 5.0) * (1.0 - s.rough * 0.75);
    c += studio(r, s.rough, int(U(scene)) > 0 ? 3.0 : 6.0) * F * s.shine * mix(0.25, 1.0, ao);
    return c + s.light;
}
static float3 film(float3 c) { float3 x = max(c, 0.0); return select(0.72 + 0.28 * (1.0 - exp(-(x - 0.72) / 0.28)), x, x < 0.72); }

kernel void render(constant float *u [[buffer(0)]], device float4 *out [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
    uint2 px = id + uint2(U(ox), U(oy)); float2 size = float2(U(w), U(h)); float4 sum = 0;
    float cp = cos(U(camPitch)), sp = sin(U(camPitch)), cy = cos(U(camYaw)), sy = sin(U(camYaw));
    float3 back = float3(sy * cp, sp, cy * cp), right = float3(cy, 0, -sy), up = cross(back, right), eye = float3(U(camX), U(camY), U(camZ)) + back * U(camDist);
    float k = tan(U(fov) * PI / 360.0);
    for (int i = 0; i < int(U(sn)); i++) {
        float n = U(s0) + i + 0.5; float2 j = fract(float2(n * 0.7548776662, n * 0.5698402910));
        float2 s = (float2(px) + j - size * 0.5) / (size.y * 0.5); float3 rd = normalize(right * s.x * k - up * s.y * k - back);
        float t = U(camDist) - 2.6; bool hit = false;
        if (U(layer) == 3) { t = (-1.25 - eye.z) / rd.z; hit = true; }                                          // the ground, as if nothing stood before it
        for (int m = 0; !hit && m < 160 && t < U(camDist) + 4.5; m++) { float d = dist(eye + rd * t, u); if (d < 0.0007) { hit = true; break; } t += d; }
        if (!hit) continue;
        if (U(layer) == 1 || U(layer) == 2) { int part; map(eye + rd * t, u, part); if (part == WALL || (part == NOTCH) != (U(layer) == 2)) continue; }
        float3 c = film(shade(eye + rd * t, rd, u)); float g = fract(sin(dot(float2(px) + j, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        sum += float4(c * (1.0 + g * 0.03), 1);
    }
    out[px.y * uint(U(w)) + px.x] += sum;
}
