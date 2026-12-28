
// ---- The themes to play with. Joined on after Themes.metal. What moves is worked out in Toys.swift
// and Toys.metal; `u.toy` and `u.field` say where everything is now.

float2 fieldAt(float2 p) { return (p - float2(-210, -60)) / float2(720, 480); }
float roundBox(float2 p, float2 size, float r) { float2 k = abs(p) - size + r; return length(max(k, 0.0)) + min(max(k.x, k.y), 0.0) - r; }
float turnover(float2 p, thread Scene &u) { return u.progress > 0.0 ? smoothstep(-0.12, 0.12, u.progress * 1.34 - 0.14 - (p.x * 0.4 + p.y * 0.6) / COVER) : 0.0; }
float3 vivid(float3 c, float much) { return max(mix(float3(dot(c, float3(0.3, 0.59, 0.11))), c, much), 0.0); }
float soft2(float2 p) {                                   // smooth noise, 0...1
    float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1.0), f.x), f.y);
}
// The cover out of focus. Dithered, so it never shows as separate copies.
float3 hazy(float2 p, float size, float swap, Art now, Art next, thread Scene &u) {
    float3 c = 0;
    float turn = hash(p * 3.7) * TAU;
    for (int i = 0; i < 10; i++) {
        float a = float(i) * 2.39996 + turn, r = size * sqrt((float(i) + 0.5) / 10.0);
        c += cover(mirrored((p + r * float2(cos(a), sin(a))) / COVER), swap, now, next, u);
    }
    return c / 10.0;
}
// Scenes that stand on a dark, polished floor at the bottom of the cover.
float onFloor(thread float2 &p, float shine) {
    if (p.y <= COVER) return 1.0;
    float depth = p.y - COVER;
    p.y = COVER - depth;
    return shine * smoothstep(74.0, 0.0, depth);
}

// ---- Jelly: poke it.
float2 jellyAt(float2 p, thread Scene &u) {               // how far the jelly has been pushed at this spot
    float2 g = clamp(p / COVER, 0.0, 1.0) * 14.0, b = floor(g + 0.5), f = g - b;
    float3 wx = float3(0.5 * (0.5 - f.x) * (0.5 - f.x), 0.75 - f.x * f.x, 0.5 * (0.5 + f.x) * (0.5 + f.x));
    float3 wy = float3(0.5 * (0.5 - f.y) * (0.5 - f.y), 0.75 - f.y * f.y, 0.5 * (0.5 + f.y) * (0.5 + f.y));
    float2 all = 0;
    for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) {
        int n = clamp(int(b.y) + y - 1, 0, 14) * 15 + clamp(int(b.x) + x - 1, 0, 14);
        float4 pair = u.toy[n / 2];
        all += (n % 2 == 0 ? pair.xy : pair.zw) * wx[x] * wy[y];
    }
    return all;
}
float3 jellyTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    const float2 mid = float2(150, 156);
    const float H = 124.0, R = 42.0;
    float2 q = p - jellyAt(p, u);
    q = p - jellyAt(q, u);
    q = p - jellyAt(q, u);
    float px = 0.8 / u.scale, d = roundBox(q - mid, float2(H), R);
    // The table under it: a soft shadow, with the jelly's colour shining through.
    float2 lean = jellyAt(float2(150, 280), u) * 0.5;
    float under = roundBox(p - mid - lean - float2(0, 22), float2(H - 4.0, H), 60.0);
    float3 through = hazy(clamp(p, float2(20), float2(280)), 40.0, turnover(p, u), now, next, u);
    float shade = smoothstep(40.0, -26.0, under);
    float3 c = u.bg * (1.0 - 0.42 * shade) + vivid(through, 1.5) * shade * (0.20 + 0.10 * u.beat);
    u.light += vivid(through, 1.4) * exp(-max(under, 0.0) / 26.0) * (0.03 + 0.10 * u.beat);
    float in = smoothstep(px, -px, d);
    if (in <= 0.0) return settle(c, p, 340.0, u);

    float edge = 1.0 - saturate(-d / 36.0);
    float2 k = abs(q - mid) - (H - R), w = exp(clamp(k / 12.0, -8.0, 6.0));
    float2 out = normalize(w + 0.0001) * sign(q - mid);
    const float e = 7.0;
    float2 dx = jellyAt(q + float2(e, 0), u) - jellyAt(q - float2(e, 0), u), dy = jellyAt(q + float2(0, e), u) - jellyAt(q - float2(0, e), u);
    float stretch = (dx.x + dy.y) / (2.0 * e);
    float3 n = normalize(float3(out * edge * edge * 1.7 + (dx + dy) * 0.09, 1.0));
    float2 uv = (q - mid) / (2.0 * H) + 0.5 - n.xy * 0.055 * (0.4 + edge);
    float3 art = cover(uv, turnover(uv * COVER, u), now, next, u);
    art = popout(art, uv * COVER, now, u);
    float3 body = vivid(art, 1.18) * (0.90 + 0.14 * (1.0 - edge) - clamp(stretch * 0.7, -0.35, 0.30));
    float rim = pow(edge, 3.0);
    body = mix(body, vivid(art, 1.5) * 1.25 + u.glowA * (0.10 + 0.25 * u.beat), rim * 0.55);        // light gathers where it's thin
    float shine = pow(max(dot(n, normalize(float3(-0.42, -0.62, 0.66))), 0.0), 34.0), sheen = pow(max(dot(n, normalize(float3(-0.3, -0.5, 0.8))), 0.0), 7.0);
    float far = pow(max(dot(n, normalize(float3(0.45, 0.68, 0.55))), 0.0), 9.0);
    body += shine * 0.85 + sheen * 0.05 + far * (0.22 * vivid(art, 1.6) + 0.12 * u.glowA);
    float line = smoothstep(2.4, 0.0, abs(d + 2.2));
    body += line * 0.16;
    c = mix(c, body, in);
    u.light = mix(u.light, u.light + vivid(art, 1.5) * rim * (0.05 + 0.42 * u.beat + 0.6 * u.drop) + shine * 0.25, in);
    return settle(c, p, 340.0, u);
}

