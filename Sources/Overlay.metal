#include <metal_stdlib>
using namespace metal;

// Words, sparks and the Swarm theme: things made of many small moving pieces, drawn over a theme.
// Every movement is worked out here from "how long ago did this start", so the app itself does almost nothing per frame.
//
// The picture is split into a grid. Each piece notes which squares it touches, then each pixel looks only at the
// pieces in its own square. The usual way, handing triangles to the GPU, costs a flat 53 MB of memory on Apple chips.

constant float TAU = 6.2831853;
constexpr sampler letter_(filter::linear, address::clamp_to_zero);

float hash(float2 p) {
    p = fract(p * float2(0.1031, 0.1030) + 0.137);
    p += dot(p, p.yx + 33.33);
    return fract((p.x + p.y) * p.x * 7.13);
}
float noise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1.0), f.x), f.y);
}
float2 spun(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }

struct Overlay {
    float4 map;        // player points shown: left, top, width, height
    float4 clock;      // song time, running time, seconds since told to leave (below 0: staying)
    float4 style;      // theme, layout, how much of the coming words shows, copies
    float4 beat;       // beat, kick, snare, drop
    float4 mood;       // hype, calm, turn of the ring, its radius
    float4 centre;     // middle x, y, tilt, 1 for a chorus
    float4 tint;       // glow colour, sound level
    float4 tintB;      // second glow colour, pixels per point
};

// ---- The grid

constant uint GRID_X = 24, GRID_Y = 36, WORDS = 128, STRIDE = 132;      // 132: which of the 128 words have anything in them, then a bit for each of 4096 pieces

struct Piece {
    float4 box;        // top left corner in player points, then seconds since sung, on its way out 0...1
    float4 back;       // turns a point into a place across and down the piece, 0...1 each
    float4 uv;         // words: left, top, right, bottom in the picture of the words
    float4 colour;     // colour, how solid
    float4 fx;         // words: copy, random. Sparks: kind, size in pixels. Then how much light, and what it is: 0 spark, 1 shadow, 2 letter (+2 for the newer line)
    float4 span;       // words: size of the word picture per point
};

kernel void wipe(uint i [[thread_position_in_grid]], device uint *bins [[buffer(1)]]) { bins[i] = 0; }
kernel void erase(uint2 at [[thread_position_in_grid]], texture2d<float, access::write> out [[texture(0)]]) { out.write(float4(0.0), at); }

// Puts a piece in every square it touches. o, x and y are three of its corners.
void put(uint id, thread Piece &k, float2 o, float2 x, float2 y, float4 map, device Piece *pieces, device atomic_uint *bins) {
    float2 u = x - o, v = y - o;
    float area = u.x * v.y - u.y * v.x;
    if (abs(area) < 0.0004) return;
    k.box.xy = o;
    k.back = float4(v.y, -v.x, -u.y, u.x) / area;
    float2 far = o + u + v, a = (min(min(o, x), min(y, far)) - map.xy) / map.zw, b = (max(max(o, x), max(y, far)) - map.xy) / map.zw;
    if (a.x >= 1.0 || a.y >= 1.0 || b.x <= 0.0 || b.y <= 0.0) return;
    pieces[id] = k;
    uint2 from = uint2(saturate(a) * float2(GRID_X, GRID_Y)), to = min(uint2(saturate(b) * float2(GRID_X, GRID_Y)), uint2(GRID_X - 1, GRID_Y - 1));
    uint word = id / 32;
    for (uint cy = from.y; cy <= to.y; cy++) for (uint cx = from.x; cx <= to.x; cx++) {
        uint base = (cy * GRID_X + cx) * STRIDE;
        atomic_fetch_or_explicit(&bins[base + word / 32], 1u << (word % 32), memory_order_relaxed);
        atomic_fetch_or_explicit(&bins[base + 4 + word], 1u << (id % 32), memory_order_relaxed);
    }
}

// ---- Words

struct Glyph { float4 spot, uv, word, part, kind; };
struct Pose { float2 shift, grow; float turn, fade; };

