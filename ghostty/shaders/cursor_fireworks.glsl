// Power Mode-style typing fireworks.
// Every cursor move (typing, backspace, jumps) bursts particles where the cursor lands;
// MAX_MOVE can leave long jumps to cursor_blaze.glsl instead.
// Shaders keep no state between frames, so only the latest cursor change is drawn:
// typing fast restarts the burst instead of stacking several.

// fragCoord +Y points down on macOS (Metal) and up on Linux (OpenGL); this sets the gravity direction.
const float Y_DOWN = 1.0; // macOS: 1.0, Linux: -1.0

const float DURATION = 0.55;      // burst lifetime (seconds)
const int PARTICLE_COUNT = 24;
// Lengths are in cursor sizes (max(width, height)), speeds in cursor sizes per second.
const float SPEED_MIN = 4.0;
const float SPEED_MAX = 18.0;
const float UPWARD_BIAS = 3.0;    // extra upward launch speed, like Power Mode's fountain
const float DRAG = 6.0;           // linear air drag (1/s): bursts fast, then slows down
const float GRAVITY = 20.0;
const float PARTICLE_SIZE = 0.1;  // core radius at launch; shrinks to 0 over the particle's life
const float HALO_SCALE = 3.0;     // glow radius = core radius * HALO_SCALE
const float HALO_STRENGTH = 0.35;
const float INTENSITY = 1.2;
// Ignore cursor moves longer than this; 0.0 = no limit.
// 1.5 (cursor_blaze's DRAW_THRESHOLD) leaves long jumps to cursor_blaze.glsl.
const float MAX_MOVE = 0.0;
// Particle colors are picked from the theme palette: 9..14 = bright red..bright cyan.
const int PALETTE_FIRST = 9;
const int PALETTE_COUNT = 6;

const float TWO_PI = 6.28318530718;

// PCG3D hash from Jarzynski & Olano, "Hash Functions for GPU Rendering" (JCGT 2020).
uvec3 pcg3d(uvec3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    return v;
}

void mainImage(out vec4 fragColor, in vec2 fragCoord)
{
    fragColor = texture(iChannel0, fragCoord / iResolution.xy);

    // Early exit 1: unfocused window or hidden cursor (TUI redraws), as in cursor_blaze.glsl.
    if (iFocus == 0 || iCursorVisible == 0) {
        return;
    }

    // Early exit 2: the burst is over. Idle frames stop here.
    float t = iTime - iTimeCursorChange;
    if (t >= DURATION) {
        return;
    }
    t = max(t, 0.0);

    // Early exit 3: a size change (block <-> bar, e.g. a vim mode switch), a color-only change,
    // or a move longer than MAX_MOVE (when set) is skipped.
    if (any(notEqual(iCurrentCursor.zw, iPreviousCursor.zw))) {
        return;
    }
    // xy is the -X,+Y corner, so the center is xy + (w, -h) / 2 whichever way +Y points.
    vec2 origin = iCurrentCursor.xy + iCurrentCursor.zw * vec2(0.5, -0.5);
    vec2 previousCenter = iPreviousCursor.xy + iPreviousCursor.zw * vec2(0.5, -0.5);
    vec2 move = origin - previousCenter;
    float moveSq = dot(move, move);
    float unit = max(iCurrentCursor.z, iCurrentCursor.w);
    float maxMove = MAX_MOVE * unit;
    if (moveSq == 0.0 || (MAX_MOVE > 0.0 && moveSq > maxMove * maxMove)) {
        return;
    }

    // Motion under linear drag k and gravity g, shared by every particle:
    // p(t) = v0 * spread + g * fall, spread = (1 - e^-kt) / k, fall = (t - spread) / k.
    float spread = (1.0 - exp(-DRAG * t)) / DRAG;
    float fall = (t - spread) / DRAG;

    // Early exit 4: pixels that no particle (or its glow) can reach yet.
    vec2 toPixel = fragCoord - origin;
    float reach = unit * ((SPEED_MAX + UPWARD_BIAS) * spread + GRAVITY * fall + PARTICLE_SIZE * HALO_SCALE) + 1.0;
    if (dot(toPixel, toPixel) > reach * reach) {
        return;
    }

    vec2 down = vec2(0.0, Y_DOWN);
    vec2 drop = down * (unit * GRAVITY * fall);
    uint seed = floatBitsToUint(iTimeCursorChange); // a new pattern on every keystroke
    vec3 glow = vec3(0.0);

    for (int i = 0; i < PARTICLE_COUNT; i++) {
        uvec3 h = pcg3d(uvec3(seed, uint(i), 0x9E3779B9u));
        vec3 r = vec3(h) / 4294967296.0;

        // Each particle lives 60-100% of DURATION, so they don't all vanish at once.
        float life = t / (DURATION * mix(0.6, 1.0, r.z));
        if (life >= 1.0) {
            continue;
        }

        float angle = r.x * TWO_PI;
        vec2 v0 = mix(SPEED_MIN, SPEED_MAX, r.y) * vec2(cos(angle), sin(angle)) - down * UPWARD_BIAS;
        vec2 pos = unit * spread * v0 + drop;
        float d = distance(toPixel, pos);

        float radius = unit * PARTICLE_SIZE * (1.0 - life);
        float core = 1.0 - smoothstep(radius - 1.0, radius + 1.0, d);
        float halo = 1.0 - smoothstep(0.0, radius * HALO_SCALE, d);
        float fade = 1.0 - life * life;

        vec3 color = iPalette[PALETTE_FIRST + int(h.z % uint(PALETTE_COUNT))];
        glow += mix(color, vec3(1.0), core * 0.6) * (core + HALO_STRENGTH * halo * halo) * fade;
    }

    fragColor.rgb = min(fragColor.rgb + glow * INTENSITY, 1.0);
}
