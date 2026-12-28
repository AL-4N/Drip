#include <metal_stdlib>
using namespace metal;

// Every look is one function from a point on the player to a colour. The player is
// always 300 points wide here; the picture is drawn at whatever size the window is.

constant int THEME [[function_constant(0)]];
constant int SAMPLES [[function_constant(1)]];   // 4 smooths edges, for small windows and the 3D look
constant bool DIRECT [[function_constant(2)]];   // straight to the screen, for the small previews

constant int COUNT = 14;          // sound bands
constant float COVER = 300.0;     // cover size
constant float REACH = 88.0;      // furthest anything hangs below the cover
constant float GOO = 9.0;
constant float TAU = 6.2831853;
typedef texture2d<float> Art;
constant bool KEEPS_LIGHT = !DIRECT;

struct Uniforms {
    float4 view;        // scale, crop x, crop y, corner radius
    float4 area;        // left, top, width, height in pixels
    float4 background, glowA, glowB;
    float4 clock;       // time, spin, travel, beat
    float4 sound;       // low, mid, high, all
    float4 hits;        // kick, snare, hat, build
    float4 change;      // next cover 0...1, this theme's reveal 0...1, colour strength, dark-art lift
    float4 extra;       // drop, seconds since it, extra width each side, pop-out
    float4 camera;      // zoom, lean, shift x, shift y
    float4 show;        // turns on the beat so far, seconds since the last, hype, seconds since the song began
    float4 pointer;     // x, y, how much it's there
    float4 ripples[4];  // x, y, age, strength
    float4 play;        // for the themes to play with: where their floor is
};

struct Speck { float4 at, colour; };
struct Scene {
    device const Speck *specks; device const uint *bins;       // Swarm only
    float scale, time, spin, travel, beat, low, mid, high, all, progress, lift;
    float kick, snare, hat, build, drop, since, wide, pop;
    float small;              // 1 when the window is small, for bolder shapes
    float turns, sinceTurn, sinceKick;
    float3 bg, glowA, glowB;
    float3 light;             // anything here glows and leaves trails
    constant float4 *toy; Art field, ink; float floor;          // the themes to play with, in Play.metal
};

float join(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Lowest point of a drip. At level 0 it is tucked up inside the cover.
float tip(float4 d, float edge) { return edge - GOO + d.z * (REACH + GOO); }

// Distance to the cover's bottom edge fused with its drips. Negative is inside.
float body(float2 p, float edge, constant float4 *drips) {
    float dist = p.y - edge;
    for (int i = 0; i < COUNT; i++) {
        float4 d = drips[i];
        float top = edge - 40.0;
        float end = tip(d, edge) - d.y;
        float along = clamp((p.y - top) / max(end - top, 1.0), 0.0, 1.0);
        float r = d.y * mix(0.62, 1.0, along * along * along);   // thin neck, heavy bead
        float q = length(float2(p.x - d.x, p.y - mix(top, end, along))) - r;
        dist = join(dist, q, GOO);
    }
    return dist;
}

float4 paint(float4 under, float2 p, float edge, Art art, constant float4 *drips, thread Scene &u) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float dist = body(p, edge, drips);
    float px = 0.75 / u.scale;

    // Soft contact shadow on whatever is beneath.
    float shade = smoothstep(8.0, 0.0, body(p - float2(0, 3), edge, drips));
    under.rgb *= 1.0 - 0.11 * shade;
    float inside = smoothstep(px, -px, dist);
    if (inside <= 0.0) return under;

    // Stretch the lower part of the picture down each drip. The stretch starts at
    // slope 1, so there is no seam where the still picture turns to liquid.
    float low = edge, total = 0.0001, sum = 0.0;
    for (int i = 0; i < COUNT; i++) {
        float x = (p.x - drips[i].x) / drips[i].y;
        float w = exp(-x * x * 1.2);
        sum += w * max(tip(drips[i], edge), edge);
        total += w;
    }
    low = max(edge, sum / total);
    float start = max(edge - 95.0, 0.0);
    float still = max(edge - start, 1.0);
    float y = p.y;
    if (p.y > start) {
        float k = max((low - start) / still, 1.0);
        float t = saturate((p.y - start) / max(low - start, 1.0));
        y = start + still * (1.0 - pow(1.0 - t, k));
    }
    float melt = smoothstep(start, edge + 30.0, p.y);
    float x = p.x + sin(p.y * 0.06 + u.time * 1.4) * 3.5 * melt * u.all;
    float3 c = art.sample(s, float2(x, y) / COVER, level(0)).rgb;

    // Wet edge: light from the upper left, only near the rim of the liquid.
    float2 e = float2(0.7, 0);
    float2 n = float2(body(p + e.xy, edge, drips) - body(p - e.xy, edge, drips),
                      body(p + e.yx, edge, drips) - body(p - e.yx, edge, drips));
    n /= max(length(n), 0.001);
    float rim = smoothstep(-5.0, -0.5, dist) * smoothstep(edge - 14.0, edge + 10.0, p.y);
    float lit = dot(n, normalize(float2(-0.8, -0.35)));
    c = lit > 0 ? mix(c, float3(1), lit * rim * 0.38) : c * (1.0 + lit * rim * 0.38);
    return float4(mix(under.rgb, c, inside), 1);
}


float3 look(Art art, float2 uv, float3 blank) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return is_null_texture(art) ? blank : art.sample(s, uv, level(0)).rgb;
}

// The cover carries on past its sides as a mirror image when there's room.
float2 folded(float2 p) { p.x = COVER * (1.0 - abs(fract(p.x / COVER * 0.5) * 2.0 - 1.0)); return p; }
// A ring running outward from the moment of a drop.
float shock(float r, thread Scene &u) { float x = (r - u.since * 300.0) / 24.0; return u.drop * exp(-x * x); }

// ---- The subject of the cover, lifted off its background and floating in front.
float subject(Art art, float2 q) {
    constexpr sampler s(filter::linear, address::clamp_to_zero);
    if (is_null_texture(art)) return 0.0;
    return smoothstep(0.25, 0.75, art.sample(s, q / COVER, level(0)).a) * smoothstep(300.0, 262.0, q.y);
}
float3 popout(float3 c, float2 p, Art now, thread Scene &u) {
    if (u.pop <= 0.004 || p.y > 304.0) return c;
    float grow = 1.0 + u.pop * (0.055 + 0.030 * u.beat + 0.06 * u.drop);
    float2 sway = u.pop * float2(3.6 * sin(u.time * 0.55), 1.2 * sin(u.time * 0.8));
    float2 foot = float2(150, 300), q = (p - foot - sway) / grow + foot;
    float m = subject(now, q);
    float shade = 0.0;
    for (int i = 0; i < 6; i++) {
        float a = float(i) * 1.047;
        shade += subject(now, q + float2(-7, -5) + 7.0 * float2(cos(a), sin(a)));
    }
    c *= 1.0 - 0.10 * shade * u.pop * (1.0 - m);
    c *= 1.0 - 0.55 * subject(now, p) * u.pop * (1.0 - m);                              // hides the copy left in the picture behind
    if (m > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 art = pow(now.sample(s, q / COVER, level(0)).rgb, u.lift);
        float rim = saturate(m - subject(now, q + float2(-2.2, -2.6)));                 // light catching the edge
        art += u.glowA * rim * (0.12 + 0.38 * u.beat);
        u.light *= 1.0 - m * u.pop;
        u.light += u.glowA * rim * u.pop * (0.05 + 0.30 * u.beat);
        c = mix(c, art, m * u.pop);
    }
    return c;
}

// ---- Melt: the bottom of the cover runs down; a new cover pours over the old one.
float3 meltTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    p = folded(p);
    float4 c = float4(u.bg, 1);
    if (!is_null_texture(now)) c = paint(c, p, COVER, now, drips, u);
    float under = body(p, COVER, drips);
    // Beads shaken loose by a drop, falling from the tips.
    float fall = u.since * 40.0 + u.since * u.since * 260.0;
    for (int i = 0; i < COUNT; i += 2) {
        float4 d = drips[i];
        float h = fract(sin(float(i) * 41.3) * 4375.5);
        float2 at = float2(d.x + 3.0 * h, COVER + 26.0 + 44.0 * h + fall * (0.7 + 0.6 * h));
        float q = length((p - at) * float2(1.0, 0.82)) - d.y * (0.45 + 0.35 * h) * saturate(u.drop * 5.0);
        if (u.since < 1.2 && q < 1.0 && at.y < 384.0) {
            float3 bead = now.sample(sampler(filter::linear), float2(d.x, 292.0) / COVER, level(0)).rgb;
            float shine = saturate(1.0 - length(p - at + d.y * 0.3) / d.y);
            c.rgb = mix(c.rgb, bead + 0.35 * shine, smoothstep(1.0, -1.0, q) * smoothstep(386.0, 366.0, p.y));
        }
    }
    u.light += u.glowA * exp(-max(under, 0.0) / 9.0) * step(0.0, under) * (0.06 + 0.40 * u.beat + 0.7 * u.drop) * smoothstep(384.0, 330.0, p.y);
    u.light += u.glowA * 0.35 * shock(length(p - 150.0), u);
    c.rgb = popout(c.rgb, p, now, u);
    if (!is_null_texture(next)) c = paint(c, p, mix(-130.0, COVER, u.progress), next, drips, u);
    return c.rgb;
}

// ---- Record: a spinning picture disc. Its edge flares out with the sound, bass at the top.
float3 recordTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float3 bg = u.bg;
    float px = 0.75 / u.scale;
    float R = 116.0;
    float2 d = p - float2(150, 190);
    float r = length(d);
    float band = abs(atan2(d.x, -d.y)) / (TAU * 0.5) * float(COUNT - 1);
    int b = clamp(int(band), 0, COUNT - 2);
    float level = mix(drips[b].w, drips[b + 1].w, smoothstep(0.0, 1.0, band - float(b)));
    float flare = R + 2.0 + level * 30.0 * (1.0 - 0.15 * u.small);

    float cs = cos(u.spin), sn = sin(u.spin);
    float2 dir = float2(cs * d.x + sn * d.y, -sn * d.x + cs * d.y) / max(r, 0.001);
    // The flare is the outer band of the picture, stretched.
    float outer = r > R ? mix(R * 0.80, R * 0.98, (r - R) / max(flare - R, 1.0)) : r;
    float2 uv = dir * outer / (2.0 * R) + 0.5;
    float turn = fract(atan2(d.x, -d.y) / TAU + 1.0);
    float swap = is_null_texture(next) ? 0.0 : smoothstep(turn - 0.02, turn + 0.02, u.progress * 1.04 - 0.02);
    float3 art = mix(look(now, uv, bg), look(next, uv, bg), swap);

    float3 c = bg * (1.0 - 0.16 * smoothstep(flare + 12.0, flare - 2.0, length(d - float2(0, 4))));
    c = mix(c, art * 0.86, smoothstep(px, -px, r - flare));
    float3 disc = art;
    float grooves = smoothstep(40.0, 44.0, r) * smoothstep(R - 2.0, R - 6.0, r);
    disc *= 1.0 - grooves * 0.10 * (0.5 + 0.5 * cos(r * TAU / mix(3.6, 6.0, u.small)));
    float shine = pow(abs(dot(d / max(r, 0.001), normalize(float2(0.75, 0.66)))), 22.0);
    int ring = clamp(int((r - 40.0) / (R - 40.0) * float(COUNT)), 0, COUNT - 1);
    disc += grooves * shine * (0.10 + 0.22 * drips[ring].w);
    float wave = shock(r, u);
    disc += u.glowA * 0.5 * wave * grooves;
    u.light += u.glowA * (exp(-max(r - flare, 0.0) / 7.0) * step(flare - 1.0, r) * (0.05 + 0.75 * u.beat + 0.8 * u.drop) + 0.8 * wave);
    u.light += art * grooves * shine * drips[ring].w * 0.45 * step(r, R);
    disc *= 1.0 - 0.35 * smoothstep(1.2, 0.2, abs(r - 40.0));
    disc *= 1.0 - 0.45 * smoothstep(R - 3.0, R, r);
    c = mix(c, disc, smoothstep(px, -px, r - R));
    return mix(c, bg, smoothstep(px, -px, r - 5.0));
}