// How letters come and go. `a` runs 1 to 0 as a letter lands and swings a little past; `x` runs 0 to 1 as it leaves.
void pose(int theme, float a, float x, float r, float side, float n, float t, thread Pose &k) {
    float s = r * 2.0 - 1.0, in = abs(a);
    switch (theme) {
        case 0:  k.shift.y += -44.0 * a + x * x * (40.0 + 80.0 * r); k.grow *= float2(1.0 - 0.35 * x, 1.0 + 0.6 * in + 2.0 * x); break;                  // drips
        case 1:  k.turn += -0.9 * a + 1.2 * x; k.shift += float2(side * 26.0 * x, -20.0 * a + 26.0 * x); break;
        case 2:  k.shift += float2(9.0 * sin(t * 5.0 + n) * x, 34.0 * a + 40.0 * x + 1.4 * sin(t * 2.3 + n * 0.6)); break;                               // bobs
        case 3:  k.shift += float2(0, -30.0 * floor(a * 4.0) / 4.0 + 60.0 * floor(x * 6.0) / 6.0 * r); k.grow *= 1.0 - 0.5 * x; break;
        case 4:  k.shift += float2(26.0 * s * x + 12.0 * sin(n * 0.8 + t) * x, -22.0 * r * x + 10.0 * a); k.turn += 0.5 * s * x; k.grow *= 1.0 + 0.5 * x; break;
        case 5:  k.shift += float2(6.0 * sin(t * 3.0 + n) * x, 50.0 * a - 70.0 * x * (0.5 + r)); k.shift.y += 1.6 * sin(t * 1.9 + n * 0.7); break;         // rises
        case 6:  k.shift += float2(side * 150.0 * x + 40.0 * s * a, (s * 90.0 + 160.0 * x) * x - 60.0 * a * s); k.turn += 3.0 * s * x + 1.6 * s * a; break; // flies apart
        case 7:  k.shift.x += (floor(hash(float2(n, floor(t * 24.0))) * 5.0) - 2.0) * 13.0 * saturate(in + x); break;
        case 8:  k.turn += 2.4 * a * (side > 0.0 ? 1.0 : -1.0) + 2.0 * x * s; k.shift += float2(side * 60.0 * x, 0); k.grow *= 1.0 - 0.6 * x; break;
        case 9: case 13: k.grow *= max(1.0 - 0.94 * a, 0.0) * (1.0 + 3.4 * x * x); k.shift += float2(side * 210.0 * x * x, s * 40.0 * x * x); break;        // out of the distance, past you
        case 10: k.shift += float2(70.0 * a + 26.0 * s * x, -46.0 * x * r - 12.0 * a); k.turn += 1.5 * s * x + 0.3 * a; break;                            // drifts off
        case 11: k.shift.y += 70.0 * a + 80.0 * x * (0.5 + r); k.grow.y *= 1.0 + 0.8 * in; break;                                                       // builds up
        case 12: k.shift += (60.0 * a + 120.0 * x) * float2(cos(r * 40.0), sin(r * 40.0)); k.turn += 3.0 * s * (a + x); k.grow *= 1.0 - 0.5 * x; break;  // swarms in
        case 14: k.grow *= float2(1.0 + 0.9 * a, 1.0 - 0.7 * a) * (1.0 - 0.9 * x); k.shift.y += 18.0 * x; break;                                         // squashes like jelly
        case 15: k.shift.y += -6.0 * a; break;
        case 16: k.grow *= 1.0 + 1.6 * a + 0.8 * x; break;                                                                                              // slams
        case 17: k.grow.y *= abs(cos(1.5708 * saturate(in) + 1.5708 * x)); k.shift.y += -9.0 * a + 9.0 * x; break;                                       // split-flap
        case 18: k.grow.x *= abs(cos(1.5708 * saturate(in) + 1.5708 * x)); k.turn += 0.4 * a; break;
        default: k.grow *= 1.0 + 1.2 * a - 0.9 * x; k.turn += 0.5 * s * a; k.shift.y += -10.0 * a; break;                                               // pops
    }
}


