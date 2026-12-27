#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

// Float indices 0..1 are auto-bound by Flutter Impeller ImageFilter.shader
// to the dimensions of the captured backdrop texture (in physical pixels).
uniform vec2 uTexSize;

// Widget bounds in physical screen pixels: (left, top, width, height)
// Float indices 2..5
uniform vec4 uRect;
// Float index 6: corner radius in physical px
uniform float uRadius;
// Float index 7: devicePixelRatio
uniform float uDpr;
// Float index 8: 1.0 dark mode, 0.0 light mode
uniform float uDark;
// Float index 9: 1.0 tinted prominent button, 0.0 glass
uniform float uTinted;
// Float indices 10..13: explicit tint rgba
uniform vec4 uTint;
// Float indices 14..15: normalized pointer pos (0..1) inside uRect
uniform vec2 uPointer;
// Float index 16: press glow intensity (0..1)
uniform float uGlow;
// Float index 17: refraction strength multiplier
uniform float uRefract;
// Float index 18: frost blur amount (0 = crystal clear, 1 = heavy frost)
uniform float uFrost;
// Float index 19: chromatic dispersion split ratio along curved rim
uniform float uSplit;

// Sampler 0 is auto-bound by Flutter Impeller to the live backdrop snapshot.
uniform sampler2D uTexture;

out vec4 fragColor;

vec2 toUv(vec2 uv) {
  uv = clamp(uv, vec2(0.001), vec2(0.999));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return uv;
}

vec3 themeFallback() {
  return uDark > 0.5 ? vec3(0.11, 0.11, 0.13) : vec3(0.96, 0.95, 0.935);
}

// Alpha-safe backdrop read: NEVER lets transparent (0,0,0,0) saveLayer/Opacity/PageRoute
// pixels leak pure black into buttons or switches!
vec3 sampleBg(vec2 uv) {
  vec4 s = texture(uTexture, toUv(uv));
  vec3 fb = themeFallback();
  if (s.a < 0.04) return fb;
  vec3 rgb = clamp(s.rgb / max(s.a, 0.04), 0.0, 1.0);
  return mix(fb, rgb, smoothstep(0.04, 0.72, s.a));
}

// Smooth capsule / rounded rectangle SDF matching bilalgursen/liquid-glass
float roundRectSdf(vec2 p, vec2 halfSize, float r) {
  float rr = min(r, min(halfSize.x, halfSize.y));
  vec2 q = abs(p) - halfSize + rr;
  return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - rr;
}

// Exact meniscus bevel curve from bilalgursen/liquid-glass `engine.ts` (`tabProfile` / Glisse optics)
float meniscusProfile(float within, float band) {
  float t = clamp(within / max(band, 1e-4), 0.0, 1.0);
  return 1.0 - sqrt(t * (2.0 - t));
}

float faceCover(float d, float px) {
  return 1.0 - smoothstep(-0.85 * px, 0.85 * px, d);
}

float faceLine(float d, float width, float px) {
  float line = 7.0 * (faceCover(d - width * 0.173, px) + faceCover(d - width * 0.827, px))
             + 16.0 * faceCover(d - width * 0.5, px);
  return max(line / 30.0 - faceCover(d, px), 0.0);
}