// ---- Water: the cover stands over a pool. Bass makes swell, treble makes ripples.
float3 waterTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float3 bg = u.bg;
    float low = (drips[0].w + drips[1].w + drips[2].w + drips[3].w) / 4.0;
    float mid = (drips[5].w + drips[6].w + drips[7].w + drips[8].w) / 4.0;
    float high = (drips[10].w + drips[11].w + drips[12].w + drips[13].w) / 4.0;
    float t = u.time;
    float splash = u.drop * 26.0 * sin(abs(p.x - 150.0) * 0.06 - u.since * 9.0) * exp(-abs(p.x - 150.0) / 120.0);
    float line = COVER - 3.0 - splash - 10.0 * u.kick * exp(-pow((p.x - 150.0) / 60.0, 2.0)) + low * 7.0 * sin(p.x * 0.028 + t * 1.7) + mid * 3.0 * sin(p.x * 0.075 - t * 2.6);
    float px = 0.75 / u.scale;
    float wet = smoothstep(-px, px, p.y - line);

    float depth = max(p.y - line, 0.0);
    float near = 1.0 / (1.0 + depth * 0.022);           // ripples look tighter far away
    float a = depth * 0.17 * near - t * 2.2 + sin(p.x * 0.018 + t * 0.6) * 1.6;
    float b = depth * 0.46 * near - t * 3.9 + sin(p.x * 0.050 - t) * 1.1;
    float c = depth * 1.05 * near + p.x * 0.05 - t * 6.5;
    float grow = saturate(depth / 22.0);
    float2 shift = grow * float2(low * 13.0 * sin(a) + mid * 7.0 * sin(b) + high * 3.0 * sin(c),
                                 low * 10.0 * cos(a) + mid * 5.0 * cos(b));
    float ring = sin(length(float2(p.x - 150.0, depth * 3.4)) * 0.16 - u.time * 9.0) * (u.kick * 5.0 + u.drop * 16.0) * grow;
    shift.x += ring;
    float2 at = wet > 0.0 ? float2(p.x + shift.x, line - depth * 1.7 + shift.y) : p;
    at.y = min(at.y, COVER);
    at = folded(at);

    float2 uv = at / COVER;
    float swap = is_null_texture(next) ? 0.0
        : smoothstep(-6.0, 6.0, u.progress * (COVER + 60.0) - 30.0 - at.y - 9.0 * sin(p.x * 0.05 + t * 3.0));
    float3 art = mix(look(now, uv, bg), look(next, uv, bg), swap);
    // The subject stands clear of the picture, and shows in the pool too.
    float3 dry = popout(art, at, now, u);
    if (wet <= 0.0) return dry;
    art = mix(art, dry, 0.8);
    u.light = 0;

    float glint = low * cos(a) * 0.5 + mid * cos(b) * 0.4 + high * cos(c) * 0.3;
    float3 pool = art * 0.88 + max(glint, 0.0) * grow * 0.42 + min(glint, 0.0) * grow * 0.16;
    float gone = smoothstep(26.0, REACH - 4.0, depth);
    pool = mix(pool, bg, gone);
    pool += 0.22 * smoothstep(2.2, 0.0, depth) * (1.0 - gone);
    u.light += (u.glowA * 0.6 + 0.4) * saturate(glint) * grow * (0.12 + 0.55 * u.beat + u.drop) * (1.0 - gone);
    u.light += u.glowA * smoothstep(3.0, 0.0, depth) * (0.05 + 0.6 * u.beat + u.drop);
    return mix(art, pool, wet);
}

// ---- Pixels: the cover breaks into tiles that stack up and tumble out with each band.
float3 pixelTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float3 bg = u.bg;
    p = folded(p);
    float T = COVER / float(COUNT);
    float px = 0.75 / u.scale;
    int2 cell = int2(floor(p / T));
    int col = clamp(cell.x, 0, COUNT - 1);
    bool below = cell.y >= COUNT;
    float level = drips[col].z;
    int row = below ? 2 * COUNT - 1 - cell.y : cell.y;    // tiles below mirror the ones above
    if (row < 0) return bg;

    float flip = 0.0;
    if (!is_null_texture(next)) {
        float when = fract(sin(dot(float2(col, row), float2(12.9898, 78.233))) * 43758.5453) * 0.7;
        flip = saturate((u.progress - when) / 0.3);
    }
    bool isNew = flip > 0.5;
    float3 tile = 0;
    for (int i = 0; i < 9; i++) {
        float2 uv = (float2(col, row) + (float2(i % 3, i / 3) + 0.5) / 3.0) / float(COUNT);
        tile += isNew ? look(next, uv, bg) : look(now, uv, bg);
    }
    tile /= 9.0;

    float3 base = below ? bg : (isNew ? look(next, p / COVER, bg) : look(now, p / COVER, bg));
    float away = below ? float(cell.y - COUNT) : float(COUNT - 1 - cell.y);
    float size = saturate(level * (below ? REACH / T : 6.0) - away);
    float ripple = shock(length(p - 150.0), u);
    if (!below) size = max(size, saturate(ripple * 1.5));
    if (!below) size = max(size, sin(flip * TAU * 0.5));
    float2 q = abs(p - (float2(cell) + 0.5) * T);
    float cover = smoothstep(px, -px, max(q.x, q.y) - (T * 0.5 * size - (below ? 0.8 : 0.0)));
    float2 inner = (p - float2(cell) * T) / T;
    tile *= 1.0 + 0.10 * (0.5 - inner.y);                 // slight bevel so tiles read as solid
    float on = size > 0.02 ? cover : 0.0;
    float hot = below ? saturate(1.0 - (level * REACH / T - away - 0.4) * 0.9) : 0.0;      // the tile at the tip is the bright one
    tile += u.glowA * hot * (0.10 + 0.55 * u.beat);
    u.light += (tile * 0.5 + u.glowA * 0.3) * on * (hot * (0.10 + 0.8 * u.beat) + ripple * 1.2) * smoothstep(388.0, 372.0, p.y);
    float3 c = mix(base, tile, on);
    return below ? c : popout(c, p, now, u);
}


// ---- Shared helpers for the newer looks.
float hash(float2 p) {
    p = fract(p * float2(0.1031, 0.1030) + 0.137);
    p += dot(p, p.yx + 33.33);
    return fract((p.x + p.y) * p.x * 7.13);
}
float2 hash2(float2 p) { return float2(hash(p), hash(p + 71.7)); }
float2 spun(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x + s * p.y, c * p.y - s * p.x); }
float2 mirrored(float2 uv) { return 1.0 - abs(fract(uv * 0.5) * 2.0 - 1.0); }
float bandAt(float x, constant float4 *drips) {          // x 0 is bass, 1 is treble
    float b = saturate(x) * float(COUNT - 1);
    int i = min(int(b), COUNT - 2);
    return mix(drips[i].w, drips[i + 1].w, smoothstep(0.0, 1.0, b - float(i)));
}
float3 cover(float2 uv, float swap, Art now, Art next, thread Scene &u) {
    float3 c = swap >= 1.0 ? 0.0 : look(now, uv, u.bg);
    if (swap > 0.0) c = mix(c, look(next, uv, u.bg), min(swap, 1.0));
    return pow(c, u.lift);                                // opens up dark art in the dark themes
}
float3 settle(float3 c, float2 p, float from, thread Scene &u) {   // calm area for the text
    u.light *= 1.0 - smoothstep(from, 386.0, p.y);
    return mix(c, u.bg, smoothstep(from, 386.0, p.y));
}

// ---- Ink: the cover is pigment in water. The middle holds; the edges curl away.
float3 inkTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 q = (p - float2(150, 172)) / 150.0;
    float2 q0 = q;
    float far = smoothstep(0.15, 1.15, length(q));
    float amp = far * (0.20 + 0.27 * u.low + 0.12 * u.beat + 0.40 * u.drop + 0.10 * u.build);
    for (int i = 1; i <= 6; i++) {
        float f = float(i);
        q += amp / f * sin(f * 2.1 * q.yx + float2(u.time * 0.55 + f * 1.3, f * 2.7 - u.time * 0.43));
    }
    q += 0.030 * u.high * far * sin(q.yx * 13.0 + u.time * 1.7);
    float box = max(abs(q.x), abs(q.y));
    float body = 1.0 - smoothstep(0.80, 1.06, box);
    float fringe = smoothstep(0.62, 0.92, box) * body;
    float swap = smoothstep(-0.15, 0.15, u.progress * 1.9 - 0.2 - length(q));
    float3 art = cover(mirrored(q * 0.5 + 0.5), u.progress > 0.0 ? swap : 0.0, now, next, u);
    art = mix(art, art * art * 1.25, fringe);             // pigment gathers at the rim
    float fold = dot(q - q0, normalize(float2(-0.6, -0.8)));
    art *= 1.0 + clamp(fold * 0.9, -0.35, 0.45) * far;
    float haze = exp(-max(box - 0.86, 0.0) * 5.0) * 0.30 * (1.0 - body);
    float3 c = mix(u.bg, mix(u.bg, art, 0.8), haze);
    c = mix(c, art, body);
    u.light += u.glowA * fringe * (0.04 + 0.45 * u.beat + 0.9 * u.drop) + u.glowB * haze * (0.10 + 0.5 * u.drop);
    float2 flat_ = (p - float2(150, 172)) / 300.0 * COVER + float2(150, 150);              // the subject holds still while everything runs
    c = popout(c, flat_, now, u);
    return settle(c, p, 345.0, u);
}