kernel void placeWords(uint i [[thread_position_in_grid]], constant Glyph *glyphs [[buffer(0)]], device atomic_uint *bins [[buffer(1)]], device Piece *pieces [[buffer(2)]],
                       constant Overlay &o [[buffer(3)]], constant float *starts [[buffer(4)]], constant float4 *drips [[buffer(5)]],
                       constant uint4 &counts [[buffer(6)]]) {          // pieces in a copy, first one, number of the first piece, 0 or 2
    uint copy = max(uint(o.style.w + 0.5), 1u) - 1 - i / counts.x;      // copies sit behind, so the furthest back comes first
    Glyph g = glyphs[counts.y + i % counts.x];
    int theme = int(o.style.x + 0.5), layout = int(o.style.y + 0.5), word = int(g.word.z + 0.5);
    float song = o.clock.x, t = o.clock.y, calm = o.mood.y;
    bool isShadow = g.kind.x > 0.5;
    if (isShadow) copy = 0;
    float letter = g.part.x, letters = g.part.y, n = g.part.z, r = g.part.w, held = g.kind.z;
    float side = clamp((g.spot.x - 150.0) / 140.0, -1.0, 1.0);

    // Letters of a word go off one after another, faster than the eye can count.
    float late = isShadow ? 0.0 : letter * min(0.028, held * 0.45 / letters);
    float e = song - starts[word] - late;                  // seconds since this letter was sung
    float leaving = o.clock.z >= 0.0 ? o.clock.z : -1.0;
    if (layout == 2 && song > starts[word + 1]) leaving = max(leaving, song - starts[word + 1]);     // one word at a time
    float x = leaving < 0.0 ? 0.0 : saturate((leaving - (isShadow ? 0.0 : n * 0.008)) / 0.42);
    float lands = e <= 0.0 ? 0.0 : 1.0 - exp(-11.0 * e) * cos(17.0 * e);                             // swings past, then settles
    float ghost = o.style.z, a = (1.0 - lands) * (1.0 - ghost) * calm;
    bool isUnsung = e <= 0.0;

    Pose k = { float2(0), float2(1), 0.0, 1.0 };
    pose(theme, a, x * calm, r, side, isShadow ? float(word) * 3.0 : n, t, k);
    float sung = saturate(e / 0.05), hit = exp(-max(e, 0.0) * 6.5) * sung;
    float isHeld = sung * (1.0 - smoothstep(held, held + 0.12, e)) * smoothstep(0.35, 0.8, held);
    k.grow *= mix(0.94, 1.0, sung) + 0.19 * hit * calm;
    if (!isShadow) {                                       // letters dance to their own part of the sound, and shake while a note is held
        k.shift.y -= drips[(int(n) * 5) % 14].w * 7.0 * sung * calm * (0.35 + o.mood.x);
        k.shift.y += isHeld * sin(t * 15.0 + letter * 1.1) * 3.4 * calm;
        k.grow *= 1.0 + 0.10 * isHeld * saturate(e);
    }
    if (isUnsung && ghost <= 0.0) k.fade = 0.0;
    k.fade *= isUnsung ? ghost * 0.42 : 1.0;
    k.fade *= 1.0 - x * x;
    if (g.kind.y > 0.5) k.fade *= 0.9;
    if (theme == 15 && !isShadow && e < 0.5 && e > 0.0) k.fade *= step(0.35, hash(float2(floor(t * 30.0), r * 50.0)) + e * 1.6);   // a neon tube catching

    if (k.fade < 0.004) return;
    float2 size = g.spot.zw * k.grow, corners[3];
    float turn = k.turn + g.word.w, solid = k.fade;
    for (int corner = 0; corner < 3; corner++) {
    float2 local = float2(corner & 1, corner >> 1), box = (local - 0.5) * size, p;
    k.fade = solid;
    if (layout >= 3) {                                     // round the record, or in orbit
        float R = o.mood.w, angle = (g.spot.x - o.mood.z) / R;
        float2 dir = float2(sin(angle), -cos(angle));
        if (layout == 3) {
            p = o.centre.xy + dir * (R - k.shift.y) + spun(box + float2(k.shift.x, 0), angle + turn);
            k.fade *= smoothstep(2.7, 2.1, abs(angle));
        } else {                                           // a ring seen nearly edge on: the word being sung is nearest
            float depth = cos(angle), near = 0.62 + 0.50 * depth;
            float2 at = o.centre.xy + spun(float2(sin(angle) * R, depth * 34.0 + 6.0), -0.20);
            p = at + (spun(box * float2(max(abs(depth), 0.25), 1.0), turn - 0.20) + k.shift) * near;
            k.fade *= smoothstep(-0.25, 0.25, depth);
        }
    } else {
        // Whole words turn about their own middle, then the block swells with the beat and leans.
        float2 arm = isShadow ? float2(0) : g.spot.xy - g.word.xy;
        p = g.word.xy + spun(arm * (1.0 + (0.11 * hit + 0.05 * isHeld) * calm), g.word.w) + k.shift + spun(box, turn);
        float swell = 1.0 + (0.035 * o.beat.x + 0.12 * o.beat.w) * calm;
        p = o.centre.xy + spun((p - o.centre.xy) * swell, o.centre.z);
    }
    // Copies: depth for City and Cube, split colours for Glitch, echoes for Kaleido.
    float back = float(copy);
    if (copy > 0) {
        if (theme == 7) p.x += (copy == 1 ? 1.0 : -1.0) * (1.3 + 2.5 * o.beat.z + 13.0 * hit + 22.0 * x);
        else if (theme == 8) { float2 d = p - float2(150, 160); p = float2(150, 160) + spun(d, back * TAU / 6.0) * 0.98; }
        else p += back * (theme == 19 ? float2(1.0, 1.2) : float2(0.55, 1.35)) * (1.0 + 0.6 * o.beat.x);
    }
    corners[corner] = p;
    }
    if (k.fade < 0.004) return;

    float3 flow = mix(o.tint.rgb, o.tintB.rgb, 0.5 + 0.5 * sin(n * 0.55 - t * 4.0));                  // colour running through a chorus
    float3 colour = mix(float3(1), flow * 0.6 + 0.4, o.centre.w * 0.75);
    colour = mix(colour, o.tint.rgb, saturate(hit * 0.9));
    if (g.kind.y > 0.5) colour = mix(o.tintB.rgb, float3(1), 0.25);

    float glow = 0.10 + 1.7 * hit + 0.5 * isHeld + o.centre.w * 0.35 * o.beat.x + 0.8 * x * (1.0 - x) + 0.6 * o.beat.w;
    Piece out;
    out.box = float4(0, 0, e, x);
    out.uv = g.uv;
    out.colour = float4(colour, k.fade);
    out.fx = float4(float(copy), r, isShadow || copy > 0 ? 0.0 : k.fade * glow * calm, float((isShadow ? 1 : 2) + counts.w));
    out.span = float4((g.uv.zw - g.uv.xy) / max(g.spot.zw, 0.01), 0, 0);
    put(counts.z + i, out, corners[0], corners[1], corners[2], o.map, pieces, bins);
}