float luma(vec3 c) {
  return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// Fast 8-tap golden-angle disk blur (smooth & fast at 120Hz/144Hz)
vec3 fastBlur(vec2 uv, vec2 radiusUv) {
  vec3 sum = sampleBg(uv) * 1.35;
  float total = 1.35;
  for (int i = 0; i < 8; i++) {
    float fi = float(i) + 0.5;
    float r = sqrt(fi / 8.0);
    float a = fi * 2.39996323;
    float w = exp(-1.35 * r * r);
    sum += sampleBg(uv + vec2(cos(a), sin(a)) * radiusUv * r) * w;
    total += w;
  }
  return sum / max(total, 1e-4);
}

void main() {
  vec2 texSize = max(uTexSize, vec2(1.0));
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 uv = fragPx / texSize;

  // Support both full-screen backdrop snapshots (Impeller Vulkan default)
  // and tightly clipped widget-local snapshots.
  vec2 boxSize = max(uRect.zw, vec2(1.0));
  bool isFullBackdrop = (texSize.x > boxSize.x * 1.12 + 8.0) || (texSize.y > boxSize.y * 1.12 + 8.0);
  vec2 boxOrigin = isFullBackdrop ? uRect.xy : (texSize - boxSize) * 0.5;
  vec2 halfSize = boxSize * 0.5;
  vec2 centerPx = boxOrigin + halfSize;
  vec2 local = fragPx - centerPx;

  float halfMin = max(min(halfSize.x, halfSize.y), 1.0);
  float dpr = max(uDpr, 1.0);

  // Never paint an opaque dark hairline outside the SDF (outer rim lives cleanly on Flutter's BoxDecoration!)
  float dist = roundRectSdf(local, halfSize, uRadius);
  if (dist > 1.2 * dpr) {
    fragColor = texture(uTexture, toUv(uv));
    return;
  }

  // Exact inward/outward SDF surface normal
  float eps = 0.8 * dpr;
  float dx = roundRectSdf(local + vec2(eps, 0.0), halfSize, uRadius)
           - roundRectSdf(local - vec2(eps, 0.0), halfSize, uRadius);
  float dy = roundRectSdf(local + vec2(0.0, eps), halfSize, uRadius)
           - roundRectSdf(local - vec2(0.0, eps), halfSize, uRadius);
  vec2 n = normalize(vec2(dx, dy) + vec2(1e-6, 0.0));

  float within = max(-dist, 0.0);
  float withinCss = within / dpr;
  float halfMinCss = halfMin / dpr;
  float distCss = dist / dpr;

  // 1. REAL Snell's-law Bezel Refraction (`bezel` + `meniscusProfile` from engine.ts)
  float bezelBand = min(halfMin * 0.72, 20.0 * dpr);
  float prof = meniscusProfile(within, bezelBand);
  float pullPx = min(halfMin * 0.44, 17.0 * dpr) * prof * uRefract;

  // Subtle convex dome lens magnification toward center
  float dome = 1.0 - smoothstep(0.0, halfMin, within);
  vec2 magUv = (local / texSize) * (-0.032 * dome * uRefract);
  vec2 refrUv = uv - (n * pullPx) / texSize + magUv;

  // 2. FAST Spectral Chromatic Dispersion (5-tap crystal / 8-tap frosted)
  vec2 spreadUv = (n * pullPx * uSplit) / texSize;
  vec2 blurUv = (vec2(0.5 + uFrost * 5.8) * dpr) / texSize;

  vec3 glass;
  if (uFrost > 0.16) {
    vec3 centerBlur = fastBlur(refrUv, blurUv);
    if (uSplit > 0.01 && prof > 0.03) {
      float rCh = sampleBg(refrUv + spreadUv * 0.85).r;
      float bCh = sampleBg(refrUv - spreadUv * 0.85).b;
      glass = mix(centerBlur, vec3(rCh, centerBlur.g, bCh), clamp(prof * 0.80, 0.0, 0.70));
    } else {
      glass = centerBlur;
    }
  } else {
    vec3 g = sampleBg(refrUv);
    vec3 r1 = sampleBg(refrUv + spreadUv);
    vec3 b1 = sampleBg(refrUv - spreadUv);
    vec3 r2 = sampleBg(refrUv + spreadUv * 0.5);
    vec3 b2 = sampleBg(refrUv - spreadUv * 0.5);
    vec3 prism = vec3(
      (r1.r + r2.r * 0.65 + g.r * 0.35) * 0.5,
      g.g,
      (b1.b + b2.b * 0.65 + g.b * 0.35) * 0.5
    );
    glass = uFrost > 0.01
        ? mix(prism, fastBlur(refrUv, blurUv), clamp(uFrost * 3.0, 0.0, 0.42))
        : prism;
  }

  // 3. bilalgursen/liquid-glass Rec.709 optical tone & vibrancy (rock-solid light & dark!)
  float lum = luma(glass);
  float satBoost = mix(1.14, 1.24, uDark);
  float most = max(max(glass.r, glass.g), glass.b);
  float chroma = most - min(min(glass.r, glass.g), glass.b);
  float sat = satBoost * (1.0 - 0.38 * smoothstep(0.12, 0.72, chroma));
  glass = clamp(vec3(lum) + (glass - vec3(lum)) * sat, 0.0, 1.0);

  if (uDark > 0.5) {
    float lift = 0.035 + 0.045 * uFrost;
    glass = clamp(vec3(lift) + glass * (0.93 - 0.14 * uFrost), 0.0, 1.0);
    glass = mix(glass, vec3(0.92, 0.95, 1.0), 0.030 + 0.038 * prof);
  } else {
    // Airy crystal light glass — never muddy or black even over dark edges!
    float lift = 0.38 + 0.16 * uFrost;
    glass = clamp(vec3(lift) + glass * (0.62 - 0.16 * uFrost), 0.0, 1.0);
    glass = mix(glass, vec3(1.0), 0.14 + 0.08 * prof);
  }

  // Explicit tint (prominent colored accents, badges, frosted panels)
  if (uTint.a > 0.005) {
    vec3 tinted = uTinted > 0.5
        ? uTint.rgb * (0.84 + 0.22 * luma(glass))
        : uTint.rgb * (0.82 + 0.32 * luma(glass));
    glass = mix(glass, clamp(tinted, 0.0, 1.0), uTint.a);
  }

  // 4. Delicate Inner 3D Bevel Shading
  float bevelShade = smoothstep(0.0, 5.5, withinCss) * (1.0 - smoothstep(5.5, 15.0, withinCss));
  float flank = 1.0 - abs(n.y);
  glass *= 1.0 - mix(0.025, 0.048, uDark) * bevelShade * (0.6 + 0.4 * flank) * (1.0 - uTinted * 0.65);

  // 5. Silky Directional Specular Key + Echo Rim Light (follows pointer when pressed!)
  vec2 keyDir = normalize(vec2(-0.52, -0.85));
  if (uGlow > 0.01) {
    vec2 ptrVec = normalize(uPointer - vec2(0.5) + vec2(1e-4, 0.0));
    keyDir = normalize(mix(keyDir, ptrVec, 0.72 * uGlow));
  }
  float facing = dot(n, keyDir);
  float keySpec = pow(max(facing, 0.0), 2.7);
  float echoSpec = pow(max(-facing, 0.0), 3.0) * 0.62;
  float rimTerm = keySpec + echoSpec;

  float sheenBand = max(1.0 - withinCss / max(min(6.5, halfMinCss * 0.45), 1.0), 0.0);
  float topSheen = max(-n.y, 0.0) * max(1.0 - withinCss / max(halfMinCss * 0.65, 1.0), 0.0);
  float rimGlow = (rimTerm * 0.26 * sheenBand + topSheen * mix(0.24, 0.12, uDark)) * (1.0 - uTinted * 0.35);
  glass += (vec3(1.0) - glass) * rimGlow;

  // Razor-fine 1.0px inner specular glint (zero dark seam!)
  float edgeLine = faceLine(-distCss, 1.0, 0.85);
  float baseRim = mix(0.55, 0.58, uDark);
  float rimBoost = rimTerm * 0.90 + 0.08 + uGlow * 0.38;
  glass = min(glass + vec3(1.0) * edgeLine * baseRim * rimBoost, vec3(1.0));

  // Fine inner refracted glass thread (~2px inside edge)
  float innerRim = faceLine(-(distCss + 2.0), 0.7, 0.85);
  glass = min(glass + vec3(0.95, 0.98, 1.0) * innerRim * rimTerm * mix(0.18, 0.22, uDark), vec3(1.0));

  // 6. Subtle Warm Bottom Caustic (exact engine.ts `vec3(1.0, 0.92, 0.86)`)
  float down = clamp(n.y, 0.0, 1.0);
  float causticBand = smoothstep(0.0, 2.5, withinCss) * (1.0 - smoothstep(2.5, 9.5, withinCss));
  glass += vec3(1.0, 0.92, 0.86) * causticBand * down * mix(0.14, 0.12, uDark) * (1.0 - uTinted * 0.55);

  // 7. Interactive Pointer-Originated Press GLOW + LIGHT (`engine.ts`)
  if (uGlow > 0.005) {
    vec2 ptrPx = boxOrigin + uPointer * boxSize;
    float dPtr = length(fragPx - ptrPx) / max(max(boxSize.x, boxSize.y) * 0.68, 1.0);
    float glowField = uGlow * exp(-dPtr * dPtr * 2.2);
    glass = mix(glass, vec3(1.0), clamp(glowField * mix(0.24, 0.32, uDark), 0.0, 0.45));
  }

  fragColor = vec4(clamp(glass, 0.0, 1.0), 1.0);
}
