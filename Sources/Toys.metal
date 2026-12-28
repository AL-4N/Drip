
// ---- Moving parts too many for the processor: loose bits, wet paint, fur and misted glass.
// Joined on after Overlay.metal. Fields cover the same ground as Swarm's squares.

struct Stir {
    float4 hand;        // x, y now, x, y last frame
    float4 push;        // the hand's speed each way, how firmly it holds, how long it's been held down
    float4 clock;       // seconds since last frame, time, beat, kick landing now
    float4 mood;        // drop landing now, just let go, calm, specks a side
    float4 sound;       // low, mid, high, next cover 0...1
    float4 ripples[4];  // x, y, age, strength
    float4 tintA, tintB;
    float4 more;        // how loose the bits are, 1 to put everything back where it belongs
};
constant float2 FIELD_SIZE = float2(720, 480);
typedef texture2d<float> Tex2;
typedef texture2d<float, access::write> Out2;
constexpr sampler fieldSampler(filter::linear, address::clamp_to_edge);

float2 spotOf(uint2 at, Out2 out) { return (float2(at) + 0.5) / float2(out.get_width(), out.get_height()) * FIELD_SIZE + SWARM_FROM; }
float2 fieldAt(float2 p) { return (p - SWARM_FROM) / FIELD_SIZE; }
// How close a point is to the path the hand took since last frame.
float nearHand(float2 p, constant Stir &s, float size) {
    float2 way = s.hand.xy - s.hand.zw;
    float2 d = p - (s.hand.zw + way * saturate(dot(p - s.hand.zw, way) / max(dot(way, way), 0.001)));
    return exp(-dot(d, d) / (size * size));
}
// The push of rings running outward from clicks and drops.
float2 ringPush(float2 p, constant Stir &s) {
    float2 all = 0;
    for (int i = 0; i < 4; i++) {
        float4 w = s.ripples[i];
        if (w.z > 1.2 || w.w <= 0.0) continue;
        float2 d = p - w.xy;
        float far = length(d), x = (far - w.z * 330.0) / 26.0;
        all += d / max(far, 1.0) * exp(-x * x) * w.w * exp(-w.z * 2.4);
    }
    return all;
}

// ---- Scatter: every bit remembers its place in the cover and is pulled back to it.
struct Bit { float4 at, turn; };                           // x, y, speed each way | angle, spin, how far from home, spare

kernel void moveBits(uint i [[thread_position_in_grid]], device Bit *bits [[buffer(0)]], device atomic_uint *bins [[buffer(1)]], device Speck *specks [[buffer(2)]], constant Stir &s [[buffer(3)]]) {
    uint side = uint(s.mood.w);
    float2 cell = float2(i % side, i / side), home = (cell + 0.5) / float(side) * 300.0;
    float r = hash(cell), r2 = hash(cell + 51.3), dt = s.clock.x;
    Bit b = bits[i];
    if (s.more.y > 0.5) { b.at = float4(home, 0, 0); b.turn = 0; }
    float2 p = b.at.xy, v = b.at.zw, away = home - float2(150, 150), out = away / max(length(away), 1.0);

    float loose = s.more.x;                                // after a blast they drift before they're called back
    float2 f = (home - p) * mix(74.0, 5.0, loose) * (0.6 + 0.8 * r) - v * mix(9.5, 1.6, loose);
    float near = nearHand(p, s, 27.0 + 0.018 * length(s.push.xy));
    float2 d = p - s.hand.xy;
    float far = max(length(d), 0.5);
    if (s.push.w <= 0.0) { f += (d / far * 5200.0 + s.push.xy * 7.5) * near * s.push.z; }
    else {                                                 // held down: they leave home and circle the pointer
        float ring = 26.0 + 88.0 * r2;
        f = -d / far * (far - ring) * 90.0 * s.push.w + float2(-d.y, d.x) / far * 2300.0 * s.push.w - v * 4.6 + (home - p) * 8.0 * (1.0 - s.push.w);
    }
    f += ringPush(p, s) * 9000.0 * (0.4 + r);
    v += f * dt;
    float2 any = float2(r - 0.5, r2 - 0.5);
    v += (out * (0.2 + r) + any) * 300.0 * s.clock.w * s.mood.z * smoothstep(0.86, 0.97, r2);       // a kick knocks some of them loose
    v += (out * (240.0 + 620.0 * r) + any * 500.0) * s.mood.x;
    v += d / far * (200.0 + 900.0 * r) * s.mood.y * exp(-far / 160.0);
    float fast = length(v);
    if (fast > 1400.0) v *= 1400.0 / fast;
    p += v * dt;
    p = clamp(p, SWARM_FROM + 4.0, SWARM_FROM + FIELD_SIZE - 4.0);
    float gone = length(p - home);
    b.turn.y += (any.x * fast * 0.10 - b.turn.y * 3.0) * dt;
    b.turn.x = (b.turn.x + b.turn.y * dt * 6.0) * exp(-dt * (gone < 6.0 ? 9.0 : 0.2));
    b.turn.z = gone;
    b.at = float4(p, v);
    bits[i] = b;

    float half_ = 150.0 / float(side), off = smoothstep(0.4, 7.0, gone), size = half_ * mix(1.12, 0.86, off);
    Speck k;
    k.at = float4(p, size, off);
    k.colour = float4(home, b.turn.x, smoothstep(r * 0.6, r * 0.6 + 0.4, s.sound.w));
    specks[i] = k;
    float reach = size * (off > 0.01 ? 1.42 : 1.0);
    int2 from = max(int2(floor((p - reach - SWARM_FROM) / SWARM_CELL)), int2(0)), to = min(int2(floor((p + reach - SWARM_FROM) / SWARM_CELL)), int2(SWARM_X - 1, SWARM_Y - 1));
    uint word = i / 32;
    for (int cy = from.y; cy <= to.y; cy++) for (int cx = from.x; cx <= to.x; cx++) {
        uint base = uint(cy * SWARM_X + cx) * SWARM_STRIDE;
        atomic_fetch_or_explicit(&bins[base + word / 32], 1u << (word % 32), memory_order_relaxed);
        atomic_fetch_or_explicit(&bins[base + 12 + word], 1u << (i % 32), memory_order_relaxed);
    }
}