// What one letter or shadow adds at a point. Lit: only what it gives off.
float4 wordAt(device const Piece &in, float2 local, float2 p, bool isLit, constant Overlay &o, texture2d<float> words) {
    int theme = int(o.style.x + 0.5), copy = int(in.fx.x + 0.5);
    bool isShade = int(in.fx.w + 0.5) % 2 == 1;
    float e = in.box.z, x = in.box.w, random = in.fx.y;
    float2 uv = mix(in.uv.xy, in.uv.zw, local);
    float loose = saturate(max(exp(-max(e, 0.0) * 9.0) * step(o.style.z, 0.5), x));
    if (theme == 3 && loose > 0.03) { float2 cell = in.span.xy * (1.5 + 9.0 * loose); uv = (floor(uv / cell) + 0.5) * cell; }
    float2 m = words.sample(letter_, uv, level(0)).rg;
    float sharp = m.r, soft = m.g;
    if (theme == 4) sharp *= smoothstep(x * 1.3 - 0.25, x * 1.3 + 0.05, noise(p * 0.09 + random * 9.0) + 0.001 - (x <= 0.0 ? -1.0 : 0.0));
    float3 c = in.colour.rgb;
    float alpha = in.colour.a;
    if (isLit) return float4(c * (sharp + 0.35 * soft) * in.fx.z, 1);
    if (isShade) { float d = saturate(soft * 1.5) * 0.62 * alpha; return float4(0, 0, 0, d); }

    if (copy > 0) {
        if (theme == 7) return float4((copy == 1 ? float3(1, 0.1, 0.25) : float3(0.1, 0.9, 1)) * sharp, 0) * alpha * 0.8;
        if (theme == 8) return float4(c * sharp, sharp) * alpha * 0.10;
        float3 deep = theme == 19 ? float3(0.04) : o.tint.rgb * (0.50 - 0.05 * float(copy));
        return float4(deep * sharp, sharp) * alpha;
    }
    switch (theme) {
        case 14: {                                         // polished metal: sky, horizon, ground
            float y = local.y + 0.05 * sin(p.x * 0.05 + o.clock.y * 2.0);
            float3 metal = y < 0.5 ? mix(float3(0.62, 0.70, 0.86), float3(1), smoothstep(0.24, 0.48, y)) : mix(float3(0.34, 0.36, 0.48), float3(1), smoothstep(0.50, 0.70, y));
            c = mix(metal, c, 0.18);
            float rim = smoothstep(0.12, 0.36, soft);           // a dark edge keeps it readable on moving metal
            return float4(mix(float3(0.03, 0.03, 0.06), c, sharp) * max(rim, sharp), max(rim, sharp)) * alpha;
        }
        case 15: {                                         // a glass tube: white hot along the middle
            float edge = smoothstep(0.62, 0.98, soft);
            c = mix(mix(o.tint.rgb, o.tintB.rgb, random * 0.35) * 1.15, float3(1), edge * 0.9);
            break;
        }
        case 19: {                                         // ink outline, dotted fill
            float line = smoothstep(0.10, 0.34, soft);
            float2 cell = fract(spun(p, 0.5) / 4.2) - 0.5;
            float dots = smoothstep(0.02, -0.02, length(cell) - 0.36 * smoothstep(0.35, 0.95, local.y));
            c = mix(float3(1, 0.93, 0.25), o.tint.rgb, dots);
            c = mix(c, float3(1), exp(-max(e, 0.0) * 8.0));
            float all = max(line, sharp);
            return float4(c * sharp, all) * alpha;
        }
        case 16: case 13: c = mix(c, float3(1), 0.35); break;
        default: break;
    }
    return float4(c * sharp, sharp) * alpha;
}