// ---- Slice: swipe to cut.
float3 sliceTheme(float2 at, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 p = at;
    float shine = onFloor(p, 0.34), px = 0.8 / u.scale;
    int count = int(u.toy[0].x);
    float2 q = p;
    float gap = 1e3, hot = 0.0, white = 0.0, blade = 0.0, lit = 0.0;
    for (int i = count - 1; i >= 0; i--) {                // the last cut made is the first to undo
        float4 a = u.toy[1 + 2 * i], b = u.toy[2 + 2 * i];
        float s = dot(q - a.xy, a.zw), open = max(b.x, 0.0), side = s < 0.0 ? -1.0 : 1.0;
        float d = abs(s) - open;
        gap = min(gap, d);
        hot = max(hot, (0.42 * smoothstep(0.0, 6.0, open) + 0.7 * b.y) * exp(-abs(d) / (2.6 + 3.0 * b.y)));
        white = max(white, b.y * exp(-abs(d) / 1.0));
        lit += side * exp(-max(d, 0.0) / 2.2) * saturate(open * 0.4);            // each cut face catches or loses the light
        float along = dot(p - a.xy, float2(a.w, -a.z)), fresh = saturate(1.0 - b.z / 0.20);
        blade = max(blade, fresh * exp(-abs(dot(p - a.xy, a.zw)) / (0.8 + 1.6 * fresh)) * smoothstep(230.0, 40.0, abs(along)));
        q -= side * open * a.zw + side * open * 0.35 * float2(-a.w, a.z);
    }
    float edge = min(min(q.x, COVER - q.x), min(q.y, COVER - q.y)) + (u.wide > 0.0 || count > 0 ? 0.0 : 2.0);
    float in = smoothstep(-px, px, gap) * smoothstep(-px, px, edge);
    float3 art = cover(q / COVER, turnover(q, u), now, next, u);
    art = popout(art, q, now, u);
    art *= 1.0 + 0.10 * u.beat * bandAt(saturate(q.x / COVER), drips);
    art += clamp(-lit, -0.5, 0.5) * 0.38;
    float3 deep = u.bg * 0.30 + mix(u.glowA, u.glowB, 0.5 + 0.5 * sin(u.time + p.y * 0.02)) * (0.05 + 0.6 * hot) * step(0.0, edge);
    float3 c = mix(deep, art, in);
    float3 fire = mix(u.glowA, float3(1), 0.45);
    c += fire * (0.35 * hot + 0.9 * white) + blade * 0.9;
    u.light = u.light * in + fire * (0.30 * hot * (0.6 + 0.6 * u.beat) + 0.45 * white) + mix(u.glowA, float3(1), 0.6) * blade * 0.8;
    c = mix(u.bg, c, shine);
    u.light *= shine;
    return settle(c, at, 340.0, u);
}

// ---- Scatter: push through it.
float3 scatterTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float r = length(p - float2(150, 160)), edge = 0.7 / u.scale;
    float3 c = u.bg * (0.45 + 0.35 * smoothstep(0.0, 260.0, r)) + (u.glowA * 0.13 + u.glowB * 0.05) * (0.7 + u.beat) * exp(-r * r / 16000.0);
    u.light += u.glowA * (0.02 + 0.08 * u.beat) * exp(-r * r / 9000.0) + u.glowA * 0.5 * shock(r, u);
    int2 cell = int2(floor((p - float2(-210, -60)) / 15.0));
    if (any(cell < 0) || cell.x >= 48 || cell.y >= 32) return settle(c, p, 340.0, u);
    uint base = uint(cell.y * 48 + cell.x) * 392;
    if (p.x > 0.0 && p.x < COVER && p.y > 0.0 && p.y < COVER) c = mix(c, cover(p / COVER, 0.0, now, next, u) * (0.26 + 0.08 * u.beat), 0.85 * (1.0 - u.progress));
    float shade = 0.0, sum = 0.0;
    float3 rest = 0, flying = 0, glow = 0;
    float cover_ = 0.0;
    for (uint s = 0; s < 12; s++) {
        uint some = u.bins[base + s];
        while (some) {
            uint word = s * 32 + ctz(some), bits = u.bins[base + 12 + word];
            some &= some - 1;
            while (bits) {
                Speck k = u.specks[word * 32 + ctz(bits)];
                bits &= bits - 1;
                float2 local = spun(p - k.at.xy, k.colour.z);
                float off = k.at.w, d = roundBox(local, float2(k.at.z), k.at.z * 0.45 * off);
                if (off > 0.05) shade = max(shade, off * smoothstep(4.0, 0.0, roundBox(local - float2(1.2, 2.6), float2(k.at.z), 1.0)));
                float m = smoothstep(edge, -edge, d);
                if (m <= 0.0) continue;
                float2 uv = (k.colour.xy + local) / COVER;
                float3 art = cover(uv, k.colour.w, now, next, u);
                float level = drips[int(min(length(k.colour.xy - 150.0) / 212.0, 0.999) * 14.0)].w;
                art *= 1.0 + 0.45 * level * level * u.beat + 0.16 * off * (local.y < 0.0 ? 1.0 : -0.8);
                if (off < 0.5) { rest += art * m; sum += m; }
                else { flying = mix(flying, art + 0.05, m); cover_ = max(cover_, m); }
                glow += art * m * (0.05 * level + 0.30 * off * off + 0.5 * u.drop);
            }
        }
    }
    if (sum > 0.0) c = mix(c * (1.0 - 0.4 * shade), rest / sum, min(sum, 1.0));
    c *= 1.0 - 0.45 * shade * (1.0 - cover_);
    c = mix(c, flying, cover_);
    u.light += min(glow, 1.5);
    return settle(c, p, 340.0, u);
}