// ---- Lava: glass blobs bud off a pool and bend the cover as they rise.
float lavaField(float2 p, constant float4 *drips, thread Scene &u) {
    float d = 352.0 - 46.0 * u.drop * exp(-pow((p.x - 150.0) / 70.0, 2.0)) - 9.0 * u.low * sin(p.x * 0.03 + u.time * 1.6) - 5.0 * sin(p.x * 0.017 - u.time * 0.8) - p.y;
    for (int i = 0; i < 10; i++) {
        float2 h = hash2(float2(float(i) * 3.7 + 1.0, 5.1));
        float life = fract(h.x + u.travel * (0.035 + 0.045 * h.y) + float(i) * 0.37);
        float2 at = float2(150.0 + (252.0 + 2.0 * u.wide) * (fract(float(i) * 0.618 + 0.21) - 0.5) + 16.0 * sin(u.time * 0.5 + float(i) * 2.0),
                           400.0 - life * 470.0);
        float r = 13.0 + 13.0 * h.y + 19.0 * drips[i].z + 4.0 * u.small + 0.02 * u.wide + 12.0 * u.drop;
        float2 e = p - at;
        e.y *= 0.88 + 0.1 * sin(u.time * 1.1 + float(i));
        d = join(d, length(e) - r, 30.0);
    }
    return d;
}
float3 lavaTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float swap = u.progress;
    float3 back = 0;
    float turn = hash(floor(p * u.scale)) * TAU;
    for (int i = 0; i < 16; i++) {                        // soft, dim cover behind the glass
        float a = float(i) * 2.399 + turn, r = sqrt(float(i) + 0.5) * 9.0;
        back += cover(mirrored((p + float2(cos(a), sin(a)) * r) / COVER), swap, now, next, u);
    }
    back = back / 16.0 * 0.46;
    back = popout(back, p, now, u);
    u.light *= 0.4;
    back = settle(back, p, 230.0, u);

    float d = lavaField(p, drips, u);
    float2 e = float2(1.0, 0);
    float2 g = float2(lavaField(p + e.xy, drips, u) - d, lavaField(p + e.yx, drips, u) - d);
    g /= max(length(g), 0.001);
    float t = saturate(-d / 24.0), rim = 1.0 - t;
    float3 n = float3(g * rim, sqrt(max(1.0 - rim * rim, 0.0)));
    float2 bend = -n.xy * 46.0;
    float3 art;
    art.r = cover(mirrored((p + bend * 0.94) / COVER), swap, now, next, u).r;
    art.g = cover(mirrored((p + bend) / COVER), swap, now, next, u).g;
    art.b = cover(mirrored((p + bend * 1.06) / COVER), swap, now, next, u).b;
    float3 light = normalize(float3(-0.5, -0.65, 0.6));
    float lit = dot(n, light);
    float3 glass = art * (0.72 + 0.55 * saturate(lit)) + 0.05;
    glass += u.glowA * pow(rim, 2.5) * (0.35 + 0.5 * u.beat + 0.3 * u.all);
    glass += pow(saturate(lit), 34.0) * 0.75;
    glass += u.glowB * pow(saturate(dot(n, normalize(float3(0.6, 0.7, 0.35)))), 6.0) * 0.30;
    float3 hot = u.glowA * pow(rim, 3.0) * (0.10 + 0.8 * u.beat + u.drop) + pow(saturate(lit), 40.0) * 0.6;
    float3 kept = u.light;
    glass = settle(glass, p, 338.0, u);
    back += u.glowA * 0.16 * exp(-max(d, 0.0) / 13.0) * (0.5 + u.all) * smoothstep(386.0, 330.0, p.y);
    float px = 0.75 / u.scale, in = smoothstep(px, -px, d);
    u.light = mix(kept, hot * smoothstep(386.0, 340.0, p.y), in);
    return mix(back, glass, in);
}

// ---- Shatter: cracks run out from one point of impact. Shards pull apart on their
// own band, and light leaks through.
float2 shard(float2 cell, float spokes) { cell.x -= spokes * floor(cell.x / spokes); return hash2(cell); }   // joins up around the circle
float3 shatterTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float SPOKES = u.small > 0.5 ? 12.0 : 15.0;
    float2 d = p - float2(172, 128);
    float r = max(length(d), 1.0), wide = r * TAU / SPOKES;       // points per cell at this distance
    float2 g = float2((atan2(d.y, d.x) / TAU + 0.5) * SPOKES, log(r / 9.0) * SPOKES / TAU * 0.52);
    float2 n = floor(g), f = fract(g);
    float2 best = 0, id = 0;
    float near = 8.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 o = float2(i, j), way = o + 0.12 + 0.76 * shard(n + o, SPOKES) - f;
        float q = dot(way, way);
        if (q < near) { near = q; best = way; id = o; }
    }
    float edge = 8.0;
    float2 toward = 0;
    for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
        float2 o = id + float2(i, j), other = o + 0.12 + 0.76 * shard(n + o, SPOKES) - f, way = other - best;
        if (dot(way, way) > 0.0001) {
            float q = dot(0.5 * (best + other), normalize(way));
            if (q < edge) { edge = q; toward = normalize(way); }
        }
    }
    edge *= wide;                                          // now in points
    float2 cell = n + id, h = shard(cell + 9.3, SPOKES);
    float level = drips[int(h.x * 13.99)].z;
    float fall = saturate((p.y - 280.0) / 104.0);
    float gap = 0.35 + min(wide * 0.13, 4.2) * level * level + 1.0 * u.beat * saturate(wide / 30.0) + fall * fall * 30.0
        + (11.0 * u.drop + 2.0 * shock(r, u)) * saturate(wide / 40.0);
    float px = 0.8 / u.scale;

    float2 lean = h - 0.5, outward = d / r;
    float2 at = p - outward * level * level * 10.0 + lean * (5.0 + 42.0 * level + 60.0 * u.drop) * saturate(wide / 40.0) - outward * 26.0 * u.drop;
    float when = 0.75 * r / 330.0 + 0.15 * h.y;            // the new cover spreads from the impact
    float swap = u.progress > 0.0 ? step(when + 0.02, u.progress) : 0.0;
    float3 c = cover(mirrored(at / COVER), swap, now, next, u);
    c *= 1.0 + dot(lean, float2(-0.9, -1.1)) * (0.30 + 0.9 * level);
    c += 0.10 * level * saturate(dot(lean, float2(-1.6, -1.2)));
    float2 across = normalize(outward * toward.y + float2(-outward.y, outward.x) * toward.x);
    float facet = dot(across, normalize(float2(-0.6, -0.8)));
    float bevel = smoothstep(gap + 2.6, gap, edge);
    c = facet > 0.0 ? mix(c, float3(1), bevel * (0.18 + 0.5 * facet)) : c * (1.0 + bevel * facet * 0.6);

    float leak = exp(-r / 105.0) * (0.45 + 0.8 * u.beat + 0.5 * u.low) * (1.0 - fall);
    float3 behind = mix(mix(u.bg, float3(0.02), 0.75 * (1.0 - smoothstep(0.0, 0.5, fall))), u.glowA * 1.15, saturate(leak));
    float solid = smoothstep(gap - px, gap + px, edge);
    c = mix(behind, c, solid);
    c += u.glowA * 0.5 * exp(-r / (6.0 + 14.0 * u.beat)) * (0.4 + u.beat);
    u.light += u.glowA * (1.0 - solid) * saturate(leak) * (0.25 + 1.0 * u.beat + 1.6 * u.drop);
    u.light += u.glowA * exp(-r / 9.0) * (0.10 + 0.8 * u.beat) + (0.5 + 0.5 * u.glowB) * bevel * solid * saturate(facet) * (0.02 + 0.5 * u.hat + 0.5 * u.snare) * (1.0 - fall);
    c = popout(c, p, now, u);
    return settle(c, p, 368.0, u);
}

// ---- Glitch: tape damage. Rows tear on the kick and the colours come apart.
float3 glitchTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float tick = floor(u.time * 11.0);
    float row = floor(p.y / 6.0), slab = floor(p.y / 38.0 + hash(float2(tick, 4.0)));
    float level = bandAt(p.y / 388.0, drips);
    float push = u.beat * 34.0 + u.snare * 22.0 + level * level * 26.0 + u.drop * 120.0;
    float2 q = p;
    q.x += sin(p.y * 0.045 + u.time * 2.6) * level * 5.0;
    if (hash(float2(row, tick)) > 0.80 - 0.25 * u.beat) q.x += (hash(float2(row, tick + 9.0)) - 0.5) * push * 1.8;
    if (hash(float2(slab, tick * 0.5)) > 0.70) q.x += (hash(float2(slab, tick + 3.0)) - 0.5) * push;
    float2 block = floor(p / float2(34, 13));
    if (hash(block * 1.7 + tick * 0.37) > 0.972 - 0.10 * u.beat) q += (hash2(block + tick) - 0.5) * float2(130, 80);

    float below = saturate((p.y - COVER) / 84.0);
    if (p.y > COVER) q.y = COVER - 3.0 - (p.y - COVER) * 0.16 + (q.y - p.y);
    float split = 1.2 + 9.0 * u.beat + 6.0 * u.high + 16.0 * u.drop;
    float swap = u.progress > 0.0 ? step(hash(float2(row, 17.0)) * 0.8 + 0.1, u.progress) : 0.0;
    float3 c;
    c.r = cover(mirrored((q + float2(split, 0)) / COVER), swap, now, next, u).r;
    c.g = cover(mirrored(q / COVER), swap, now, next, u).g;
    c.b = cover(mirrored((q - float2(split, 0)) / COVER), swap, now, next, u).b;
    float grille = u.scale > 0.7 ? 1.0 : 0.0;
    c *= 1.0 - grille * 0.13 * (0.5 + 0.5 * cos(p.y * TAU / mix(3.0, 5.5, u.small)));
    c += (hash(p + tick) - 0.5) * 0.06;
    if (p.y < COVER) c = popout(c, folded(p + float2((q.x - p.x) * 0.35, 0)), now, u);
    u.light += c * c * (0.10 + 0.55 * u.beat + 0.8 * u.drop) * step(p.y, COVER);
    if (p.y > COVER) {                                    // the picture breaks up into dropped runs
        float runs = floor(p.x / (14.0 + 30.0 * hash(float2(row, 2.0))));
        float keep = hash(float2(runs, row) + floor(u.time * 7.0) * 0.61);
        float hold = saturate(0.25 + 0.95 * drips[clamp(int(p.x / COVER * float(COUNT)), 0, COUNT - 1)].z);
        bool on = keep * hold > below * 0.9;
        u.light += on ? c * (0.15 + 0.5 * u.kick) : 0.0;
        c = on ? c : u.bg;
    }
    return settle(c, p, 380.0, u);
}

// ---- Kaleido: the cover folded into a turning mandala that breathes with each band.
float3 kaleidoTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 d = (p - float2(150, 172)) / 150.0;
    float r = length(d);
    float level = bandAt(r * 0.72, drips);
    float seg = TAU / 12.0;
    float a = atan2(d.y, d.x) + u.spin / 16.0 + 0.25 * r * sin(u.travel * 0.4);
    a = abs(a - seg * floor(a / seg) - seg * 0.5);
    float2 q = r * (1.0 - 0.20 * level) * float2(cos(a), sin(a));
    q = q * (mix(0.95, 0.80, u.small) - 0.12 * u.beat - 0.35 * u.drop) + 0.30 * float2(sin(u.travel * 0.31), cos(u.travel * 0.23));
    q = abs(q) - 0.21;
    q = spun(q, 0.7 + 0.5 * sin(u.travel * 0.19));
    q = abs(q) - 0.10;
    float swap = u.progress > 0.0 ? smoothstep(-0.05, 0.05, u.progress * 1.8 - r - 0.05) : 0.0;
    float3 c = cover(mirrored(q * 1.25 + 0.5), swap, now, next, u);
    c *= 0.62 + 0.85 * level;
    float seam = min(abs(q.x), abs(q.y));
    float line = exp(-seam * mix(60.0, 38.0, u.small)), core = exp(-r * 6.5) * (0.25 + 1.1 * u.beat);
    c += u.glowB * 0.30 * line * level + u.glowA * core;
    u.light += u.glowB * line * level * (0.10 + 0.55 * u.snare + 0.4 * u.beat) + u.glowA * (0.45 * core + 1.0 * shock(r * 150.0, u)) + c * c * 0.10 * level;
    c *= 1.0 - 0.45 * smoothstep(0.75, 1.5, r);
    return settle(c, p, 316.0, u);
}

