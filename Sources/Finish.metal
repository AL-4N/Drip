// What happens to a theme's picture after it's drawn: glow, trails, and the lens. Follows on from Overlay.metal.

struct Finish {
    float4 out;        // pixels per point, crop x, crop y, 1 if the song name is showing
    float4 glow;       // bloom, trails, how much of the last trail to keep, 1 on a pale background
    float4 drift;      // zoom, rise, swirl for this frame, time
    float4 tone;       // colour strength, 1 when paused, sharpening, 1 if there are words or sparks
    float4 tint;       // glow colour, kick
    float4 mood;       // colours pulled apart, tension before a drop, rays, light round the edge
    float4 foil;       // rare cover: 1 holo, 2 gold, 3 diamond; how much it shows; how far the first sweep has got; time
    float4 hand;       // how the cover is tilted under the pointer x, y; fever
};
typedef texture2d<float> Tex;
typedef texture2d<float, access::write> Out;
constexpr sampler smooth_(filter::linear, address::clamp_to_edge);
constexpr sampler inside(filter::linear, address::clamp_to_zero);

float2 place(uint2 at, Out out) { return (float2(at) + 0.5) / float2(out.get_width(), out.get_height()); }

float3 rainbow(float h) { return 0.5 + 0.5 * cos(TAU * (h + float3(0.0, 0.33, 0.67))); }

// What the foil's edge and glints look like at a point.
float3 foilColour(int kind, float2 p, float t) {
    if (kind == 2) return mix(float3(0.80, 0.52, 0.12), float3(1.0, 0.94, 0.66), 0.5 + 0.5 * sin(p.x * 0.031 + p.y * 0.022 - t * 1.1));
    float3 c = rainbow(p.x * 0.0035 + p.y * 0.0028 + t * 0.06);
    return kind == 3 ? mix(float3(0.86, 0.96, 1.0), c, 0.35) : mix(c, float3(1), 0.25);
}
// A rare cover, printed on foil. It catches the light as the pointer moves over it.
float3 foiled(float3 c, float2 p, float clear, constant Finish &f) {
    int kind = int(f.foil.x + 0.5);
    float t = f.foil.w, along = p.x * 0.8 + p.y * 0.6, front = f.foil.z * 660.0 - 40.0 - along;
    float on = smoothstep(0.0, 26.0, front) * f.foil.y * clear, y = dot(c, float3(0.3, 0.59, 0.11));
    float vivid = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
    on *= 1.0 - 0.72 * f.glow.w * smoothstep(0.70, 0.86, y) * (1.0 - smoothstep(0.10, 0.30, vivid));     // the cover is foil, the paper round it isn't
    float2 tilt = f.hand.xy;
    float3 k;
    if (kind == 1) {
        float3 r = rainbow(along / 230.0 + tilt.x * 0.5 + tilt.y * 0.2 + t * 0.03 + y * 0.35);
        float band = 0.5 + 0.5 * sin(along * 0.045 + tilt.x * 3.0 + t * 0.4);
        k = c * (0.70 + 0.80 * r) + r * (0.05 + 0.17 * band * band) * (0.35 + y);
    } else if (kind == 2) {
        float3 gold = mix(mix(float3(0.10, 0.05, 0.01), float3(0.86, 0.58, 0.15), smoothstep(0.0, 0.58, y)), float3(1.0, 0.95, 0.70), smoothstep(0.52, 0.98, y));
        float shine = pow(0.5 + 0.5 * sin(along * 0.024 - t * 0.8 + tilt.x * 2.5), 12.0);
        k = mix(c, gold, 0.74) + float3(1.0, 0.84, 0.46) * shine * 0.34 * (0.35 + y);
    } else {                                               // cut into facets, each catching the light in turn
        float2 q = float2(p.x + p.y * 0.577, p.y * 1.155) / 46.0, cell = floor(q), in = fract(q);
        float n = hash(cell + (in.x > in.y ? 0.0 : 37.0));
        float facet = 0.5 + 0.5 * sin(n * TAU + t * 0.7 + tilt.x * 5.0 + tilt.y * 3.0);
        float3 r = rainbow(n + along / 320.0 + t * 0.04);
        k = mix(c, (y * 1.05 + 0.04) * float3(0.86, 0.96, 1.10), 0.42) * (0.74 + 0.46 * facet) + r * facet * facet * facet * 0.24;
    }
    // Small glints, each in its own time.
    float2 g = p / 34.0, cell = floor(g);
    float n = hash(cell + 7.0), much = pow(0.5 + 0.5 * sin(t * (0.9 + 1.3 * n) + n * 40.0 + tilt.x * 6.0), 26.0) * step(kind == 3 ? 0.35 : 0.62, hash(cell + 19.0));
    float2 d = abs(fract(g) - 0.25 - 0.5 * float2(n, hash(cell + 3.0)));
    k += foilColour(kind, p, t) * much * saturate(0.0035 / (d.x * d.y * 6.0 + 0.0022) - 0.12) * smoothstep(0.24, 0.02, max(d.x, d.y));
    c = mix(c, k, on);
    if (f.foil.z < 1.0) c += float3(1.0, 0.95, 0.84) * exp(-front * front / 260.0) * f.foil.y * clear * 0.9;       // the sweep as it's won
    return c;
}