// ---- Marbles: a jar of them, half glass, half printed with the cover.
float3 turned(float4 q, float3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
float3 marbleTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float px = 0.8 / u.scale, swap = turnover(p, u);
    float3 c = hazy(p, 9.0, swap, now, next, u) * (0.34 + 0.10 * u.beat);
    c = mix(c, u.bg * 0.5, 0.25 + 0.5 * smoothstep(250.0, 360.0, p.y));
    if (u.wide > 0.0) {                                    // the glass sides of the jar, when there's room to see them
        float side = min(abs(p.x), abs(p.x - COVER)), out = step(COVER, p.x) + step(p.x, 0.0);
        c *= 1.0 - 0.35 * out;
        c += (u.glowA * 0.25 + 0.15) * smoothstep(2.4, 0.4, side);
    }
    int count = int(u.toy[0].x), top = -1;
    float best = -1.0, shade = 0.0;
    for (int i = 0; i < count; i++) {
        float4 b = u.toy[1 + 2 * i];
        float2 d = p - b.xy;
        float far = dot(d, d), r = b.z + 9.0;
        if (far > r * r) continue;
        float len = sqrt(far);
        shade = max(shade, smoothstep(b.z + 9.0, b.z - 2.0, length(d - float2(2.0, 4.0))));
        float z = b.z * b.z - far;
        if (len < b.z + px && z > best) { best = z; top = i; }
    }
    c *= 1.0 - 0.55 * shade;
    if (top >= 0) {
        float4 b = u.toy[1 + 2 * top], turn = u.toy[2 + 2 * top];
        float2 d = (p - b.xy) / b.z;
        float len = length(d), m = smoothstep(b.z + px, b.z - px, len * b.z);
        float3 n = float3(d, sqrt(max(1.0 - len * len, 0.0)));
        float3 own = turned(float4(-turn.xyz, turn.w), n), hue = mix(u.glowA, u.glowB, fract(float(top) * 0.618));
        float fresnel = pow(1.0 - n.z, 3.0);
        float3 ball;
        if (top % 2 == 0) {                                // printed: the cover wraps round and rolls with it
            float2 uv = 0.5 + 0.40 * own.xy * (own.z < 0.0 ? float2(-1, 1) : float2(1));
            ball = cover(uv, swap, now, next, u);
            ball *= 0.42 + 0.72 * max(dot(n, normalize(float3(-0.4, -0.65, 0.65))), 0.0);
            ball += hue * smoothstep(0.07, 0.0, abs(own.z)) * (0.35 + 0.65 * b.w);              // a bright seam round the middle
        } else {                                           // glass: turns what's behind it upside down
            float2 uv = (b.xy - d * b.z * (1.5 + 1.2 * len * len)) / COVER;
            ball = cover(mirrored(uv), swap, now, next, u) * (0.72 + 0.35 * n.z);
            float twist = own.x * 2.4 + 1.6 * sin(own.y * 3.0), band = smoothstep(0.35, 0.0, abs(twist)) * smoothstep(1.0, 0.3, len);
            ball = mix(ball, hue * (0.75 + 0.7 * b.w), band * 0.62);
            ball += hue * smoothstep(0.55, 1.0, dot(n.xy, normalize(float2(0.5, 0.8)))) * (0.30 + 0.5 * b.w);     // light focused on the far side
        }
        ball = mix(ball, hue * 0.7 + 0.25, fresnel * 0.55);
        float spot = smoothstep(0.24, 0.12, length(d - float2(-0.36, -0.46))), small_ = smoothstep(0.10, 0.04, length(d - float2(-0.12, -0.68)));
        ball += spot * 0.75 + small_ * 0.5;
        ball += hue * b.w * 0.18;
        c = mix(c, ball, m);
        u.light += m * (hue * (b.w * (0.18 + 0.5 * fresnel) + 0.5 * u.drop * fresnel) + spot * 0.25);
    }
    return settle(c, p, 344.0, u);
}

// ---- Fluid: the cover as wet paint. Stir it.
float3 fluidTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 at = fieldAt(p), step_ = float2(3.0 / 720.0, 3.0 / 480.0);
    float4 f = u.field.sample(s, at);
    float2 q = p + f.zw;
    float3 c = cover(mirrored(q / COVER), turnover(p + f.zw * 0.6, u), now, next, u);
    c = popout(c, float2(q.x, min(q.y, 299.0)), now, u);
    // Thick paint has ridges where it folds.
    float2 dx = u.field.sample(s, at + float2(step_.x, 0)).zw - u.field.sample(s, at - float2(step_.x, 0)).zw;
    float2 dy = u.field.sample(s, at + float2(0, step_.y)).zw - u.field.sample(s, at - float2(0, step_.y)).zw;
    float2 slope = float2(dx.x + dx.y, dy.x + dy.y) * 0.10;
    float wet = saturate(length(f.zw) / 24.0);
    float3 n = normalize(float3(slope * wet, 1.0));
    c *= 1.0 + clamp(dot(n.xy, float2(-0.55, -0.8)), -0.5, 0.6) * 0.75;
    c += pow(max(dot(n, normalize(float3(-0.45, -0.6, 0.65))), 0.0), 24.0) * 0.34 * wet;
    float3 ink = u.ink.sample(s, at).rgb;
    float much = saturate(max(ink.r, max(ink.g, ink.b)));
    c = mix(c, ink * 0.9 + c * 0.35, much * 0.72);
    u.light += ink * (0.28 + 0.4 * u.beat) + c * saturate(length(f.xy) / 900.0) * 0.30;
    return settle(c, p, 344.0, u);
}