// ---- Infinity: the cover inside itself, forever, twisting as it comes at you.
float3 infinityTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 d = p - float2(150, 172);
    float phase = fract(u.travel * 0.55);
    float px = 0.75 / u.scale;
    float3 c = 0;
    float seen = 0.0, last = 1000.0, size = 1.0;
    float curl = 0.13 * sin(u.time * 0.21) + 0.07 * (u.low - 0.3);
    for (int j = 0; j < 18 && seen < 0.995; j++) {        // smallest first, so nearer to the centre is in front
        float e = float(j) - 12.0 + phase;
        float half_ = 158.0 * exp(e * mix(0.30, 0.38, u.small)) * (1.0 + 0.10 * drips[min(j, 13)].w);
        float2 q = spun(d, e * curl);
        float box = max(abs(q.x), abs(q.y)) - half_;
        float hit = smoothstep(px, -px, box) * (1.0 - seen);
        if (hit > 0.0) {
            float swap = u.progress > 0.0 ? step((e + 12.0) / 14.0, u.progress * 1.05) : 0.0;
            float3 art = cover(q / (2.0 * half_) + 0.5, swap, now, next, u);
            float depth = exp(min(e, 0.0) * 0.085);
            art = mix(u.glowA * 0.55, art, depth);
            art *= 1.0 - 0.62 * exp(-max(last, 0.0) / (size * 0.10 + 2.0));       // shadow of the one in front
            float frame = smoothstep(-0.018 * half_ - 1.2, 0.0, box), loud = drips[min(j, 13)].w;
            art += 0.30 * frame * (0.4 + loud);
            u.light += hit * frame * mix(u.glowA, u.glowB, fract((e + 12.0) * 0.25 + 0.1)) * (0.05 + 0.8 * loud * loud + 0.5 * u.beat + u.drop);
            c += hit * art;
            seen += hit;
        }
        last = box;
        size = half_;
    }
    c += u.bg * (1.0 - seen);
    u.light += u.glowA * exp(-length(d) / 16.0) * (0.10 + 0.7 * u.beat + 1.2 * u.build);
    c += u.glowA * exp(-length(d) / (13.0 + 20.0 * u.beat)) * (0.35 + 0.8 * u.beat);
    return settle(c, p, 318.0, u);
}

// ---- Planet: the cover wrapped on a world, with one ring for every band of sound.
float3 planetTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float base = mix(70.0, 77.0, u.small), R = base + 3.0 * u.low + 3.0 * u.beat;
    float2 o = p - float2(150, 178);
    float2 d = o / R;
    float r = length(d), px = 0.8 / u.scale;
    float3 light = normalize(float3(-0.62, -0.42, 0.62));

    float3 c = u.bg * (1.0 - 0.35 * smoothstep(300.0, 0.0, p.y));
    for (int k = 0; k < 2; k++) {                          // stars
        float gridSize = k == 0 ? 11.0 : 19.0;
        float2 g = (p + float2(u.travel * (k == 0 ? 1.2 : 2.6), 0)) / gridSize, cell = floor(g);
        float h = hash(cell + float(k) * 40.0);
        if (h > 0.91) {
            float2 at = 0.2 + 0.6 * hash2(cell + 3.0);
            float sparkle = 0.30 + 0.9 * drips[int(fract(h * 91.0) * 13.99)].w;
            c += mix(float3(1), u.glowB, 0.35) * sparkle * smoothstep(1.3 + 0.4 / u.scale, 0.0, length(fract(g) - at) * gridSize);
        }
    }
    float air = max(r - 1.0, 0.0);
    float facing = 0.55 + 0.45 * dot(d / max(r, 0.001), normalize(light.xy));
    c += u.glowA * (exp(-air * 9.0) * 0.55 + exp(-air * 2.6) * 0.20) * facing * (0.55 + 0.6 * u.low + 0.6 * u.beat);

    // Rings lie in a tilted plane through the centre.
    float3 axis = normalize(float3(0.26, 0.90, 0.36));
    float2 w = o / (base * (1.0 + 0.45 * u.drop + 0.02 * u.kick));               // a drop throws the rings outward
    float3 q = float3(w, -(axis.x * w.x + axis.y * w.y) / axis.z);
    float out = length(q), t = (out - 1.32) / 0.76;
    float3 ring = 0;
    float ringOn = 0.0;
    if (t > 0.0 && t < 1.0) {
        int bands = u.small > 0.5 ? 7 : COUNT;
        int b = clamp(int(t * float(bands)), 0, bands - 1) * (COUNT / bands);
        float within = fract(t * float(bands));
        float3 side = normalize(cross(axis, float3(0, 0, 1))), front = cross(side, axis);
        float turn = atan2(dot(q, side), dot(q, front));
        float level = drips[b].w;
        float swap = u.progress > 0.0 ? step(fract(turn / TAU + 1.0), u.progress) : 0.0;
        ring = cover(mirrored(float2((turn + u.spin / 8.0) / (TAU * 0.25), t)), swap, now, next, u);
        ring = mix(ring, u.glowB, 0.18) * (0.30 + 1.5 * level) + u.glowA * level * level * 0.30;
        float grain = hash(float2(floor((turn + u.spin / 8.0) * 70.0), float(b) + floor(within * 3.0)));
        ringOn = smoothstep(0.0, 0.22, within) * smoothstep(1.0, 0.78, within) * (0.50 + 0.35 * grain + 0.3 * level);
        float along = dot(q, light);
        ring += u.glowA * 0.7 * u.drop;
        if (along < 0.0) ring *= mix(1.0, 0.16, smoothstep(1.06, 0.94, length(q - light * along)));
    }
    float3 sparkle = c * saturate(max(c.r, c.b) * 1.4 - 0.55);                       // the brightest stars glow
    u.light += sparkle * (0.15 + 0.7 * u.hat) + u.glowA * exp(-air * 7.0) * facing * (0.10 + 0.55 * u.beat + u.drop) * step(1.0, r);
    float3 ringLight = ring * ring * (0.30 + 0.9 * u.beat + 1.4 * u.drop) * saturate(ringOn);
    if (q.z <= 0.0) { c = mix(c, ring, saturate(ringOn)); u.light += ringLight; }
    float ball = smoothstep(px / R, -px / R, r - 1.0);
    if (ball > 0.0) {
        float3 n = float3(d, sqrt(max(1.0 - r * r, 0.0)));
        float3 m = n;
        m.xy = spun(m.xy, -0.28);
        float lon = atan2(m.x, m.z) + u.spin / 8.0, lat = asin(clamp(m.y, -1.0, 1.0));
        float swap = u.progress > 0.0 ? smoothstep(-0.06, 0.06, u.progress * 2.3 - 1.15 - m.y) : 0.0;
        float3 land = cover(mirrored(float2(lon / (TAU * 0.5) + 0.5, lat / (TAU * 0.5) * 1.15 + 0.5)), swap, now, next, u);
        float sun = dot(n, light);
        float3 s = land * (0.05 + 1.25 * smoothstep(-0.12, 0.95, sun));
        s += u.glowA * pow(1.0 - n.z, 3.2) * (0.25 + 0.9 * saturate(sun + 0.3)) * (0.8 + 0.6 * u.beat);
        s += 0.22 * pow(saturate(dot(n, normalize(light + float3(0, 0, 1)))), 40.0);
        c = mix(c, s, ball);
        u.light = mix(u.light, u.glowA * pow(1.0 - n.z, 4.0) * saturate(sun + 0.3) * (0.15 + 0.7 * u.beat), ball);
    }
    if (q.z > 0.0) { c = mix(c, ring, saturate(ringOn)); u.light += ringLight; }
    return settle(c, p, 330.0, u);
}

// ---- City: every patch of the cover is a tower, and the skyline is the spectrum.
float4 tower(int2 cell, int BLOCKS, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 at = float2(cell) + 0.5;
    float2 uv = (at + float(BLOCKS / 2)) / float(BLOCKS);
    float h = hash(at + 31.0), flip = 0.0;
    if (u.progress > 0.0) flip = saturate((u.progress - h * 0.55 - 0.02) / 0.42);
    float3 c = cover(uv, flip > 0.5 ? 1.0 : 0.0, now, next, u);
    float level = mix(bandAt(length(at) / (0.66 * float(BLOCKS)), drips), drips[int(h * 13.99)].z, 0.62);
    float tall = 0.35 + 1.0 * dot(c, float3(0.3, 0.59, 0.11)) + 7.6 * pow(level, 1.45) * (1.15 - length(at) / 15.0) + 0.6 * u.beat * (1.0 - length(at) / 12.0)
        + 3.0 * u.drop * exp(-pow((length(at) - u.since * 13.0) / 1.8, 2.0));                // a wave of height runs out from the middle
    return float4(c, min(tall * float(BLOCKS) / 16.0, 7.4) * (1.0 - 0.94 * sin(flip * TAU * 0.5)));
}
float3 cityTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    int BLOCKS = u.small > 0.5 ? 12 : 16;                 // fewer, bigger towers when there's less room
    float2 s = (p - float2(150, 188)) / 150.0 * float(BLOCKS) / 16.0;
    float turn = u.spin / 16.0 + 0.6;
    float3 eye = float3(sin(turn) * 16.5, 12.5, cos(turn) * 16.5) * (1.0 - 0.04 * u.kick - 0.02 * u.drop);
    float3 fwd = normalize(float3(0, 1.3, 0) - eye), right = normalize(cross(fwd, float3(0, 1, 0))), up = cross(right, fwd);
    float3 ray = normalize(fwd * 1.74 + right * s.x - up * s.y);

    float3 sky = u.bg + u.glowA * 0.42 * exp(-dot(s, s) * 1.7) * (0.4 + 0.8 * u.low + 0.5 * u.beat);
    float H = float(BLOCKS / 2);
    float3 inv = 1.0 / ray;
    float3 a = (float3(-H, 0, -H) - eye) * inv, b = (float3(H, 7.5, H) - eye) * inv;
    float3 lo = min(a, b), hi = max(a, b);
    float t = max(max(lo.x, lo.y), lo.z), end = min(min(hi.x, hi.y), hi.z);
    if (t >= end) return settle(sky, p, 330.0, u);
    int axis = lo.x > lo.z ? 0 : 1;
    float3 at = eye + ray * (t + 0.0005);
    int2 cell = clamp(int2(floor(at.xz)), -BLOCKS / 2, BLOCKS / 2 - 1), dir = int2(sign(ray.xz));
    float2 delta = abs(inv.xz), nextT = (float2(cell) + max(float2(dir), 0.0) - eye.xz) * inv.xz;
    float3 c = sky;
    for (int i = 0; i < 2 * BLOCKS + 2; i++) {
        if (cell.x < -BLOCKS / 2 || cell.y < -BLOCKS / 2 || cell.x >= BLOCKS / 2 || cell.y >= BLOCKS / 2) break;
        float4 block = tower(cell, BLOCKS, now, next, drips, u);
        float leave = min(nextT.x, nextT.y);
        float yIn = eye.y + ray.y * t, yOut = eye.y + ray.y * leave;
        if (yIn < block.w) {                               // wall
            float3 hit = eye + ray * t;
            float along = fract(axis == 0 ? hit.z : hit.x);
            float up01 = saturate(yIn / max(block.w, 0.01));
            c = (block.rgb * 1.25 + 0.035) * (axis == 0 ? 0.74 : 0.46) * mix(0.35, 1.0, up01);
            float3 street = u.glowB * 0.30 * pow(1.0 - up01, 2.0) * (0.35 + u.low + 0.6 * u.beat);
            c += street;
            u.light += street * (0.25 + 0.8 * u.beat);           // light from the street
            c *= 0.75 + 0.25 * smoothstep(0.0, 0.08, min(along, 1.0 - along));
            break;
        }
        if (yOut < block.w) {                              // roof
            float3 hit = eye + ray * ((block.w - eye.y) * inv.y);
            float2 f = abs(fract(hit.xz) - 0.5);
            float rim = smoothstep(0.38, 0.47, max(f.x, f.y));
            float lift = saturate(block.w / 6.0);
            c = block.rgb * (1.10 + 0.75 * lift) + 0.03 + u.glowA * 0.16 * lift * lift;
            c = mix(c, c * 1.2 + u.glowA * (0.12 + 0.60 * lift), rim);
            u.light += (u.glowA * (0.4 + rim) + block.rgb * 0.5) * lift * lift * (0.12 + 0.7 * u.beat + u.drop);
            break;
        }
        if (nextT.x < nextT.y) { t = nextT.x; nextT.x += delta.x; cell.x += dir.x; axis = 0; }
        else { t = nextT.y; nextT.y += delta.y; cell.y += dir.y; axis = 1; }
    }
    float fog = smoothstep(16.0, 34.0, t);
    u.light *= 1.0 - fog * 0.5;
    return settle(mix(c, sky, fog * 0.35), p, 345.0, u);
}