kernel void gather(uint2 at [[thread_position_in_grid]], Tex light [[texture(0)]], Tex extra [[texture(1)]], Out out [[texture(7)]]) {
    if (at.x >= out.get_width() || at.y >= out.get_height()) return;
    float2 uv = place(at, out), o = 1.0 / float2(light.get_width(), light.get_height());
    float3 c = light.sample(smooth_, uv + o * float2(-1, -1)).rgb + light.sample(smooth_, uv + o * float2(1, -1)).rgb
             + light.sample(smooth_, uv + o * float2(-1, 1)).rgb + light.sample(smooth_, uv + o * float2(1, 1)).rgb;
    out.write(float4(c * 0.25 + extra.sample(smooth_, uv).rgb, 1), at);
}

kernel void blur(uint2 at [[thread_position_in_grid]], Tex from [[texture(0)]], Out out [[texture(7)]], constant float2 &step [[buffer(1)]]) {
    float2 uv = place(at, out);
    float3 c = from.sample(smooth_, uv).rgb * 0.1964;
    const float w[6] = { 0.1747, 0.1210, 0.0655, 0.0275, 0.0090, 0.0041 };
    for (int i = 0; i < 6; i++) {
        float2 o = step * float(i + 1);
        c += (from.sample(smooth_, uv + o).rgb + from.sample(smooth_, uv - o).rgb) * w[i];
    }
    out.write(float4(c, 1), at);
}

// Light left over from earlier frames, drifting the way the theme pulls it.
kernel void trail(uint2 at [[thread_position_in_grid]], Tex before [[texture(0)]], Tex light [[texture(1)]], Tex extra [[texture(2)]], Out out [[texture(7)]],
                  constant Finish &f [[buffer(0)]]) {
    float2 uv = place(at, out);
    float2 centre = float2(0.5, 0.38), from = centre + (uv - centre) * (1.0 - f.drift.x);
    from.y += f.drift.y;
    float t = f.drift.w;
    from += f.drift.z * float2(sin(uv.y * 11.0 + t * 1.3) + 0.5 * sin(uv.y * 27.0 - t * 1.9),
                               cos(uv.x * 9.0 - t * 1.1) + 0.5 * cos(uv.x * 23.0 + t * 1.6));
    float3 c = max(before.sample(inside, from).rgb * f.glow.z - 0.0015, 0.0);
    out.write(float4(max(c, light.sample(smooth_, uv).rgb + extra.sample(smooth_, uv).rgb), 1), at);
}