// ---- Hole: bends the cover round itself, wherever the pointer goes.
float3 holeTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float4 a = u.toy[0], b = u.toy[1];
    float2 d = p - a.xy;
    float R = a.z, r = length(d), rr = r / R, px = 0.8 / u.scale;
    float bend = 3.4 / (rr * rr + 0.35), whirl = (0.85 + 0.9 * b.x) * 2.6 / (rr * rr + 1.1);
    float2 src = a.xy + spun(d * (1.0 - bend), whirl);
    float2 uv = mirrored(src / COVER);
    float3 c = cover(uv, turnover(src, u), now, next, u) * 0.92;
    if (rr > 2.4) c = mix(c, popout(c, src, now, u), smoothstep(2.4, 4.0, rr) * step(src.y, 299.0));
    // Everything near it streaks round and dims.
    float round_ = atan2(d.y, d.x) - a.w - 2.8 / max(rr, 0.4);
    float2 swirl = float2(cos(round_), sin(round_));
    float streak = soft2(swirl * 3.4 + rr * 1.3) * 0.6 + soft2(swirl * 9.0 + rr * 2.6 + 7.0) * 0.4;
    float near = exp(-(rr - 1.0) * 0.62);
    c *= mix(1.0, 0.35 + 1.1 * streak, saturate(near * 1.2));
    c *= smoothstep(0.9, 2.5, rr) * 0.85 + 0.15;
    c = mix(c, c * 0.62, smoothstep(140.0, 300.0, r) * 0.5);
    float3 hot = mix(u.glowA, float3(1, 0.96, 0.90), 0.45), cool = mix(u.glowB, u.glowA, 0.4);
    float dark = smoothstep(1.0 - px / R, 1.03 + px / R, rr);
    c *= dark;
    u.light *= dark;
    // Light held in orbit, right at the edge.
    float ring = exp(-abs(rr - 1.09) / 0.035), arch = exp(-pow((rr - 1.36) / 0.17, 2.0)) * (0.45 + 0.55 * smoothstep(0.4, -0.7, d.y / max(r, 1.0)));
    // The disc: tilted towards us, brighter on the side coming at us, passing in front below and behind above.
    float2 v = spun(d, -0.32) / R, e = float2(v.x, v.y * 3.7);
    float far = length(e), turn = atan2(e.y, e.x) - a.w * 2.0 + 3.6 / max(far, 0.5);
    float2 way = float2(cos(turn), sin(turn));
    float grain = 0.35 + 0.9 * soft2(way * 2.6 + far * 4.2) * soft2(way * 1.2 - far * 9.0 + 3.0) * 1.7;
    float disc = smoothstep(1.22, 1.55, far) * smoothstep(4.3 + 0.8 * b.x, 1.9, far) * grain * (1.0 - 0.55 * v.x / max(far, 0.5));
    disc *= v.y > 0.0 ? 1.0 : dark;
    float power = 0.75 + 0.40 * u.beat + 0.65 * b.x;
    float3 tint = mix(hot, cool, smoothstep(1.5, 3.8, far));
    float jet = b.y * exp(-abs(v.x) / (0.10 + 0.05 * abs(v.y))) * smoothstep(0.8, 1.4, abs(v.y)) * exp(-abs(v.y) * 0.22);
    float3 glow = tint * disc * power * 0.95 + hot * (ring * 0.85 + arch * 0.55 * grain) * power + mix(hot, float3(1), 0.3) * jet;
    c += glow * 0.9;
    u.light += glow * 0.55 + u.glowA * near * 0.05 * u.beat;
    return settle(c, p, 344.0, u);
}

// ---- Strings: the cover on 36 strings. Strum them.
float3 stringTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    const float W = COVER / 36.0;
    float px = 0.8 / u.scale;
    float2 f = folded(p);
    bool isFar = p.x < 0.0 || p.x > COVER;
    float y = p.y / 330.0, bow = sin(saturate(y) * M_PI_F), bow2 = sin(saturate(y) * TAU);
    float3 c = cover(float2(f.x, min(p.y, 2.0 * COVER - p.y)) / COVER, turnover(p, u), now, next, u) * 0.42 + u.bg * 0.10;       // seen between the strings
    float best = 1e3, bestX = 0.0, heat = 0.0, swing = 0.0;
    int own = int(floor(f.x / W));
    for (int j = -2; j <= 2; j++) {
        int i = own + j;
        if (i < 0 || i > 35) continue;
        float4 s = u.toy[i];
        float pluck = exp(-pow((p.y - s.z) / 120.0, 2.0));
        float x = (float(i) + 0.5) * W + s.x * (0.75 * bow * cos(s.y) + 0.35 * bow2 * cos(s.y * 1.5 + 1.0)) * (0.55 + 0.45 * pluck);
        float d = abs(f.x - x);
        if (d < best) { best = d; bestX = float(i); heat = s.w; swing = s.x; }
        // The blur of a string moving faster than the eye.
        float blur = smoothstep(s.x * bow + 1.5, 0.0, abs(f.x - (float(i) + 0.5) * W)) * saturate(s.x * 0.12);
        u.light += mix(u.glowA, u.glowB, float(i) / 35.0) * blur * 0.10;
        c += mix(u.glowA, u.glowB, float(i) / 35.0) * blur * 0.10;
    }
    float loose = saturate(swing * 0.35), half_ = W * mix(0.53, 0.40, loose);
    float in = smoothstep(px, -px, best - half_);
    // Each string carries its own strip of the picture with it.
    float4 s = u.toy[int(bestX)];
    float pluck = exp(-pow((p.y - s.z) / 120.0, 2.0));
    float2 at = float2(f.x - s.x * (0.75 * bow * cos(s.y) + 0.35 * bow2 * cos(s.y * 1.5 + 1.0)) * (0.55 + 0.45 * pluck), p.y);
    float2 uv = float2(at.x, at.y > COVER ? 2.0 * COVER - at.y : at.y) / COVER;
    float3 art = cover(uv, turnover(at, u), now, next, u);
    if (!isFar && loose < 0.05) art = popout(art, at, now, u);
    float3 hue = mix(u.glowA, u.glowB, bestX / 35.0);
    float k = best / half_;
    art *= 1.0 - (0.16 + 0.42 * loose) * k * k;
    art += (0.10 + 0.28 * loose) * smoothstep(0.55, 0.0, abs(k - 0.25)) * loose;
    // A played string changes colour more than brightness, so fast strumming shimmers and doesn't strobe.
    art = mix(art, art * 0.5 + hue * (0.10 + 0.75 * dot(art, float3(0.2126, 0.7152, 0.0722))), saturate(heat * 0.7));
    c = mix(c, art, in);
    float level = drips[int(bestX * 14.0 / 36.0)].w;
    u.light += in * (hue * heat * 0.09 + art * level * level * 0.16 * (0.4 + u.beat));
    c = mix(c, u.bg, smoothstep(296.0, 344.0, p.y));
    u.light *= smoothstep(350.0, 300.0, p.y);
    return settle(c, p, 340.0, u);
}