// ---- Swarm: the specks themselves are drawn in Overlay.metal. This is the dim haze behind them.
float3 swarmTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float r = length(p - float2(150, 160));
    float3 c = u.bg * (0.55 + 0.45 * smoothstep(0.0, 260.0, r));
    c += (u.glowA * 0.10 * (1.0 + u.beat) + u.glowB * 0.05) * exp(-r * r / 14000.0);
    u.light += u.glowA * (0.03 + 0.10 * u.beat) * exp(-r * r / 9000.0) + u.glowA * 0.5 * shock(r, u);
    int2 cell = int2(floor((p - float2(-210, -60)) / 15.0));              // matches placeSwarm
    if (any(cell < 0) || cell.x >= 48 || cell.y >= 32) return settle(c, p, 340.0, u);
    uint base = uint(cell.y * 48 + cell.x) * 392;
    float edge = 0.7 / u.scale;
    for (uint s = 0; s < 12; s++) {
        uint some = u.bins[base + s];
        while (some) {
            uint word = s * 32 + ctz(some), bits = u.bins[base + 12 + word];
            some &= some - 1;
            while (bits) {
                Speck k = u.specks[word * 32 + ctz(bits)];
                bits &= bits - 1;
                float m = smoothstep(k.at.z + edge, max(k.at.z * 0.7 - edge, 0.0), length(p - k.at.xy));
                c = mix(c, k.colour.rgb, m);
                u.light += k.colour.rgb * m * k.at.w;
            }
        }
    }
    return settle(c, p, 340.0, u);
}

// ---- Warp: flying through stars made of the cover, towards a window ringed by the sound.
float3 warpTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 d = p - float2(150, 160);
    float r = length(d), a = atan2(d.y, d.x), px = 0.8 / u.scale;
    float3 c = u.bg * 0.55 * (1.0 - 0.5 * exp(-r / 60.0));
    float R = 62.0 + 7.0 * u.low + 5.0 * u.kick + 12.0 * u.drop, rush = 0.25 + 0.5 * u.all + 1.2 * u.beat + 3.0 * u.drop + 1.5 * u.build;
    for (int layer = 0; layer < 3; layer++) {
        float lanes = mix(38.0, 28.0, u.small) + 26.0 * float(layer), lane = (a / TAU + 0.5 + 0.013 * u.time * float(layer + 1)) * lanes, id = fmod(floor(lane), lanes);
        float h = hash(float2(id, float(layer) + 3.0)), h2 = hash(float2(id, float(layer) + 40.0));
        float t = fract(h2 + u.travel * (0.30 + 0.45 * h)), at = R * 0.7 + t * t * (330.0 + u.wide), len = (5.0 + 60.0 * rush) * t;
        float across = abs(fract(lane) - 0.5) * TAU * r / lanes, thick = 0.5 + 1.7 * t;
        float m = smoothstep(thick + px, thick * 0.3, across) * smoothstep(at + 2.0, at, r) * smoothstep(at - len, at, r) * smoothstep(0.0, 0.15, t);
        if (m > 0.001) {
            float2 uv = 0.5 + 0.46 * float2(cos(h * 40.0), sin(h * 40.0)) * sqrt(h2);
            float3 star = cover(uv, step(h, u.progress), now, next, u);
            star = star / max(max(star.r, max(star.g, star.b)), 0.25) * 0.8 + 0.25;
            c += star * m * (0.7 + t);
            u.light += star * m * (0.25 + 0.6 * u.beat + u.drop);
        }
    }
    // The sound as a ring of bars, bass at the bottom.
    float bars = mix(56.0, 40.0, u.small), bar = (a / TAU + 0.5) * bars, n = floor(bar), up = abs(fract(n / bars + 0.25) * 2.0 - 1.0);
    float level = bandAt(up, drips), tall = 4.0 + 40.0 * level * level + 8.0 * u.beat;
    float across = abs(fract(bar) - 0.5) * TAU * r / bars, wide = 0.30 * TAU * (R + 5.0) / bars;
    float m = smoothstep(px, -px, across - wide) * smoothstep(px, -px, abs(r - R - 6.0 - tall * 0.5) - tall * 0.5);
    float3 hue = mix(u.glowA, u.glowB, up);
    c = mix(c, hue * (0.8 + 0.4 * level), m);
    u.light += hue * m * (0.10 + 0.9 * level * level + 0.5 * u.beat);
    // The window.
    float in = smoothstep(px, -px, r - R);
    if (in > 0.0) {
        float q = r / R, bulge = mix(1.0, 0.72, sqrt(max(1.0 - q * q, 0.0)) * (0.35 + 0.65 * u.beat));
        float2 uv = 0.5 + d / R * 0.5 * bulge;
        float3 art = cover(uv, smoothstep(0.0, 1.0, u.progress * 1.6 - q * 0.6), now, next, u);
        art += u.glowA * 0.5 * pow(q, 8.0) * (0.4 + u.beat);
        c = mix(c, art, in);
        u.light = mix(u.light, u.glowA * pow(q, 10.0) * (0.3 + u.beat), in);
    }
    u.light += u.glowA * exp(-abs(r - R) / 5.0) * (0.10 + 0.4 * u.beat);
    return settle(c, p, 340.0, u);
}

// ---- Chrome: blobs of liquid metal that throw the cover back at you.
float chromeShape(float3 q, constant float4 *drips, thread Scene &u) {
    float d = length(q - float3(0.10 * sin(u.time * 0.6), 0.06 * sin(u.time * 0.8), 0)) - 0.50 - 0.09 * u.low - 0.05 * u.beat;
    for (int i = 0; i < 5; i++) {
        float f = float(i), t = u.time * (0.35 + 0.07 * f) + f * 1.257 + u.travel * 0.4, level = drips[i * 3].w;
        float far = 0.58 + 0.34 * level + 0.50 * u.drop;
        float3 at = float3(cos(t) * far, sin(t * 1.13 + f) * far * 0.92, 0.35 * sin(t * 0.9 + f * 2.0));
        d = join(d, length(q - at) - (0.13 + 0.03 * f * 0.5 + 0.15 * level), 0.42);
    }
    return d + 0.006 * sin(q.x * 9.0 + u.time * 3.0) * sin(q.y * 8.0 - u.time * 2.3) * (0.3 + 1.0 * u.mid + 1.6 * u.kick);
}
float3 room(float3 r, thread Scene &u, Art now, Art next) {              // what the metal reflects
    float2 uv = mirrored(0.5 + r.xy * float2(0.52, 0.52) / (0.75 + 0.45 * abs(r.z)));
    float3 c = cover(uv, u.progress, now, next, u);
    float strip = smoothstep(0.10, 0.02, abs(r.y + 0.62 + 0.08 * sin(r.x * 3.0))) + 0.6 * smoothstep(0.05, 0.0, abs(r.y - 0.45));   // studio lights
    return c * 1.15 + strip * (0.7 + 0.5 * u.beat) * mix(float3(1), u.glowA, 0.25);
}
float3 chromeTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 s = (p - float2(150, 166)) / 142.0;
    float3 from = float3(s, 2.4), dir = normalize(float3(s * 0.12, -1.0));
    float r = length(s);
    float3 c = u.bg * (0.7 + 0.3 * r) + mix(u.glowA, u.glowB, saturate(0.5 + s.y * 0.5)) * 0.16 * exp(-r * r * 1.1) * (0.8 + u.beat);
    float t = 0.9, d = 1.0, close = 1.0;
    for (int i = 0; i < 34 && t < 4.2; i++) {
        d = chromeShape(from + dir * t, drips, u);
        close = min(close, d);
        if (d < 0.004) break;
        t += d * 0.85;
    }
    if (d < 0.02) {
        float3 q = from + dir * t;
        float2 e = float2(0.006, 0);
        float3 n = normalize(float3(chromeShape(q + e.xyy, drips, u) - d, chromeShape(q + e.yxy, drips, u) - d, chromeShape(q + e.yyx, drips, u) - d));
        float3 m = room(reflect(dir, n), u, now, next);
        float rim = pow(1.0 - saturate(-dot(dir, n)), 3.0);
        m = mix(m, u.glowA * 1.2, rim * (0.35 + 0.5 * u.beat));
        float shine = pow(saturate(dot(reflect(dir, n), normalize(float3(-0.45, -0.75, 0.6)))), 40.0);
        c = m + shine;
        u.light += shine * 0.7 + u.glowA * rim * (0.10 + 0.6 * u.beat + u.drop) + m * m * 0.06;
    } else {
        u.light += u.glowA * exp(-close * 9.0) * (0.06 + 0.35 * u.beat + 0.6 * u.drop);
    }
    return settle(c, p, 338.0, u);
}