kernel void finish(uint2 at [[thread_position_in_grid]], Tex scene [[texture(0)]], Tex bloom [[texture(1)]], Tex trails [[texture(2)]],
                   Tex older [[texture(5)]], Tex newer [[texture(6)]], Out out [[texture(7)]], constant Finish &f [[buffer(0)]],
                   device const uint *bins [[buffer(1)]], device const Piece *pieces [[buffer(2)]], constant Overlay *o [[buffer(3)]]) {
    float2 uv = place(at, out), p = (float2(at) + 0.5) / f.out.x + f.out.yz;
    float clear = f.out.w > 0.5 ? 1.0 - smoothstep(318.0, 396.0, p.y) : 1.0;           // keep the song name clear
    float2 middle = (float2(150, 160) - f.out.yz) * f.out.x / float2(out.get_width(), out.get_height()), away = uv - middle;

    // Hits pull the colours apart, most at the edges.
    float3 c;
    float pull = f.mood.x * clear * 0.022;
    if (pull > 0.0005) c = float3(scene.sample(smooth_, uv - away * pull).r, scene.sample(smooth_, uv).g, scene.sample(smooth_, uv + away * pull).b);
    else c = scene.sample(smooth_, uv).rgb;

    // At small sizes the cover's fine detail needs a little help.
    if (f.tone.z > 0.0) {
        float2 o = 1.0 / float2(scene.get_width(), scene.get_height());
        float3 near = scene.sample(smooth_, uv + float2(o.x, 0)).rgb + scene.sample(smooth_, uv - float2(o.x, 0)).rgb
                    + scene.sample(smooth_, uv + float2(0, o.y)).rgb + scene.sample(smooth_, uv - float2(0, o.y)).rgb;
        c = max(c + clamp((scene.sample(smooth_, uv).rgb - near * 0.25) * f.tone.z, -0.09, 0.09), 0.0);
    }

    if (f.foil.y > 0.01) c = foiled(c, p, clear, f);

    float3 light = bloom.sample(smooth_, uv).rgb * f.glow.x + trails.sample(smooth_, uv).rgb * f.glow.y * 0.55;
    if (f.mood.z > 0.02) {                                                             // rays streaming from the middle on a drop
        float3 rays = 0.0;
        for (int i = 1; i <= 7; i++) rays += bloom.sample(smooth_, middle + away * (1.0 - float(i) * 0.105)).rgb * (1.0 - float(i) * 0.11);
        light += rays * f.mood.z * 0.20;
    }
    light *= clear;

    // Before a drop the world closes in and loses its colour.
    float tension = f.mood.y * clear;
    if (tension > 0.01) {
        float edge = smoothstep(0.18, 0.75, length(away * float2(1.0, float(out.get_height()) / float(out.get_width()))));
        c = mix(c, float3(dot(c, float3(0.3, 0.59, 0.11))), tension * 0.62);
        c *= 1.0 - tension * (0.18 + 0.62 * edge);
        light *= 1.0 - 0.4 * tension;
    }

    float much = max(light.r, max(light.g, light.b));
    if (f.glow.w > 0.5) {                                                              // light can't show on white, so it tints instead
        float3 hue = light / max(much, 0.001);
        c = mix(c, hue * (0.55 + 0.45 * dot(c, float3(0.3, 0.59, 0.11))) + 0.04, min(much * 0.55, 0.62));
    } else {
        light = light / (1.0 + 0.35 * much);
        c = 1.0 - (1.0 - saturate(c)) * exp(-light * 1.15);
    }
    // Paused: the colour and the lights go down.
    float rest = f.tone.y * clear, grey = dot(c, float3(0.3, 0.59, 0.11));
    c = mix(c, float3(grey), rest * 0.38) * (1.0 - rest * (f.glow.w > 0.5 ? 0.07 : 0.14));
    // Dark pictures fall away a little towards the corners.
    float2 far = away * float2(1.0, 0.86);
    c *= 1.0 - 0.30 * (1.0 - f.glow.w) * smoothstep(0.30, 0.80, length(far));
    // The window's own edge lights up with the beat.
    if (f.mood.w > 0.01 || f.foil.y > 0.01 || f.hand.z > 0.01) {
        float2 size = float2(out.get_width(), out.get_height()) / f.out.x, half_ = size * 0.5, q = abs(p - f.out.yz - half_) - half_ + 20.0;
        float d = -(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 20.0);
        float3 lit = mix(f.tint.rgb, rainbow(atan2(p.y - 200.0, p.x - 150.0) / TAU + f.foil.w * 0.25), f.hand.z);
        c = mix(c, lit, saturate(exp(-d / (6.0 + 5.0 * f.hand.z)) * (f.mood.w * 1.5 + 0.75 * f.hand.z)));
        if (f.foil.y > 0.01) c = mix(c, foilColour(int(f.foil.x + 0.5), p, f.foil.w), smoothstep(3.4, 2.4, d) * f.foil.y * step(p.x + p.y * 0.75, f.foil.z * 900.0) * 0.92);
    }
    c = saturate(mix(float3(dot(c, float3(0.299, 0.587, 0.114))), c, f.tone.x));
    c += (hash(float2(at) + f.drift.w) - 0.5) * (1.0 + 2.5 * (1.0 - f.glow.w) * (1.0 - rest)) / 255.0;     // hides banding in the dark glows, with a touch of film grain
    if (f.tone.w > 0.5) c = over(saturate(c), p, false, o, bins, pieces, older, newer);     // words and sparks, crisp on top
    out.write(float4(saturate(c), 1), at);
}