// ---- Bricks: a ball game with the cover for a wall.
float3 brickTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    const float2 B = float2(30, 27);
    float px = 0.8 / u.scale;
    float4 paddle = u.toy[0], how = u.toy[1];
    float3 c = hazy(p, 5.0, turnover(p, u), now, next, u) * (0.20 + 0.05 * u.beat);
    c = mix(c, u.bg * 0.5, smoothstep(240.0, 330.0, p.y));
    if (u.wide > 0.0) {
        float side = min(abs(p.x), abs(p.x - COVER)), out = step(COVER, p.x) + step(p.x, 0.0);
        c *= 1.0 - 0.5 * out;
        c += u.glowA * 0.5 * smoothstep(2.2, 0.4, side); u.light += u.glowA * 0.25 * smoothstep(3.0, 0.4, side);
    }
    // Shadow the wall throws on what's behind it, then the wall.
    for (int pass = 0; pass < 2; pass++) {
        float2 q = pass == 0 ? p - float2(3.0, 5.0) : p, cell = floor(q / B);
        if (cell.x < 0.0 || cell.x > 9.0 || cell.y < 0.0 || cell.y > 7.0) continue;
        int i = int(cell.y) * 10 + int(cell.x);
        float v = u.toy[5 + i / 4][i % 4], level = bandAt((cell.x + 0.5) / 10.0, drips);
        float size = v > 0.0 ? 0.0 : v < 0.0 ? smoothstep(-1.0, 0.0, v) : 1.0;
        float2 local = q - (cell + 0.5) * B;
        float d = roundBox(local, (B * 0.5 - 0.7) * size, 3.5 * size);
        if (pass == 0) { c *= 1.0 - 0.45 * smoothstep(3.0, -3.0, d) * step(0.01, size); continue; }
        float3 hue = mix(u.glowA, u.glowB, cell.x / 9.0);
        if (size > 0.01) {
            float2 uv = ((cell + 0.5) * B + local / max(size, 0.05)) / COVER;
            float3 art = cover(uv, turnover(uv * COVER, u), now, next, u);
            float near = smoothstep(4.0, 0.8, -d);
            art *= 1.0 + 0.10 * u.kick + 0.30 * level * level * u.beat;
            art += near * dot(normalize(local / B + 0.0001), normalize(float2(-0.45, -0.9))) * 0.24;
            float in = smoothstep(px, -px, d);
            c = mix(c, art, in);
            u.light += in * (art * 0.18 * level * level * u.beat + hue * (1.0 - size) * 0.6 + hue * near * 0.5 * u.drop);
        }
        if (v > 0.0 && v < 0.30) {                         // the flash of one going
            float t = v / 0.30, m = smoothstep(px, -px, roundBox(local, B * 0.5 * (0.85 + 0.15 * t), 5.0)) * (1.0 - t) * (1.0 - t);
            c = mix(c, mix(hue, float3(1), 0.55), m * 0.85); u.light += hue * m * 0.8;
        }
    }
    // Ball and tail
    float3 flame = mix(mix(u.glowA, float3(1), 0.35), float3(1.0, 0.62, 0.22), saturate(how.y));
    float tail = 0.0;
    for (int i = 0; i < int(how.z); i++) { float4 t = u.toy[25 + i]; float2 d = p - t.xy; tail = max(tail, t.z * smoothstep(5.5 * t.z + px, 0.0, length(d))); }
    c = mix(c, flame, tail * 0.75);
    u.light += flame * tail * (0.35 + 0.5 * saturate(how.y));
    for (int i = 0; i < int(how.x); i++) {
        float4 b = u.toy[2 + i];
        float r = length(p - b.xy), m = smoothstep(b.z + px, b.z - px, r);
        c += flame * 0.30 * exp(-r / 9.0);
        c = mix(c, float3(1), m);
        u.light += flame * (0.9 * m + 0.14 * exp(-r / 12.0));
    }
    // Paddle
    float y = u.floor - 22.0, d = roundBox(p - float2(paddle.x, y + 2.5 * paddle.w), float2(paddle.z, 5.5), 5.5), m = smoothstep(px, -px, d);
    float3 bar = mix(u.glowA, float3(1), 0.25 + 0.6 * paddle.w) * (0.75 + 0.35 * smoothstep(4.0, -5.0, p.y - y));
    c = mix(c * (1.0 - 0.4 * smoothstep(9.0, 0.0, d)), bar, m);
    u.light += u.glowA * (m * (0.25 + 0.4 * u.beat + 0.6 * paddle.w) + 0.10 * exp(-max(d, 0.0) / 8.0));
    float under = smoothstep(u.floor - 6.0, u.floor + 34.0, p.y);
    u.light *= 1.0 - under;
    return mix(c, u.bg, under);
}