// ---- Neon: the cover's outlines bent into glowing tubes on a dark brick wall.
float3 neonTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 q = p;
    float wet = smoothstep(292.0, 296.0, p.y);
    if (p.y > 294.0) q = float2(p.x + 5.0 * sin(p.y * 0.35 + u.time * 2.6) * (0.4 + u.low), 588.0 - p.y);     // a wet street below
    float2 o = folded(q);
    float e = mix(1.5, 2.1, u.small);
    float swap = smoothstep(-20.0, 20.0, u.progress * 380.0 - 40.0 - o.x);
    #define L(x, y) dot(cover((o + float2(x, y) * e) / COVER, swap, now, next, u), float3(0.3, 0.59, 0.11))
    float a = L(-1, -1), b = L(0, -1), c0 = L(1, -1), d = L(-1, 0), f = L(1, 0), g = L(-1, 1), h = L(0, 1), k = L(1, 1);
    #undef L
    float2 slope = float2(c0 + 2.0 * f + k - a - 2.0 * d - g, g + 2.0 * h + k - a - 2.0 * b - c0);
    float tube = smoothstep(0.34, 1.05, length(slope));
    float3 art = cover(o / COVER, swap, now, next, u);
    float r = length(q - float2(150, 150));
    float band = drips[int(fract(q.y / 300.0 * 0.999) * 14.0)].w;
    float sweep = exp(-pow((r - u.sinceKick * 520.0) / 30.0, 2.0)) * exp(-u.sinceKick * 2.0);        // each kick runs outward along the tubes
    float buzz = 0.86 + 0.14 * step(0.08, hash(float2(floor(q.y / 40.0), floor(u.time * 14.0))));
    float3 hue = mix(u.glowA, u.glowB, 0.5 + 0.5 * sin(q.x * 0.016 + q.y * 0.011 + u.time * 0.9));
    hue = mix(hue, art / max(max(art.r, max(art.g, art.b)), 0.2), 0.45);
    float power = (0.42 + 0.75 * band + 0.35 * u.beat + 1.4 * sweep + 0.8 * u.drop) * buzz;
    // Bricks, lit by the sign.
    float2 brick = q / float2(27.0, 11.5);
    brick.x += 0.5 * fmod(floor(brick.y), 2.0);
    float2 in = abs(fract(brick) - 0.5);
    float mortar = max(smoothstep(0.455, 0.49, in.x), smoothstep(0.40, 0.46, in.y)), rough = hash(floor(brick));
    float3 wall = (u.bg * 0.55 + 0.012) * (0.75 + 0.5 * rough) * (1.0 - 0.5 * mortar);
    wall += (art * 0.10 + hue * 0.035 * power) * (1.0 - 0.6 * mortar);
    float3 c = mix(wall, mix(hue * 1.1, float3(1), 0.35 + 0.35 * saturate(power - 0.6)), tube * saturate(0.35 + power * 0.6));
    u.light += hue * tube * power * 0.75;
    float dim = mix(1.0, 0.42 * smoothstep(388.0, 296.0, p.y), wet);
    u.light *= dim;
    c = mix(c, u.bg * 0.6 + c * dim, wet);
    c += u.glowA * 0.10 * exp(-abs(p.y - 294.0) / 3.0) * (0.4 + u.beat);
    return settle(c, p, 338.0, u);
}

// ---- Rave: the cover on a wall of lights, beams overhead, and a crowd that jumps on the kick.
float3 raveTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float3 c = u.bg * 0.45, haze = 0.0;
    // Beams from a rig above the stage, snapping to a new pose each turn.
    float pose = u.turns, move = smoothstep(0.0, 0.22, u.sinceTurn);
    for (int i = 0; i < 9; i++) {
        float f = float(i) - 4.0, level = drips[(i * 5) % 14].w;
        float2 from = float2(150.0 + f * (30.0 + u.wide * 0.22), -6.0), d = p - from;
        float old = (hash(float2(i, pose - 1.0)) - 0.5) * 1.7, new_ = (hash(float2(i, pose)) - 0.5) * 1.7;
        float lean = mix(old, new_, move) + 0.16 * sin(u.time * 0.9 + f);
        float2 way = float2(sin(lean), cos(lean));
        float along = dot(d, way), off = abs(d.x * way.y - d.y * way.x), thick = 2.0 + along * 0.050;
        float beam = exp(-pow(off / thick, 2.0)) * smoothstep(0.0, 10.0, along) * exp(-along * 0.0042);
        haze += mix(u.glowA, u.glowB, float(i % 2)) * beam * (0.10 + 0.60 * level * level + 0.20 * u.beat + 0.7 * u.drop);
    }
    // The screen, made of dots.
    float2 q = p - float2(150, 146), half_ = float2(96, 96) * (1.0 + 0.015 * u.kick);
    float box = max(abs(q.x) - half_.x, abs(q.y) - half_.y), px = 0.8 / u.scale;
    float pitch = mix(3.6, 5.6, u.small);
    float2 cell = floor(q / pitch), uv = ((cell + 0.5) * pitch / half_) * 0.5 + 0.5;
    float swap = is_null_texture(next) ? 0.0 : step(hash(cell), u.progress * 1.1 - 0.05);
    float3 art = mix(cover(uv, 0.0, now, next, u), cover(uv, 1.0, now, next, u), swap);
    float dot_ = smoothstep(0.52, 0.30, length(fract(q / pitch) - 0.5));
    float on = 0.90 + 0.18 * u.beat, scan = 0.5 * exp(-pow((uv.y - fract(u.travel * 0.6)) * 9.0, 2.0)) * u.all;
    float3 wall = art * (0.42 + 0.85 * dot_) * on + art * scan;
    float in = smoothstep(px, -px, box);
    c = mix(c + haze * 0.75, wall + haze * 0.30, in);
    u.light += haze * mix(0.30, 0.10, in) + art * art * in * dot_ * (0.18 + 0.24 * u.beat + 0.5 * u.drop);
    c += u.glowA * 0.5 * exp(-abs(box) / 1.5) * (0.35 + u.beat);
    u.light += u.glowA * exp(-abs(box) / 3.0) * (0.10 + 0.6 * u.beat);
    // The floor catches the screen's light.
    float floor_ = smoothstep(246.0, 262.0, p.y);
    float3 pool = cover(float2(saturate(uv.x), 0.92 - 0.5 * saturate((p.y - 246.0) / 120.0)), step(0.5, u.progress), now, next, u);
    c = mix(c, u.bg * 0.4 + pool * 0.22 * exp(-(p.y - 250.0) / 60.0) + haze * 0.3, floor_);
    // The crowd, three rows deep. Arms go up when it drops.
    for (int row = 0; row < 3; row++) {
        float f = float(row), w = 25.0 + 7.0 * f, x = p.x / w + f * 0.37 + 40.0, id = floor(x), r = hash(float2(id, f));
        float jump = (5.0 + 4.0 * f) * (u.kick * (0.5 + 0.8 * r) + 0.35 * u.beat) + 16.0 * u.drop * r + 1.5 * sin(u.time * 2.0 + r * 9.0);
        float top = 286.0 + 21.0 * f + 9.0 * r - jump;
        float2 h = float2((fract(x) - 0.5) * w, p.y - top);
        float person = min(length(h * float2(1.0, 0.86)) - 0.24 * w, max(abs(h.x) - 0.40 * w + 5.0 * smoothstep(16.0, 5.0, h.y), 0.30 * w - h.y));
        float up = saturate(u.drop * 1.6 + u.build * 0.9 + step(0.72, r) * (0.55 + 0.5 * u.beat));
        for (int s = -1; s <= 1; s += 2) {                               // arms
            float2 hand = float2(float(s) * (0.30 + 0.10 * r) * w + 2.5 * sin(u.time * 5.0 + r * 20.0), -0.95 * w * up + 0.45 * w), arm = float2(float(s) * 0.33 * w, 0.50 * w);
            float2 v = hand - arm, z = h - arm;
            person = min(person, length(z - v * saturate(dot(z, v) / max(dot(v, v), 1.0))) - 0.065 * w);
        }
        float body_ = smoothstep(px, -px, person), edge = smoothstep(4.0, 0.0, abs(person)) * smoothstep(8.0, -10.0, h.y);
        float3 dark = u.bg * (0.30 - 0.08 * f) + mix(u.glowA, u.glowB, r) * edge * (0.16 + 0.5 * u.beat) * (1.0 - 0.25 * f);
        c = mix(c, dark, body_);
        u.light = mix(u.light, u.glowA * edge * 0.12 * u.beat, body_);
    }
    return settle(c, p, 336.0, u);
}

// ---- Flip: a wall of tiles that turn over in a wave on the beat, from full colour to two-tone and back.
float3 flipTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float n = mix(14.0, 11.0, u.small), T = COVER / n;
    float2 q = p + float2(T * 40.0, 0), cell = floor(q / T), f = fract(q / T) - 0.5, at = (cell + 0.5) * T - float2(T * 40.0, 0);
    float2 middle = float2(150, 150) + (hash2(float2(u.turns, 5.0)) - 0.5) * 260.0;
    float wait = length(at - middle) / 900.0, h = hash(cell);
    float over = saturate((u.sinceTurn - wait) / 0.34);
    over = over * over * (3.0 - 2.0 * over);
    float side = fmod(u.turns, 2.0);                                     // which face was showing before this turn, and after
    float level = bandAt(saturate(at.x / COVER), drips);
    float below = saturate((at.y - COVER) / T + 0.5);                    // tiles under the cover rise up out of the dark with the sound
    float shown = below > 0.0 ? smoothstep(0.0, 0.25, level * REACH / T - (at.y - COVER) / T) : 1.0;
    float turn = over * 3.14159 + (1.0 - shown) * 1.5 + 0.35 * level * sin(u.time * 3.0 + h * 9.0) * u.high;
    float face = cos(turn), thin = max(abs(face), 0.02);
    float2 g = float2(f.x / (1.0 + 0.10 * sin(turn) * f.y * 2.0), f.y / thin);
    float px = 1.0 / (T * u.scale), edge = max(abs(g.x), abs(g.y) * 1.0);
    float in = smoothstep(px, -px, abs(g.x) - 0.465) * smoothstep(px / thin, -px / thin, abs(g.y) - 0.465);
    float2 uv = folded(at + float2(g.x, g.y) * T) / COVER;
    uv.y = 1.0 - abs(1.0 - uv.y);
    float swap = is_null_texture(next) ? 0.0 : step(h * 0.5 + at.y / COVER * 0.5, u.progress * 1.05);
    float3 art = cover(uv, swap, now, next, u);
    float light = dot(art, float3(0.3, 0.59, 0.11));
    float3 two = mix(u.bg * 0.5, light < 0.5 ? mix(u.glowB * 0.55, u.glowA, light * 2.0) : mix(u.glowA, float3(1), light * 2.0 - 1.0), smoothstep(0.02, 0.35, light));
    bool isTwo = (face > 0.0) == (side > 0.5);
    float3 tile = isTwo ? two : art;
    tile *= 0.62 + 0.38 * abs(face) + 0.25 * sin(turn) * (over < 1.0 ? 1.0 : 0.0);
    tile += 0.10 * smoothstep(0.40, 0.46, edge) * (f.y < 0.0 ? 1.0 : -0.6);
    float moving = 4.0 * over * (1.0 - over);
    tile += u.glowA * moving * 0.22;
    float3 c = mix(u.bg * 0.45, tile, in);
    u.light += in * (tile * moving * 0.35 + (isTwo ? two : art) * (0.05 + 0.12 * u.beat * light + 0.5 * u.drop * light)) + (1.0 - in) * u.glowA * moving * 0.6;
    return settle(c, p, 346.0, u);
}