// ---- Fluid: how fast the paint moves, and where each spot's colour came from.
kernel void stir(uint2 at [[thread_position_in_grid]], Tex2 flow [[texture(0)]], Tex2 ink [[texture(1)]], Out2 out [[texture(2)]], Out2 inkOut [[texture(3)]], constant Stir &s [[buffer(3)]]) {
    float2 p = spotOf(at, out);
    float dt = s.clock.x, t = s.clock.y;
    float2 v = flow.sample(fieldSampler, fieldAt(p)).xy, back = p - v * dt;
    float4 f = flow.sample(fieldSampler, fieldAt(back));
    float2 speed = f.xy * exp(-dt * 0.9), from = (f.zw - v * dt) * exp(-dt / 0.95);      // it slowly runs back into the picture
    float near = nearHand(p, s, 23.0) * s.push.z;
    speed += (s.push.xy * 1.15 - speed) * near * min(dt * 20.0, 1.0);
    float2 d = p - s.hand.xy;
    if (s.push.w > 0.0) speed += (float2(-d.y, d.x) * 7.5 - d * 1.2 - speed) * s.push.w * exp(-dot(d, d) / 9000.0) * min(dt * 9.0, 1.0);
    speed += d / max(length(d), 1.0) * 1500.0 * s.mood.y * exp(-dot(d, d) / 9000.0);
    speed += ringPush(p, s) * 3600.0 * dt;
    // Each kick is a jet from below, somewhere new; a slow turning keeps it all alive in between.
    float3 dye = 0;
    float n = floor(t * 1.7), x = 150.0 + 190.0 * (hash(float2(n, 3.0)) - 0.5);
    float2 j = p - float2(x, 285.0);
    float jet = exp(-dot(j, j) / 1300.0) * s.clock.w * s.mood.z;
    speed += float2(200.0 * (hash(float2(n, 8.0)) - 0.5), -430.0) * jet;
    dye += mix(s.tintA.rgb, s.tintB.rgb, hash(float2(n, 5.0))) * jet * 0.8;
    float2 c = p - float2(150, 150);
    speed += c / max(length(c), 20.0) * 420.0 * s.mood.x * exp(-dot(c, c) / 22000.0);
    float a = noise(p * 0.011 + float2(t * 0.10, 0)) * TAU * 1.6;
    speed += float2(cos(a), sin(a)) * (20.0 + 85.0 * s.sound.y) * dt * s.mood.z * step(0.0001, s.sound.x + s.sound.y);
    float fast = length(speed);
    if (fast > 1500.0) speed *= 1500.0 / fast;
    dye += mix(s.tintB.rgb, s.tintA.rgb, 0.5 + 0.5 * sin(t * 1.3)) * near * min(length(s.push.xy) / 700.0, 1.2) * dt * 9.0;
    float2 edge = min(p - SWARM_FROM, SWARM_FROM + FIELD_SIZE - p);
    speed *= smoothstep(0.0, 14.0, min(edge.x, edge.y));
    out.write(s.more.y > 0.5 ? float4(0) : float4(speed, clamp(from, -260.0, 260.0)), at);
    inkOut.write(s.more.y > 0.5 ? float4(0) : float4(min(ink.sample(fieldSampler, fieldAt(back)).rgb * exp(-dt / 0.75) + dye, 2.0), 1), at);
}
// Paint can't pile up or leave a hole: work out the pressure that stops it, and take that away.
kernel void press(uint2 at [[thread_position_in_grid]], Tex2 flow [[texture(0)]], Tex2 before [[texture(1)]], Out2 out [[texture(2)]]) {
    int2 top = int2(flow.get_width(), flow.get_height()) - 1, i = int2(at);
    #define V(a, b) flow.read(uint2(clamp(i + int2(a, b), int2(0), top))).xy
    float spread = 0.5 * (V(1, 0).x - V(-1, 0).x + V(0, 1).y - V(0, -1).y);
    #undef V
    out.write(float4(before.read(at).x * 0.8, spread, 0, 0), at);
}
kernel void even(uint2 at [[thread_position_in_grid]], Tex2 from [[texture(0)]], Out2 out [[texture(2)]]) {
    int2 top = int2(from.get_width(), from.get_height()) - 1, i = int2(at);
    #define P(a, b) from.read(uint2(clamp(i + int2(a, b), int2(0), top))).x
    float spread = from.read(at).y;
    out.write(float4((P(1, 0) + P(-1, 0) + P(0, 1) + P(0, -1) - spread) * 0.25, spread, 0, 0), at);
    #undef P
}
kernel void settleFlow(uint2 at [[thread_position_in_grid]], Tex2 flow [[texture(0)]], Tex2 from [[texture(1)]], Out2 out [[texture(2)]]) {
    int2 top = int2(from.get_width(), from.get_height()) - 1, i = int2(at);
    #define P(a, b) from.read(uint2(clamp(i + int2(a, b), int2(0), top))).x
    float4 f = flow.read(at);
    f.xy -= 0.5 * float2(P(1, 0) - P(-1, 0), P(0, 1) - P(0, -1));
    #undef P
    out.write(f, at);
}