// ---- Rain: a misted window with the cover outside. Wipe it.
// One sheet of drops running down. Each lane holds one at a time; it creeps, hangs, then lets go.
void running(float2 p, float W, float pace, float seed, float wet, thread float2 &lens, thread float &drop, thread float &clear, thread Scene &u) {
    float lane = floor(p.x / W), r = hash(float2(lane, seed)), r2 = hash(float2(lane, seed + 9.0));
    float T = u.time * pace * (0.6 + 0.8 * r) + r2 * 17.0, n = floor(T), f = fract(T), r3 = hash(float2(lane + n * 3.1, seed + 4.0));
    if (r3 > wet) return;
    float y = mix(-50.0, 440.0, f + 0.052 * sin(f * TAU * 3.0));
    float amp = 0.20 * W, mid = (lane + 0.5 + 0.22 * (r3 / max(wet, 0.01) - 0.5)) * W;
    #define PATH(yy) (mid + amp * sin((yy) * 0.041 + r3 * 40.0) * 0.7 + amp * 0.3 * sin((yy) * 0.11 + r * 20.0))
    float size = W * (0.17 + 0.10 * r2);
    float2 d = p - float2(PATH(y), y);
    d.y *= d.y < 0.0 ? 0.60 : 1.0;
    float m = smoothstep(size, size * 0.72, length(d));
    if (m > drop) { drop = m; lens = d / size; }
    float above = y - p.y;
    if (above > 0.0) {
        float fade = 1.0 - saturate(above / 190.0), away = abs(p.x - PATH(p.y)), w = size * 0.80 * sqrt(fade);
        clear = max(clear, smoothstep(w, w * 0.55, away) * smoothstep(0.0, 0.35, fade));
        float bead = floor(p.y / 13.0), h = hash(float2(bead, lane + n)), by = (bead + 0.5) * 13.0;      // what it leaves behind
        float2 e = p - float2(PATH(by) + (h - 0.5) * size * 0.7, by);
        float s = size * 0.46 * h * sqrt(fade), b = smoothstep(s, s * 0.6, length(e)) * step(size, above);
        if (b > drop) { drop = b; lens = e / max(s, 0.1); }
    }
    #undef PATH
}
float3 rainTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float swap = turnover(p, u), clear = u.field.sample(s, fieldAt(p)).x, drop = 0.0;
    float2 lens = 0;
    // Small ones that sit and fade, in time with the top of the sound.
    for (int layer = 0; layer < 2; layer++) {
        float G = layer == 0 ? 10.0 : 23.0;
        float2 cell = floor(p / G), j = hash2(cell + float(layer) * 13.0);
        float life = fract(u.time * (0.10 + 0.14 * j.x) + j.y * 7.0), size = G * (0.10 + 0.24 * j.y * j.x) * smoothstep(1.0, 0.7, life) * (0.8 + 0.5 * u.high);
        float2 e = p - (cell + 0.5 + (j - 0.5) * 0.55) * G;
        float m = smoothstep(size, size * 0.65, length(e)) * step(layer == 0 ? 0.70 : 0.55, hash(cell + 3.3)) * smoothstep(0.0, 0.08, life);
        if (m > drop) { drop = m; lens = e / max(size, 0.1); }
    }
    running(p, 43.0, 0.17, 1.0, 0.80, lens, drop, clear, u);
    running(p + float2(13, 90), 27.0, 0.23, 5.0, 0.55 + 0.4 * u.build, lens, drop, clear, u);
    clear = saturate(clear);
    float3 sharp = cover(mirrored(p / COVER), swap, now, next, u);
    float3 fogged = clear < 0.99 ? hazy(p, 17.0, swap, now, next, u) : sharp;
    // Lights outside swell with the beat behind the mist.
    float2 g = p / 62.0, id = floor(g), at = (id + 0.5 + (hash2(id) - 0.5) * 0.7) * 62.0;
    float level = drips[int(hash(id + 5.0) * 13.99)].w, big = 9.0 + 15.0 * level, blob = smoothstep(big, big * 0.72, length(p - at)) * step(0.45, hash(id + 1.7)) * smoothstep(250.0, 120.0, p.y);
    float3 lamp = mix(u.glowA, u.glowB, hash(id + 2.2)) * blob * level * (0.30 + 0.45 * u.beat);
    float3 c = mix(fogged * 0.66 + 0.13 + u.glowA * 0.04, sharp * 1.04, clear) + lamp * (0.8 - 0.4 * clear);
    if (drop > 0.0) {
        float3 n = float3(lens, sqrt(max(1.0 - dot(lens, lens), 0.0)));
        float2 uv = (p - lens * 26.0) / COVER;                              // a drop turns the view upside down
        float3 inside = cover(mirrored(uv), swap, now, next, u) * (0.74 + 0.40 * n.z) + lamp;
        inside += pow(max(dot(n, normalize(float3(-0.45, -0.60, 0.62))), 0.0), 26.0) * 0.8;
        inside *= 1.0 - 0.35 * smoothstep(0.55, 1.0, length(lens)) * step(0.0, -lens.y);
        c = mix(c, inside, drop);
    }
    u.light += lamp * 0.7 + drop * c * 0.05 + u.glowA * 0.25 * shock(length(p - float2(150, 160)), u);
    return settle(c, p, 344.0, u);
}