// ---- Light and sparks past the window's edge, onto whatever is behind it.

struct Spill {
    float4 map;        // player points shown: left, top, width, height
    float4 card;       // the player's size in points, its corner radius, glow setting
    float4 how;        // beat, drop, fever, time
    float4 tint, tintB;
};

kernel void spill(uint2 at [[thread_position_in_grid]], Tex bloom [[texture(0)]], Out out [[texture(7)]], constant Overlay &o [[buffer(3)]],
                  device const uint *bins [[buffer(1)]], device const Piece *pieces [[buffer(2)]], constant Spill &s [[buffer(4)]]) {
    float2 uv = place(at, out), p = s.map.xy + uv * s.map.zw, half_ = s.card.xy * 0.5;
    float2 q = abs(p - half_) - half_ + s.card.z;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - s.card.z;
    if (d < -26.0) { out.write(float4(0), at); return; }                               // the player covers this part
    float2 rim = min(p - s.map.xy, s.map.xy + s.map.zw - p);
    float edge = min(rim.x, rim.y);

    // The light nearest this point, softer the further out.
    float2 near = clamp(p, float2(9), s.card.xy - 9.0);
    float3 light = 0;
    float wide = 5.0 + max(d, 0.0) * 0.42;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * TAU / 8.0 + 0.4;
        light += bloom.sample(smooth_, clamp(near + wide * (i % 2 == 0 ? 1.0 : 2.1) * float2(cos(a), sin(a)), float2(4), s.card.xy - 4.0) / s.card.xy).rgb;
    }
    light *= 0.125;
    float turn = atan2(p.y - half_.y, p.x - half_.x);
    float3 tint = mix(s.tint.rgb, s.tintB.rgb, 0.5 + 0.5 * sin(turn * 2.0 + s.how.w * 0.7));
    tint = mix(tint, rainbow(turn / TAU + s.how.w * 0.25), s.how.z);
    float reach = 15.0 + 14.0 * s.how.x + 34.0 * s.how.y + 12.0 * s.how.z;
    float3 c = (light * 1.5 + tint * (0.10 + 0.34 * s.how.x + 0.75 * s.how.y + 0.40 * s.how.z)) * s.card.w * exp(-max(d, 0.0) / reach);
    float left = saturate(1.0 - max(d, 0.0) / 102.0);
    c *= left * left * (3.0 - 2.0 * left);                                              // gone before the window ends, in the player's own shape
    c = 1.0 - exp(-c * 1.15);
    float much = max(c.r, max(c.g, c.b));
    c += (hash(float2(at) + s.how.w) - 0.5) / 255.0 * step(0.004, much);
    float4 v = float4(max(c, 0.0), much * 0.5);

    if (o.style.w > 0.5) {                                                              // sparks that have flown out
        float2 where = (p - o.map.xy) / o.map.zw;
        uint2 cell = min(uint2(saturate(where) * float2(GRID_X, GRID_Y)), uint2(GRID_X - 1, GRID_Y - 1));
        uint base = (cell.y * GRID_X + cell.x) * STRIDE;
        float fade = smoothstep(0.0, 26.0, edge);
        for (uint w = 0; w < 4; w++) {
            uint some = bins[base + w];
            while (some) {
                uint word = w * 32 + ctz(some), bits = bins[base + 4 + word];
                some &= some - 1;
                while (bits) {
                    device const Piece &k = pieces[word * 32 + ctz(bits)];
                    bits &= bits - 1;
                    float2 e = p - k.box.xy, local = float2(dot(k.back.xy, e), dot(k.back.zw, e));
                    if (any(local < 0.0) || any(local > 1.0)) continue;
                    float4 m = sparkAt(k, local, false) * fade;
                    m.a = max(m.a, max(m.r, max(m.g, m.b)) * 0.6);                      // so they show on a pale desktop too
                    v = v * (1.0 - m.a) + m;
                }
            }
        }
    }
    out.write(saturate(v), at);
}