// ---- Sparks

struct Spark { float4 spot, life, colour, spin; };         // x y vx vy | born, lasts, size, kind | colour, gravity | angle, spin, drag, random

kernel void placeSparks(uint i [[thread_position_in_grid]], constant Spark *sparks [[buffer(0)]], device atomic_uint *bins [[buffer(1)]], device Piece *pieces [[buffer(2)]],
                        constant Overlay &o [[buffer(3)]]) {
    Spark s = sparks[i];
    float age = o.clock.y - s.life.x, part = age / max(s.life.y, 0.001);
    if (age < 0.0 || part >= 1.0) return;
    int kind = int(s.life.w + 0.5);
    float drag = max(s.spin.z, 0.01), slow = exp(-drag * age);
    float2 v = s.spot.zw * slow + float2(0, s.colour.w * age);
    float2 p = s.spot.xy + s.spot.zw * (1.0 - slow) / drag + float2(0, 0.5 * s.colour.w * age * age);
    float size = s.life.z, fade = smoothstep(1.0, 0.55, part), turn = s.spin.x + s.spin.y * age;
    float2 grow = float2(1);
    float shade = 1.0;
    if (kind == 6) {                                       // drawn in towards a point, faster as it nears
        p = mix(s.spot.xy, s.spot.zw, part * part * part);
        v = (s.spot.zw - s.spot.xy) * part * part * 3.0 / s.life.y;
        fade = smoothstep(0.0, 0.3, part) * smoothstep(1.0, 0.92, part);
    }
    if (kind == 0 || kind == 6) {                          // streaks along its path
        float speed = length(v);
        turn = atan2(v.y, v.x);
        grow = float2(1.0 + speed * 0.022, 0.55);
    } else if (kind == 1) {                                // paper, tumbling
        float flip = cos(turn * 1.7 + s.spin.w * 9.0);
        grow = float2(1.0, 0.62 * abs(flip) + 0.06);
        shade = 0.72 + 0.4 * flip;
        p.x += sin(age * 5.0 + s.spin.w * 30.0) * 7.0 * saturate(age * 2.0);
    } else if (kind == 2) {                                // bubbles
        p.x += sin(age * 3.0 + s.spin.w * 30.0) * 5.0;
        grow = float2(0.4 + 0.6 * saturate(age * 6.0));
    } else if (kind == 5) {                                // a glint: out and back
        grow = float2(sin(part * 3.14159));
        fade = 1.0;
    } else if (kind == 7) {                                // a widening ring
        grow = float2(1.0 - pow(1.0 - part, 3.0));
        fade = 1.0 - part;
    }
    fade *= o.centre.w > 0.5 ? smoothstep(404.0, 370.0, p.y) : 1.0;     // stays off the song's name
    if (fade < 0.004) return;
    Piece out;
    out.box = 0; out.uv = 0; out.span = 0;
    out.colour = float4(s.colour.rgb * shade, fade);
    out.fx = float4(float(kind), size * o.tintB.w, kind == 1 || kind == 3 || kind == 4 ? 0.25 : kind == 7 ? 0.45 : 0.6, 0);
    float2 h = size * grow;
    put(i, out, p + spun(float2(-h.x, -h.y), turn), p + spun(float2(h.x, -h.y), turn), p + spun(float2(-h.x, h.y), turn), o.map, pieces, bins);
}