// ---- Torch: the cover carved in the dark. The pointer is the light.
float relief(float2 p, float swap, Art now, Art next, thread Scene &u) {
    float2 q = folded(p);
    float3 c = cover(q / COVER, swap, now, next, u);
    float light = dot(c, float3(0.3, 0.59, 0.11));
    return light * 0.62 + 0.38 * subject(now, q) * (1.0 - swap);
}
float3 torchTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    float2 wall = p;
    wall.y = min(wall.y, 2.0 * COVER - wall.y);
    float swap = turnover(wall, u), e = 1.7;
    float h = relief(wall, swap, now, next, u);
    float2 slope = float2(relief(wall + float2(e, 0), swap, now, next, u) - relief(wall - float2(e, 0), swap, now, next, u), relief(wall + float2(0, e), swap, now, next, u) - relief(wall - float2(0, e), swap, now, next, u));
    float3 n = normalize(float3(-slope * 3.6, 1.0));
    float3 art = cover(folded(wall) / COVER, swap, now, next, u);
    float3 c = art * (0.055 + 0.03 * u.beat) + u.glowB * 0.012;
    float4 torch = u.toy[0];
    // The torch itself, two slow lamps in the cover's colours, and any lights left by clicks.
    for (int i = 0; i < 7; i++) {
        float3 at, tint;
        float power;
        if (i == 0) { at = float3(torch.xy, 46.0); tint = float3(1.0, 0.95, 0.86); power = 1.45 * torch.z; }
        else if (i < 3) {
            float a = torch.w + float(i) * M_PI_F;
            at = float3(150.0 + 165.0 * cos(a), 150.0 + 120.0 * sin(a * 1.3 + 0.6), 58.0); tint = i == 1 ? u.glowA : u.glowB; power = 0.30 + 0.75 * (i == 1 ? u.low : u.mid) + 0.45 * u.beat;
        } else {
            float4 f = u.toy[i - 2];
            if (f.z <= 0.0) continue;
            at = float3(f.xy, 30.0); tint = mix(u.glowA, u.glowB, f.w) * 0.8 + 0.2; power = 1.1 * smoothstep(0.0, 0.35, f.z);
        }
        float3 way = at - float3(wall, h * 16.0);
        float far = length(way), fall = 1.0 / (1.0 + far * far / 7200.0);
        way /= far;
        float lit = max(dot(n, way), 0.0), shadow = 1.0;
        if (i == 0) {                                      // only the torch throws shadows
            float jitter = hash(p * 1.9);
            for (int k = 0; k < 9; k++) {
                float t = (float(k) + jitter) / 9.0 * 0.62;
                float ray = mix(h * 16.0, at.z, t), ground = relief(mix(wall, at.xy, t), swap, now, next, u) * 16.0;
                shadow = min(shadow, 1.0 - saturate((ground - ray - 0.6) * 0.42));
            }
        }
        float shine = pow(max(dot(n, normalize(way + float3(0, 0, 1))), 0.0), 38.0);
        float3 add = tint * power * fall * shadow * (art * lit * 1.55 + shine * 0.30 * (0.25 + art));
        c += add;
        u.light += add * (i == 0 ? 0.10 : 0.18) + tint * power * exp(-length(p - at.xy) / (i == 0 ? 7.0 : 5.0)) * (i == 0 || i > 2 ? 0.22 : 0.0);
        if (i == 0 || i > 2) c += tint * power * 0.30 * exp(-length(p - at.xy) / 6.0);
    }
    c = c / (1.0 + max(max(c.r, max(c.g, c.b)) - 0.75, 0.0));                 // bright spots roll off instead of clipping
    c *= mix(1.0, 0.30 * smoothstep(376.0, 300.0, p.y), smoothstep(299.0, 303.0, p.y));
    return settle(c, p, 338.0, u);
}

// ---- Fur: stroke it.
float3 furTheme(float2 p, Art now, Art next, constant float4 *drips, thread Scene &u) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 lean = u.field.sample(s, fieldAt(p)).xy;
    float level = bandAt(saturate(p.x / COVER), drips), len = 15.0 + 9.0 * level + 5.0 * u.beat, ragged = smoothstep(296.0, 304.0, p.y);
    float3 c = 0;
    float in = 0.0;
    const int L = 15;
    const float S = 3.3;
    for (int i = 0; i < L; i++) {                          // from the tips down to the skin
        float h = 1.0 - float(i) / float(L);
        float2 q = p - lean * len * h * (0.45 + 0.55 * h), g = q / S, cell = floor(g), j = hash2(cell);
        float tall = 0.42 + 0.58 * hash(cell + 5.5);
        if (h > tall) continue;
        float2 root = (cell + 0.5) * S;
        if (root.y > 303.0) continue;                      // it hangs over the bottom edge
        float up = h / tall;
        if (length(g - cell - 0.5 - (j - 0.5) * 0.80) > 0.62 * (1.0 - 0.72 * up)) continue;
        float2 uv = folded(root) / COVER;
        float3 art = cover(uv, turnover(root, u), now, next, u);
        float bright = (0.26 + 0.86 * up) * (0.84 + 0.30 * j.x);
        bright *= 1.0 + 0.40 * clamp(dot(lean, float2(-0.55, -0.75)), -0.8, 1.0) * up;             // the nap catches light one way
        c = art * bright + pow(up, 6.0) * (0.06 + 0.10 * art);
        u.light += art * up * up * (0.03 + 0.22 * level * level + 0.18 * u.beat * up) + u.glowA * up * 0.35 * u.drop;
        in = 1.0;
        break;
    }
    if (in < 0.5) {
        float3 skin = cover(folded(p) / COVER, turnover(p, u), now, next, u) * 0.17;
        float under = smoothstep(26.0, 0.0, p.y - 303.0);
        c = mix(skin, u.bg * (1.0 - 0.45 * under), ragged);
    }
    return settle(c, p, 348.0, u);
}