// ---- Cube: a puzzle cube with the cover on every side. A layer twists on each beat.
float3 cubeTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 s = (p - float2(150, 172)) / 150.0;
    float r = length(s);
    float3 c = u.bg * (0.75 + 0.25 * r) + mix(u.glowB, u.glowA, saturate(0.5 - s.y)) * 0.15 * exp(-r * r * 1.4) * (0.8 + u.beat);
    for (int k = 0; k < 3; k++) {                                        // square rings thrown outward by the kick
        float at = fract(u.travel * 0.30 + float(k) / 3.0), d = max(abs(s.x), abs(s.y)) - at * 1.9;
        float m = smoothstep(0.012, 0.0, abs(d)) * (1.0 - at) * smoothstep(0.0, 0.3, at);
        c += u.glowA * m * 0.35; u.light += u.glowA * m * (0.15 + 0.6 * u.beat);
    }
    float yaw = 0.62 + 0.22 * sin(u.time * 0.45), pitch = 0.52 + 0.10 * sin(u.time * 0.37 + 1.0) + 0.05 * u.kick;
    float cy = cos(yaw), sy = sin(yaw), cx = cos(pitch), sx = sin(pitch);
    float3 right = float3(cy, 0, -sy), up = float3(-sy * sx, cx, -cy * sx), back = float3(sy * cx, sx, cy * cx);
    float3 eye = back * 9.0, dir = normalize(right * s.x * 2.55 - up * s.y * 2.55 - back * 8.0);

    // Pick the layer and how far it goes. Layers whose cap can be seen go all the way round, so the picture always lines up again.
    float h = hash(float2(u.turns, 7.0));
    int axis = h < 0.5 ? 1 : 0, layer = int(hash(float2(u.turns, 19.0)) * 2.999) - 1;
    bool isCap = axis == 1 ? layer == 1 : layer == 1;
    float go = saturate(u.sinceTurn / (isCap ? 0.62 : 0.40));
    go = 1.0 - pow(1.0 - go, 3.0);
    float twist = go * (isCap ? TAU : TAU * 0.25);
    float apart = 0.02 + 0.05 * u.kick + 0.55 * u.drop + 0.05 * u.build;
    float best = 1e6;
    float3 hitAt = 0, hitN = 0, worldN = 0;
    for (int i = -1; i <= 1; i++) {
        float a = i == layer ? twist : 0.0, ca = cos(a), sa = sin(a);
        float3 e = eye, d = dir, middle = 0;
        // Into the layer's own frame.
        if (axis == 1) { e = float3(ca * e.x - sa * e.z, e.y, sa * e.x + ca * e.z); d = float3(ca * d.x - sa * d.z, d.y, sa * d.x + ca * d.z); middle.y = float(i) * (1.0 + apart); }
        else { e = float3(e.x, ca * e.y - sa * e.z, sa * e.y + ca * e.z); d = float3(d.x, ca * d.y - sa * d.z, sa * d.y + ca * d.z); middle.x = float(i) * (1.0 + apart); }
        float3 half_ = axis == 1 ? float3(1.5, 0.5, 1.5) : float3(0.5, 1.5, 1.5);
        float3 inv = 1.0 / d, t0 = (middle - half_ - e) * inv, t1 = (middle + half_ - e) * inv, lo = min(t0, t1), hi = max(t0, t1);
        float in = max(lo.x, max(lo.y, lo.z)), out = min(hi.x, min(hi.y, hi.z));
        if (in < out && in > 0.0 && in < best) {
            best = in;
            float3 nn = lo.x >= lo.y && lo.x >= lo.z ? float3(-sign(d.x), 0, 0) : lo.y >= lo.z ? float3(0, -sign(d.y), 0) : float3(0, 0, -sign(d.z));
            hitAt = e + d * in - middle + (axis == 1 ? float3(0, float(i), 0) : float3(float(i), 0, 0));
            hitN = nn;
            worldN = axis == 1 ? float3(ca * nn.x + sa * nn.z, nn.y, -sa * nn.x + ca * nn.z) : float3(nn.x, ca * nn.y + sa * nn.z, -sa * nn.y + ca * nn.z);
        }
    }
    if (best < 1e5) {
        float2 uv;
        if (hitN.z > 0.5) uv = float2(hitAt.x + 1.5, 1.5 - hitAt.y); else if (hitN.z < -0.5) uv = float2(1.5 - hitAt.x, 1.5 - hitAt.y);
        else if (hitN.x > 0.5) uv = float2(1.5 - hitAt.z, 1.5 - hitAt.y); else if (hitN.x < -0.5) uv = float2(hitAt.z + 1.5, 1.5 - hitAt.y);
        else if (hitN.y > 0.5) uv = float2(hitAt.x + 1.5, hitAt.z + 1.5); else uv = float2(hitAt.x + 1.5, 1.5 - hitAt.z);
        float2 cell = fract(uv) - 0.5, id = floor(uv), round_ = abs(cell) - 0.36;
        float d = length(max(round_, 0.0)) + min(max(round_.x, round_.y), 0.0) - 0.09;
        float level = drips[int(fract(hash(id + hitN.xy * 3.0) * 7.3) * 13.99)].w, px = 0.010 / u.scale;
        float swap = is_null_texture(next) ? 0.0 : step(hash(id + abs(hitN.xy) * 5.0), u.progress * 1.1 - 0.05);
        float3 art = cover(uv / 3.0, swap, now, next, u);
        float lit = 0.50 + 0.42 * saturate(dot(worldN, normalize(float3(0.25, 0.8, 0.55)))) + 0.14 * u.beat;
        float sticker = smoothstep(px, -px, d);
        float3 shell = float3(0.025) + u.glowA * (0.03 + 0.05 * u.beat);
        float bevel = smoothstep(0.05, 0.0, abs(d + 0.03)) * (cell.y < 0.0 ? 0.16 : -0.10);
        c = mix(shell, art * (lit + 0.25 * level) + bevel, sticker);
        float seam = 1.0 - sticker;
        u.light = u.glowA * seam * (0.10 + 0.7 * u.beat + 1.2 * u.drop) * 0.6 + art * art * sticker * (0.04 + 0.35 * level * level + 0.25 * u.beat);
    } else {
        u.light += u.glowA * exp(-max(r - 0.62, 0.0) * 7.0) * step(0.62, r) * (0.05 + 0.25 * u.beat);
        float2 g = (p - float2(150, 320)) / float2(105, 17);             // its shadow on the ground
        c *= 1.0 - 0.45 * exp(-dot(g, g));
    }
    return settle(c, p, 340.0, u);
}

// ---- Comic: panels of dots and thick ink that jump to a new layout, with speed lines and bangs.
float3 comicTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    bool isPale = dot(u.bg, float3(0.333)) > 0.5;
    float3 paper = isPale ? u.bg : u.bg + 0.02, ink = isPale ? float3(0.05) : float3(0.03);
    // Two slanted gutters cut the page into panels, somewhere new each turn.
    float pose = floor(u.turns / 2.0), h = hash(float2(pose, 3.0)), h2 = hash(float2(pose, 8.0)), pop_ = exp(-u.sinceTurn * 7.0);
    float2 q = p - float2(150, 150);
    float lean = (h - 0.5) * 0.7, cut = (h2 - 0.5) * 110.0;
    float a = q.y - cut + q.x * lean, side = a > 0.0 ? 1.0 : -1.0;
    float b = q.x - (h - 0.5) * 120.0 * side + q.y * (h2 - 0.5) * 0.8;
    bool isSplit = side > 0.0 == (h > 0.5);
    float gutter = abs(a) / sqrt(1.0 + lean * lean);
    if (isSplit) gutter = min(gutter, abs(b));
    float id = side + (isSplit ? (b > 0.0 ? 0.3 : 0.6) : 0.0), z = hash(float2(id * 7.0, pose));
    float zoom = 1.0 / (1.0 + (z < 0.4 ? 0.0 : 0.7 * z) + 0.05 * u.kick);
    float2 focus = float2(150, 130) + (hash2(float2(id, pose + 2.0)) - 0.5) * 70.0 * (1.0 - zoom);
    float2 at = folded(focus + (p - focus) * zoom);
    float foot = COVER + 3.0 * sin(p.x * 0.07 + 2.0) + REACH * 0.55 * bandAt(saturate(p.x / COVER), drips);    // the page's torn lower edge
    float swap = smoothstep(-1.0, 1.0, u.progress * 460.0 - 80.0 - p.x - p.y * 0.4);
    if (at.y > COVER) at.y = 2.0 * COVER - at.y;
    float e = 1.4;
    #define G(x, y) dot(cover((at + float2(x, y) * e) / COVER, swap, now, next, u), float3(0.3, 0.59, 0.11))
    float2 slope = float2(G(1, 0) - G(-1, 0), G(0, 1) - G(0, -1));
    #undef G
    float line = smoothstep(0.16, 0.34, length(slope));
    float3 art = cover(at / COVER, swap, now, next, u);
    float light = dot(art, float3(0.3, 0.59, 0.11));
    float3 flat_ = floor(saturate(mix(float3(light), art, 1.45)) * 4.0 + 0.5) / 4.0;
    float pitch = mix(4.2, 5.4, u.small);
    float2 cell = fract(spun(p, 0.42) / pitch) - 0.5;
    float px = 0.6 / (pitch * u.scale), dots = smoothstep(px, -px, length(cell) - 0.62 * sqrt(saturate(0.92 - light)));
    float3 c = mix(flat_ * 0.55 + 0.45, flat_ * 0.55, dots);
    // Speed lines rush in from the edges on a hit.
    float2 d = p - float2(150, 140);
    float r = length(d), ray = atan2(d.y, d.x) / TAU * 84.0, k = hash(float2(floor(ray), floor(u.turns)));
    float rush = saturate(u.kick * 0.8 + u.drop * 1.4 + u.build * 0.7), reach = mix(230.0, 78.0 + 70.0 * k, rush);
    float streak = step(0.45, k) * smoothstep(0.5, 0.2, abs(fract(ray) - 0.5) + (1.0 - saturate((r - reach) / 90.0)) * 0.5) * step(reach, r);
    c = mix(c, k > 0.8 ? u.glowA : ink, streak * rush);
    c = mix(c, ink, line);
    c = mix(c, float3(1), smoothstep(3.6 + 0.6 / u.scale, 3.0, gutter));
    c = mix(c, ink, smoothstep(0.6, 0.0, abs(gutter - 4.3)));
    // Bangs behind the action on snares and new pages.
    for (int i = 0; i < 2; i++) {
        float n = u.turns + float(i) * 31.0, big = (i == 0 ? pop_ : u.snare * 0.7) + u.drop * 1.3;
        float2 v = p - float2(150, 135) - (hash2(float2(n, 14.0)) - 0.5) * float2(210.0, 190.0);
        float w = atan2(v.y, v.x), spikes = abs(fract(w / TAU * 11.0 + hash(float2(n, 1.0))) - 0.5) * 2.0, R = 44.0 * big * (0.62 + 0.55 * spikes), m = length(v) - R;
        if (big > 0.12) {
            c = mix(c, ink, smoothstep(3.4, 2.6, m));
            c = mix(c, i == 0 ? u.glowA : u.glowB, smoothstep(0.5, -0.5, m));
            c = mix(c, float3(1), smoothstep(0.5, -0.5, length(v) - R * 0.58));
        }
    }
    float under = p.y - foot, tear = smoothstep(0.7, -0.7, under);
    float3 below = paper * (1.0 - 0.20 * smoothstep(9.0, 0.0, under));
    c = mix(below, mix(ink, c, smoothstep(0.6, -0.6, under + 2.6)), tear);
    u.light += u.glowA * (streak * rush * 0.3 + 0.4 * shock(r, u)) * tear;
    return c;
}