float4 sparkAt(device const Piece &in, float2 local, bool isLit) {
    int kind = int(in.fx.x + 0.5);
    float2 p = local * 2.0 - 1.0;
    float r = length(p), px = 1.5 / max(in.fx.y, 1.0), m = 0.0;
    float add = 0.0;                                       // 1 adds light, 0 covers what's behind
    switch (kind) {
        case 1: case 3: m = 1.0; break;
        case 2: m = smoothstep(1.0, 1.0 - px * 1.5, r) * (0.18 + 0.82 * smoothstep(0.62, 0.95, r)) + 0.9 * smoothstep(0.24, 0.05, length(p + float2(0.35, 0.4))); add = 0.6; break;
        case 4: m = smoothstep(-px, px, min(p.y + 0.9 - abs(p.x) * 1.7, 0.8 - p.y)); break;
        case 5: m = saturate(0.045 / (abs(p.x * p.y) * 6.0 + 0.02) - 0.35) * smoothstep(1.0, 0.2, r); add = 1.0; break;
        case 7: m = smoothstep(px * 1.5 + 0.012, 0.0, abs(r - 0.95)); add = 1.0; break;
        default: m = smoothstep(1.0, 0.1, r); add = 1.0; break;
    }
    float a = m * in.colour.a;
    float3 c = in.colour.rgb;
    if (kind == 0 || kind == 6) c = mix(c, float3(1), smoothstep(0.6, 0.0, r) * 0.7);
    if (isLit) return float4(c * a * in.fx.z, 1);
    return float4(c * a, a * (1.0 - add));
}

// ---- Putting them on the picture

// Lays every piece in a pixel's square over what's there, in order. Lit: adds up what they give off instead.
float3 over(float3 c, float2 p, bool isLit, constant Overlay *o, device const uint *bins, device const Piece *pieces, texture2d<float> older, texture2d<float> newer) {
    float2 at = (p - o[1].map.xy) / o[1].map.zw;
    uint2 cell = min(uint2(saturate(at) * float2(GRID_X, GRID_Y)), uint2(GRID_X - 1, GRID_Y - 1));
    uint base = (cell.y * GRID_X + cell.x) * STRIDE;
    for (uint s = 0; s < 4; s++) {
        uint some = bins[base + s];
        while (some) {
            uint word = s * 32 + ctz(some), bits = bins[base + 4 + word];
            some &= some - 1;
            while (bits) {
                device const Piece &k = pieces[word * 32 + ctz(bits)];
                bits &= bits - 1;
                float2 d = p - k.box.xy, local = float2(dot(k.back.xy, d), dot(k.back.zw, d));
                if (any(local < 0.0) || any(local > 1.0) || (isLit && k.fx.z <= 0.0)) continue;
                int what = int(k.fx.w + 0.5);
                float4 m = what == 0 ? sparkAt(k, local, isLit) : what < 3 ? wordAt(k, local, p, isLit, o[0], older) : wordAt(k, local, p, isLit, o[1], newer);
                c = isLit ? c + m.rgb : c * (1.0 - m.a) + m.rgb;
            }
        }
    }
    return c;
}

// What they give off, at half size, for the glow and the trails.
kernel void overlayLight(uint2 at [[thread_position_in_grid]], constant Overlay *o [[buffer(0)]], device const uint *bins [[buffer(1)]], device const Piece *pieces [[buffer(2)]],
                         texture2d<float, access::read> theme [[texture(2)]], texture2d<float> older [[texture(5)]], texture2d<float> newer [[texture(6)]],
                         texture2d<float, access::write> out [[texture(7)]]) {
    float2 uv = (float2(at) + 0.5) / float2(out.get_width(), out.get_height());
    out.write(float4(over(float3(0), o[1].map.xy + uv * o[1].map.zw, true, o, bins, pieces, older, newer), 1), at);
}

// ---- Swarm: the cover as thousands of specks that burst and come back together.