// ---- Plasma: a globe of lightning. Touch the glass.
float3 plasmaTheme(float2 at, Art now, Art next, constant float4 *drips, thread Scene &u) {
    const float2 mid = float2(150, 148);
    const float R = 126.0, core = 17.0;
    float2 p = at;
    float shine = 1.0, px = 0.8 / u.scale;
    if (p.y > 322.0) { shine = 0.30 * smoothstep(380.0, 322.0, p.y); p.y = 644.0 - p.y; }
    float4 hand = u.toy[0];
    float time = u.toy[1].x;
    float3 c = hazy(p, 26.0, turnover(p, u), now, next, u) * (0.17 + 0.05 * u.beat);
    float2 d = p - mid;
    float r = length(d);
    // Stand
    float2 b = p - float2(150, 296);
    float wide = 50.0 + 16.0 * smoothstep(-26.0, 26.0, b.y), foot = max(abs(b.x) - wide, abs(b.y) - 26.0);
    float stand = smoothstep(px, -px, foot);
    float3 metal = u.bg * 0.6 + 0.05 + 0.20 * pow(max(cos(b.x / wide * 1.9 + 0.5), 0.0), 6.0) + u.glowA * (0.10 + 0.25 * u.beat) * exp(-(b.y + 26.0) / 9.0);
    c = mix(c, metal, stand);
    u.light += u.glowA * stand * exp(-abs(b.y + 9.0) / 1.2) * (0.3 + 0.7 * u.beat);
    c += u.glowA * stand * exp(-abs(b.y + 9.0) / 1.2) * 0.5;
    float in = smoothstep(R + px, R - px, r);
    if (in > 0.0) {
        float q = r / R, z = sqrt(max(1.0 - q * q, 0.0));
        float2 uv = (mid + d * (0.62 + 0.55 * q * q)) / COVER;                // the cover, seen through the ball
        float3 inside = cover(mirrored(uv), turnover(uv * COVER, u), now, next, u) * (0.30 + 0.10 * u.beat) * (0.55 + 0.45 * z);
        float a = atan2(d.y, d.x), t = saturate((r - core) / (R - core));
        float3 glow = 0;
        float2 toHand = hand.xy - mid;
        float reach = min(length(toHand), R) / R;
        for (int i = 0; i < 9; i++) {
            float4 arc = u.toy[2 + i];
            float len = mix(1.0, max(reach, 0.25), arc.w * smoothstep(0.35, 0.7, arc.w)), k = saturate(t / len);
            if (t > len + 0.03) continue;
            float wander = sin(k * M_PI_F) * 0.95 + 0.10 * k;
            float path = arc.x + wander * (0.62 * (soft2(float2(k * 2.6 - time * 1.1, arc.y)) - 0.5) + 0.26 * (soft2(float2(k * 8.0 - time * 3.0, arc.y + 4.0)) - 0.5) + 0.09 * (soft2(float2(k * 23.0 + time * 6.0, arc.y + 8.0)) - 0.5));
            float gap = abs(fract((a - path) / TAU + 0.5) - 0.5) * TAU * max(r, 4.0);
            float fork = path + smoothstep(0.45, 1.0, k) * 0.34 * (soft2(float2(time * 0.8, arc.y + 13.0)) - 0.35);
            float gap2 = abs(fract((a - fork) / TAU + 0.5) - 0.5) * TAU * max(r, 4.0);
            float power = (arc.z * (0.75 + 0.7 * hand.w) + 0.9 * arc.w) * smoothstep(0.0, 0.05, t) * smoothstep(len + 0.03, len - 0.02, t);
            float thin = exp(-gap / (0.75 + 0.7 * arc.w)) + 0.45 * smoothstep(0.45, 0.6, k) * exp(-gap2 / 0.7), wide_ = exp(-gap / 7.5);
            float3 hue = mix(u.glowA, u.glowB, fract(float(i) * 0.38));
            glow += (mix(hue, float3(1), 0.62) * thin * 1.05 + hue * wide_ * 0.30) * power;
            float end = exp(-abs(t - len) * R / 5.0) * exp(-gap / 9.0);       // where it meets the glass
            glow += mix(hue, float3(1), 0.4) * end * power * 0.8;
        }
        float touch = hand.z * exp(-length(p - hand.xy) / 13.0) * step(length(toHand), R + 12.0);
        glow += mix(u.glowA, float3(1), 0.45) * touch * 0.7;
        inside += glow;
        inside += u.glowA * 0.32 * exp(-max(r - core, 0.0) / 15.0) * (0.7 + 0.7 * u.beat + hand.w);
        float ball = smoothstep(core + px, core - px, r);
        float3 centre = cover(0.5 + d / core * 0.42, 0.0 + (u.progress > 0.5 ? 1.0 : 0.0), now, next, u);
        inside = mix(inside, centre * (0.8 + 0.5 * u.beat) + 0.25 * pow(max(1.0 - length(d / core + float2(0.35, 0.4)), 0.0), 2.0), ball);
        float rim = pow(1.0 - z, 3.5);
        inside += mix(u.glowA, float3(1), 0.25) * rim * (0.40 + 0.45 * u.beat);
        float spot = smoothstep(0.9, 0.2, length((spun(d / R, 0.65) - float2(-0.10, -0.80)) / float2(0.34, 0.075)));
        inside += spot * 0.26;
        c = mix(c, inside, in);
        u.light += in * (min(glow, 2.0) * 0.55 + u.glowA * rim * (0.12 + 0.3 * u.beat));
    } else {
        float near = exp(-(r - R) / 20.0) * (1.0 - stand);
        c += u.glowA * near * (0.12 + 0.22 * u.beat + 0.3 * hand.w);
        u.light += u.glowA * near * (0.03 + 0.10 * u.beat);
    }
    c = mix(u.bg, c, shine);
    u.light *= shine;
    return settle(c, at, 344.0, u);
}