// ---- The themes to play with are in Play.metal.
float3 jellyTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 sliceTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 scatterTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 marbleTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 fluidTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 holeTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 stringTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 brickTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 rainTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 torchTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 furTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
float3 plasmaTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u);
constant bool PLAYS = THEME >= 20;
// These answer a held button themselves; the rest are drawn into a whirl.
constant bool WHIRLS = THEME != 20 && THEME != 22 && THEME != 23 && THEME != 24 && THEME != 25 && THEME != 29 && THEME != 30 && THEME != 31;

float3 draw(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    switch (THEME) {
        case 1: return recordTheme(p, now, next, drips, u);
        case 2: return waterTheme(p, now, next, drips, u);
        case 3: return pixelTheme(p, now, next, drips, u);
        case 4: return inkTheme(p, now, next, drips, u);
        case 5: return lavaTheme(p, now, next, drips, u);
        case 6: return shatterTheme(p, now, next, drips, u);
        case 7: return glitchTheme(p, now, next, drips, u);
        case 8: return kaleidoTheme(p, now, next, drips, u);
        case 9: return infinityTheme(p, now, next, drips, u);
        case 10: return planetTheme(p, now, next, drips, u);
        case 11: return cityTheme(p, now, next, drips, u);
        case 12: return swarmTheme(p, now, next, drips, u);
        case 13: return warpTheme(p, now, next, drips, u);
        case 14: return chromeTheme(p, now, next, drips, u);
        case 15: return neonTheme(p, now, next, drips, u);
        case 16: return raveTheme(p, now, next, drips, u);
        case 17: return flipTheme(p, now, next, drips, u);
        case 18: return cubeTheme(p, now, next, drips, u);
        case 19: return comicTheme(p, now, next, drips, u);
        case 20: return jellyTheme(p, now, next, drips, u);
        case 21: return sliceTheme(p, now, next, drips, u);
        case 22: return scatterTheme(p, now, next, drips, u);
        case 23: return marbleTheme(p, now, next, drips, u);
        case 24: return fluidTheme(p, now, next, drips, u);
        case 25: return holeTheme(p, now, next, drips, u);
        case 26: return stringTheme(p, now, next, drips, u);
        case 27: return brickTheme(p, now, next, drips, u);
        case 28: return rainTheme(p, now, next, drips, u);
        case 29: return torchTheme(p, now, next, drips, u);
        case 30: return furTheme(p, now, next, drips, u);
        case 31: return plasmaTheme(p, now, next, drips, u);
        default: return meltTheme(p, now, next, drips, u);
    }
}

// How far inside the arriving theme this point is, in points. Below zero, the old one still shows.
float arrived(float2 p, float t, int kind, float time, float wide, float2 at) {
    float2 d = p - float2(150, 178);
    float far = length(d), reach = 400.0 + wide, tall = 470.0;
    if (kind == 1) {                                       // poured down from the top
        float x = p.x * 0.034 + 0.5 * sin(p.x * 0.021 + 1.0), n = floor(x), lobe = sqrt(max(sin((x - n) * M_PI_F), 0.0));
        return t * (tall + 60.0) - 60.0 * (1.0 - t) + lobe * (30.0 + 110.0 * hash(float2(n, 5.0))) * sin(t * M_PI_F) - p.y;
    }
    if (kind == 2) {                                       // squares filling in, roughly from the bottom
        float2 cell = floor(p / 25.0), q = abs(p - (cell + 0.5) * 25.0);
        float order = 0.55 * hash(cell + 3.0) + 0.45 * (1.0 - saturate(p.y / tall));
        return saturate((t - order * 0.72) / 0.26) * 14.0 - max(q.x, q.y);
    }
    if (kind == 3) {                                       // splinters bursting outwards
        float turn = (atan2(d.y, d.x) / TAU + 0.5) * 17.0, n = floor(turn), late = hash(float2(n, 7.0));
        float slope = abs(fract(turn) - 0.5) * 2.0;
        return (t * 1.6 - late * 0.6) * reach - far * (1.0 + 0.35 * slope);
    }
    if (kind == 4) {                                       // strips shooting past each other
        float n = floor(p.x / 30.0), front = saturate(t * 1.55 - 0.55 * hash(float2(n, 11.0)));
        front = front * front * (3.0 - 2.0 * front) * (tall + 12.0) - 6.0;
        return fmod(abs(n), 2.0) < 0.5 ? front - p.y : front - (tall - p.y);
    }
    if (kind == 5) return (t * 1.03 - fract(atan2(d.x, -d.y) / TAU + 1.0)) * TAU * min(far, 60.0);      // round like a clock hand
    if (kind == 6) return (t * 1.02 - hash(at)) * 1000.0;                                               // a plain dissolve
    return t * reach - far - 7.0 * sin(atan2(d.y, d.x) * 7.0 + time * 3.0);
}

kernel void stage(uint2 at [[thread_position_in_grid]], constant Uniforms &v [[buffer(0)]], constant float4 *drips [[buffer(1)]],
                  device const Speck *specks [[buffer(2)]], device const uint *bins [[buffer(3)]], constant float4 *toy [[buffer(4)]],
                  Art now [[texture(0)]], Art next [[texture(1)]], Art field [[texture(4)]], Art ink [[texture(5)]], texture2d<float, access::write> out [[texture(2)]],
                  texture2d<float, access::write> lightOut [[texture(3), function_constant(KEEPS_LIGHT)]]) {
    Scene u;
    u.specks = specks; u.bins = bins;
    u.toy = toy; u.field = field; u.ink = ink; u.floor = v.play.x;
    u.scale = v.view.x;
    u.time = v.clock.x; u.spin = v.clock.y; u.travel = v.clock.z; u.beat = v.clock.w;
    u.low = v.sound.x; u.mid = v.sound.y; u.high = v.sound.z; u.all = v.sound.w;
    u.progress = v.change.x; u.lift = v.change.w;
    u.kick = v.hits.x; u.snare = v.hits.y; u.hat = v.hits.z; u.build = v.hits.w;
    u.drop = v.extra.x; u.since = v.extra.y; u.wide = v.extra.z; u.pop = v.extra.w;
    u.turns = v.show.x; u.sinceTurn = v.show.y; u.sinceKick = v.pointer.w;
    u.small = smoothstep(1.0, 0.8, u.scale);
    u.bg = v.background.rgb; u.glowA = v.glowA.rgb; u.glowB = v.glowB.rgb;
    float2 local = (float2(at) + 0.5) / u.scale, p = local + v.view.yz;

    // Switching themes: the new one arrives over the old one, with a bright edge.
    float edge = 0;
    if (v.change.y < 1.0) {
        float inside = arrived(p, v.change.y, int(v.glowA.w), u.time, u.wide, float2(at));
        if (inside < 0.0) return;
        edge = exp(-inside / 7.0) * (1.0 - v.change.y * v.change.y);
    }
    // The camera pushes in on kicks and leans on snares. It stays level where the song's name sits.
    float2 lens = float2(150, 172);
    float steady = smoothstep(300.0, 380.0, p.y), zoom = 1.0 / mix(v.camera.x, 1.0, steady), lean = v.camera.y * (1.0 - steady);
    float2 shake = v.camera.zw * (1.0 - steady);
    // Clicks and drops send ripples through the picture, and the pointer pushes up a soft bulge.
    float2 push = 0;
    float ringing = 0;
    for (int i = 0; i < 4 && !DIRECT; i++) {
        float4 w = v.ripples[i];
        if (w.z > 1.6) continue;
        float2 d = p - w.xy;
        float far = length(d), x = (far - w.z * 330.0) / 24.0, m = exp(-x * x) * w.w * exp(-w.z * 2.4);
        push -= d / max(far, 1.0) * m * 15.0;
        ringing += m;
    }
    if (v.pointer.z > 0.01 && !PLAYS) { float2 d = p - v.pointer.xy; push -= d * 0.26 * v.pointer.z * exp(-dot(d, d) / 1500.0); }
    if (v.pointer.z < -0.01 && WHIRLS) {                             // held down: everything is drawn in and round
        float2 d = p - v.pointer.xy;
        float k = -v.pointer.z * exp(-dot(d, d) / (2500.0 + 9000.0 * v.pointer.z * v.pointer.z));
        push += spun(d, 1.5 * k) * (1.0 + 0.85 * k) - d;
    }
    push *= 1.0 - steady;
    float3 c = 0, light = 0;
    for (int i = 0; i < SAMPLES; i++) {
        float2 shift = SAMPLES == 1 ? float2(0) : (float2(float(i % 2) + 0.25 + 0.5 * float(i / 2), float(i / 2) + 0.75 - 0.5 * float(i % 2)) * 0.5 - 0.5);
        u.light = 0;
        c += saturate(draw(lens + spun(p + push + shift / u.scale - lens, lean) * zoom + shake, now, next, drips, u));
        light += u.light;
    }
    c += c * ringing * 0.35 * float(SAMPLES);
    light += u.glowA * ringing * 0.10 * float(SAMPLES);
    c /= float(SAMPLES);
    light = max(light / float(SAMPLES), 0.0);
    if (edge > 0.01) { c = mix(c, mix(u.glowA, float3(1), 0.5), saturate(edge)); light += u.glowA * edge * 0.35; }
    if (!DIRECT) {
        out.write(float4(c, 1), at);
        lightOut.write(float4(min(light, 4.0), 1), at);
        return;
    }
    c = saturate(c + light * 0.35 * (1.0 - c));
    c = saturate(mix(float3(dot(c, float3(0.299, 0.587, 0.114))), c, v.change.z));

    float alpha = 1.0;
    if (v.view.w > 0.0) {                                  // rounded corners for the small previews
        float2 half_ = v.area.zw / u.scale * 0.5, q = abs(local - half_) - half_ + v.view.w;
        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - v.view.w;
        alpha = smoothstep(0.7 / u.scale, -0.7 / u.scale, d);
    }
    out.write(float4(c * alpha, alpha), at + uint2(v.area.xy));
}