struct Swarm { float4 view; };                             // specks a side, next cover 0...1, dark-art lift
struct Speck { float4 at; float4 colour; };                // middle, size, how much light | colour
// Kept in player points, 15 to a square, so the camera, clicks and pointer bend them along with everything else.
constant int SWARM_X = 48, SWARM_Y = 32; constant uint SWARM_STRIDE = 392; constant float SWARM_CELL = 15.0; constant float2 SWARM_FROM = float2(-210, -60);

kernel void placeSwarm(uint i [[thread_position_in_grid]], device Speck *specks [[buffer(0)]], device atomic_uint *bins [[buffer(1)]], constant Swarm &w [[buffer(2)]],
                       constant Overlay &o [[buffer(3)]], constant float4 *drips [[buffer(5)]], texture2d<float> now [[texture(0)]], texture2d<float> next [[texture(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    uint side = uint(w.view.x);
    float2 cell = float2(i % side, i / side), uv = (cell + 0.5) / float(side), home = uv * 300.0;
    float r = hash(cell), r2 = hash(cell + 51.3), t = o.clock.y;
    float swap = is_null_texture(next) ? 0.0 : smoothstep(r * 0.6, r * 0.6 + 0.4, w.view.y);
    float3 c = is_null_texture(now) ? o.tint.rgb * 0.4 : now.sample(s, uv, level(0)).rgb;
    if (swap > 0.0) c = mix(c, next.sample(s, uv, level(0)).rgb, swap);
    c = pow(c, float3(w.view.z));
    float light = dot(c, float3(0.3, 0.59, 0.11));
    float2 d = home - float2(150, 150);
    float far = length(d) / 150.0;
    float level = drips[int(min(far * 0.75, 0.999) * 14.0)].w;                                      // bass in the middle, treble outside

    float a = noise(home * 0.016 + float2(t * 0.21, 0)) * TAU * 2.0, b = noise(home * 0.045 - float2(0, t * 0.5)) * TAU * 2.0;
    float2 drift = float2(cos(a), sin(a)) * 3.0 + float2(cos(b), sin(b)) * (1.5 + 6.0 * level * level);
    float2 out = d / max(length(d), 1.0);
    float burst = o.beat.y * 11.0 * (0.15 + r * r * 1.5) + o.beat.w * (60.0 + 190.0 * r);
    float2 p = home + drift + out * burst + spun(out, 1.57) * o.beat.w * 90.0 * (r2 - 0.3);
    float between = 4.0 * swap * (1.0 - swap);                                                      // a new cover: into a whirl and out again
    p = mix(p, float2(150, 150) + spun(d * (0.35 + 0.9 * r2), 3.0 * between + r), between * 0.85);
    // Loose specks fall away below, more with more bass.
    float loose = step(0.80, uv.y) * step(r2, 0.55), fall = fract(t * (0.25 + 0.4 * r) + r2 * 7.0);
    p.y += loose * fall * fall * (20.0 + 150.0 * drips[int(uv.x * 13.99)].w);
    float gone = loose * smoothstep(0.55, 1.0, fall);
    // Bright parts of the picture stand nearer.
    float deep = 1.0 + (0.10 + 0.16 * o.beat.y) * (light - 0.35) * (1.0 + level) + 0.03 * sin(t * 0.7 + far * 3.0);
    p = float2(150, 150) + (p - float2(150, 150)) * deep;

    float step_ = 300.0 / float(side);
    float size = step_ * (0.40 + 0.34 * light + 0.30 * level + 0.3 * o.beat.w) * (1.0 - gone);
    if (size < 0.2) return;
    Speck k;
    k.at = float4(p, size, 0.05 + 0.9 * level * level * light + 0.25 * o.beat.x * light + 0.8 * o.beat.w);
    k.colour = float4(c * (0.92 + 0.35 * level + 0.35 * o.beat.x * light), 1);
    specks[i] = k;
    int2 from = max(int2(floor((p - size - SWARM_FROM) / SWARM_CELL)), int2(0)), to = min(int2(floor((p + size - SWARM_FROM) / SWARM_CELL)), int2(SWARM_X - 1, SWARM_Y - 1));
    uint word = i / 32;
    for (int cy = from.y; cy <= to.y; cy++) for (int cx = from.x; cx <= to.x; cx++) {
        uint base = uint(cy * SWARM_X + cx) * SWARM_STRIDE;
        atomic_fetch_or_explicit(&bins[base + word / 32], 1u << (word % 32), memory_order_relaxed);
        atomic_fetch_or_explicit(&bins[base + 12 + word], 1u << (i % 32), memory_order_relaxed);
    }
}