// ---- Fur: which way each patch leans, on a spring.
kernel void comb(uint2 at [[thread_position_in_grid]], Tex2 fur [[texture(0)]], Out2 out [[texture(2)]], constant Stir &s [[buffer(3)]]) {
    float2 p = spotOf(at, out);
    float dt = s.clock.x, t = s.clock.y;
    float4 f = fur.read(at);
    if (s.more.y > 0.5) f = 0;
    float wind = noise(p * 0.013 + float2(-t * 0.9, t * 0.25)) - 0.5;
    float2 rest = float2(0.10 + 0.75 * wind * (0.4 + s.sound.y), 0.42 + 0.35 * wind);
    float2 force = (rest - f.xy) * 26.0 - f.zw * 5.6;
    float near = nearHand(p, s, 21.0) * s.push.z;
    f.zw += clamp(s.push.xy / 260.0, -4.0, 4.0) * near * dt * 95.0;
    float2 d = p - s.hand.xy;
    if (s.push.w > 0.0) force += (float2(-d.y, d.x) * 0.020 - d * 0.012) * s.push.w * exp(-dot(d, d) / 12000.0) * 120.0;
    force += ringPush(p, s) * 210.0;
    float2 c = p - float2(150, 150), way = c / max(length(c), 1.0);
    f.zw += force * dt + way * (3.2 * s.clock.w * s.mood.z + 15.0 * s.mood.x) + d / max(length(d), 1.0) * 14.0 * s.mood.y * exp(-dot(d, d) / 15000.0);
    f.xy += f.zw * dt;
    float bent = length(f.xy);
    if (bent > 1.35) f.xy *= 1.35 / bent;
    out.write(f, at);
}

// ---- Rain: how clear the glass has been wiped. It mists over again.
kernel void mist(uint2 at [[thread_position_in_grid]], Tex2 glass [[texture(0)]], Out2 out [[texture(2)]], constant Stir &s [[buffer(3)]]) {
    float2 p = spotOf(at, out);
    float dt = s.clock.x, clear = s.more.y > 0.5 ? 0.0 : glass.read(at).x;
    clear = max(clear - dt / 8.0, 0.0);
    float moving = smoothstep(5.0, 60.0, length(s.push.xy));
    clear = max(clear, smoothstep(0.30, 0.62, nearHand(p, s, 21.0)) * s.push.z * moving);
    float2 ring = ringPush(p, s);
    clear = max(clear, saturate(length(ring) * 1.6));
    float2 d = p - s.hand.xy;
    clear = max(clear, smoothstep(130.0 * s.push.w + 4.0, 130.0 * s.push.w - 14.0, length(d)) * step(0.01, s.push.w));
    clear = max(clear, s.mood.x);
    out.write(float4(clear, 0, 0, 1), at);
}
