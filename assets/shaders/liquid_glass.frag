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

vec3 sampleBg(vec2 uv) {
  return texture(uTexture, toUv(uv)).rgb;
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

// Anti-aliased coverage helper matching `faceCover`
float faceCover(float d, float px) {
  return 1.0 - smoothstep(-0.85 * px, 0.85 * px, d);
}

// Crisp rim line helper matching `faceLine`
float faceLine(float d, float width, float px) {
  float line = 7.0 * (faceCover(d - width * 0.173, px) + faceCover(d - width * 0.827, px))
             + 16.0 * faceCover(d - width * 0.5, px);
  return max(line / 30.0 - faceCover(d, px), 0.0);
}

float luma(vec3 c) {
  return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// Golden-angle disk blur (12 taps, fast at 120Hz/144Hz, smooth frosted optics)
vec3 softBlur(vec2 uv, vec2 radiusUv, float gammaExp) {
  vec3 sum = vec3(0.0);
  float total = 0.0;
  for (int i = 0; i < 12; i++) {
    float fi = float(i) + 0.5;
    float r = sqrt(fi / 12.0);
    float a = fi * 2.39996323;
    float w = exp(-1.55 * r * r);
    vec2 offs = vec2(cos(a), sin(a)) * radiusUv * r;
    vec3 c = max(sampleBg(uv + offs), vec3(0.0));
    sum += pow(c, vec3(gammaExp)) * w;
    total += w;
  }
  return pow(max(sum / max(total, 1e-4), vec3(0.0)), vec3(1.0 / gammaExp));
}

void main() {
  vec2 texSize = max(uTexSize, vec2(1.0));
  vec2 fragPx = FlutterFragCoord().xy;

  // Support both full-screen backdrop snapshots (Impeller Vulkan default)
  // and tightly clipped widget-local snapshots (fallback if layer size == uRect.zw).
  vec2 boxSize = max(uRect.zw, vec2(1.0));
  bool isFullBackdrop = (texSize.x > boxSize.x * 1.15 + 8.0) || (texSize.y > boxSize.y * 1.15 + 8.0);
  vec2 boxOrigin = isFullBackdrop ? uRect.xy : (texSize - boxSize) * 0.5;
  vec2 halfSize = boxSize * 0.5;
  vec2 centerPx = boxOrigin + halfSize;
  vec2 local = fragPx - centerPx;
  vec2 uv = fragPx / texSize;

  float halfMin = max(min(halfSize.x, halfSize.y), 1.0);
  float dpr = max(uDpr, 1.0);

  float dist = roundRectSdf(local, halfSize, uRadius);
  float cover = faceCover(dist, 0.9 * dpr);

  if (cover <= 0.001) {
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
  float distCss = dist / dpr;
  float withinCss = within / dpr;
  float halfMinCss = halfMin / dpr;

  // 1. REAL Snell's-law Bezel Refraction (`bezel` + `meniscusProfile` from engine.ts)
  // Curves background pixels inward cleanly along the rounded glass meniscus.
  float bezelBand = min(halfMin * 0.72, 20.0 * dpr);
  float prof = meniscusProfile(within, bezelBand);
  float pullPx = min(halfMin * 0.48, 18.0 * dpr) * prof * uRefract;

  // Subtle convex dome lens magnification toward center
  float dome = 1.0 - smoothstep(0.0, halfMin, within);
  vec2 magUv = (local / texSize) * (-0.038 * dome * uRefract);

  vec2 refrUv = uv - (n * pullPx) / texSize + magUv;

  // 2. REAL Spectral Chromatic Dispersion (7-tap prism RGB split along curved rim, engine.ts)
  vec2 spreadUv = (n * pullPx * uSplit) / texSize;
  float gammaExp = mix(1.4, 0.8, uDark);
  vec2 blurUv = (vec2(0.55 + uFrost * 6.0) * dpr) / texSize;

  vec3 glass;
  if (uFrost > 0.16) {
    vec3 centerBlur = softBlur(refrUv, blurUv, gammaExp);
    if (uSplit > 0.01 && prof > 0.02) {
      float rCh = softBlur(refrUv + spreadUv * 0.78, blurUv * 0.55, gammaExp).r;
      float bCh = softBlur(refrUv - spreadUv * 0.78, blurUv * 0.55, gammaExp).b;
      glass = mix(centerBlur, vec3(rCh, centerBlur.g, bCh), clamp(prof * 1.15, 0.0, 1.0));
    } else {
      glass = centerBlur;
    }
  } else {
    // Crystal liquid mode: 7-tap spectral dispersion matching bilalgursen/liquid-glass
    vec3 a = sampleBg(refrUv + spreadUv);
    vec3 b = sampleBg(refrUv + spreadUv * 0.6667);
    vec3 c = sampleBg(refrUv + spreadUv * 0.3333);
    vec3 d = sampleBg(refrUv);
    vec3 f = sampleBg(refrUv - spreadUv * 0.3333);
    vec3 g = sampleBg(refrUv - spreadUv * 0.6667);
    vec3 k = sampleBg(refrUv - spreadUv);
    vec3 prism = vec3(
      (a.r + b.r * 0.6667 + c.r * 0.3333) * 0.5,
      (b.g * 0.3333 + c.g * 0.6667 + d.g + f.g * 0.6667 + g.g * 0.3333) / 3.0,
      (f.b * 0.3333 + g.b * 0.6667 + k.b) * 0.5
    );
    if (uFrost > 0.01) {
      glass = mix(prism, softBlur(refrUv, blurUv, gammaExp), clamp(uFrost * 3.4, 0.0, 0.48));
    } else {
      glass = prism;
    }
  }

  // 3. bilalgursen/liquid-glass Rec.709 optical tone & vibrancy (glass-surface.tsx)
  float lum = luma(glass);
  float satBoost = mix(1.20, 1.30, uDark);
  float most = max(max(glass.r, glass.g), glass.b);
  float chroma = most - min(min(glass.r, glass.g), glass.b);
  float sat = satBoost * (1.0 - 0.38 * smoothstep(0.12, 0.72, chroma));
  glass = clamp(vec3(lum) + (glass - vec3(lum)) * sat, 0.0, 1.0);

  if (uDark > 0.5) {
    // Delicate crystal glass on dark backgrounds (not chrome, not muddy!)
    float lift = 0.032 + 0.055 * uFrost;
    glass = clamp(vec3(lift) + glass * (0.93 - 0.14 * uFrost), 0.0, 1.0);
    // Faint cool crystal sheen strongest right along the curved meniscus
    glass = mix(glass, vec3(0.92, 0.95, 1.0), 0.032 + 0.045 * prof);
  } else {
    float lift = 0.24 + 0.18 * uFrost;
    glass = clamp(vec3(lift) + glass * (0.76 - 0.18 * uFrost), 0.0, 1.0);
  }

  // Explicit tint (prominent CTAs, badges, or frosted popup panels)
  if (uTint.a > 0.005) {
    vec3 tinted = uTinted > 0.5
        ? uTint.rgb * (0.82 + 0.26 * luma(glass))
        : uTint.rgb * (0.75 + 0.50 * luma(glass));
    glass = mix(glass, clamp(tinted, 0.0, 1.0), uTint.a);
  }

  // 4. Delicate Inner 3D Bevel Shading (no heavy dark center donut on small pills!)
  float bevelShade = smoothstep(0.0, 5.5, withinCss) * (1.0 - smoothstep(5.5, 16.0, withinCss));
  float flank = 1.0 - abs(n.y);
  glass *= 1.0 - 0.055 * bevelShade * (0.6 + 0.4 * flank) * (1.0 - uTinted * 0.6);

  // 5. Silky Directional Specular Key + Echo Rim Light (bilalgursen/liquid-glass `kitLight`)
  vec2 keyDir = normalize(vec2(-0.52, -0.85));
  if (uGlow > 0.01) {
    vec2 ptrVec = normalize(uPointer - vec2(0.5) + vec2(1e-4, 0.0));
    keyDir = normalize(mix(keyDir, ptrVec, 0.55 * uGlow));
  }
  float facing = dot(n, keyDir);
  float keySpec = pow(max(facing, 0.0), 2.8);
  float echoSpec = pow(max(-facing, 0.0), 3.1) * 0.60;
  float rimTerm = keySpec + echoSpec;

  // Delicate inner meniscus sheen (smooth curved glossy highlight)
  float sheenBand = max(1.0 - withinCss / max(min(6.5, halfMinCss * 0.45), 1.0), 0.0);
  float topSheen = max(-n.y, 0.0) * max(1.0 - withinCss / max(halfMinCss * 0.65, 1.0), 0.0);
  float rimGlow = (rimTerm * 0.26 * sheenBand + topSheen * mix(0.20, 0.11, uDark)) * (1.0 - uTinted * 0.4);
  glass += (vec3(1.0) - glass) * rimGlow;

  // Razor-fine 1.05px optical specular rim (delicate crystal edge, zero chalky outline!)
  float edgeLine = faceLine(-distCss, 1.05, 0.85) / max(cover, 1e-4);
  float baseRim = mix(0.42, 0.58, uDark);
  float rimBoost = rimTerm * 0.92 + 0.08 + uGlow * 0.30;
  glass = min(glass + vec3(1.0) * edgeLine * baseRim * rimBoost, vec3(1.0));

  // Fine inner refracted glass thread (~2px inside edge)
  float innerRim = faceLine(-(distCss + 2.0), 0.72, 0.85) / max(cover, 1e-4);
  glass = min(glass + vec3(0.95, 0.98, 1.0) * innerRim * rimTerm * mix(0.16, 0.22, uDark), vec3(1.0));

  // 6. Subtle Warm Bottom Caustic (exact engine.ts `vec3(1.0, 0.92, 0.86)`)
  float down = clamp(n.y, 0.0, 1.0);
  float causticBand = smoothstep(0.0, 2.5, withinCss) * (1.0 - smoothstep(2.5, 9.5, withinCss));
  glass += vec3(1.0, 0.92, 0.86) * causticBand * down * mix(0.16, 0.13, uDark) * (1.0 - uTinted * 0.55);

  // 7. Outer Dark Flanking Hairline (crisp glass edge separation)
  float hair = faceLine(distCss, 0.80, 0.85);
  float hairAlpha = hair * mix(0.20, 0.36, flank) * mix(0.75, 1.0, uDark) * (1.0 - uTinted * 0.55);

  // 8. Interactive Pointer-Originated Press GLOW + LIGHT (`engine.ts`)
  if (uGlow > 0.005) {
    vec2 ptrPx = boxOrigin + uPointer * boxSize;
    float dPtr = length(fragPx - ptrPx) / max(max(boxSize.x, boxSize.y) * 0.72, 1.0);
    float glowField = uGlow * exp(-dPtr * dPtr * 2.4);
    float gl = max(luma(glass), 1e-4);
    glass = clamp(glass * (pow(gl, 1.0 / (1.0 + glowField * 0.55)) / gl), 0.0, 1.0);
    float whiteLight = uGlow * 0.28 * max(1.0 - dPtr, 0.0);
    glass = mix(glass, vec3(1.0), min(whiteLight, 1.0));
  }

  vec3 bg = sampleBg(uv);
  vec3 under = mix(bg, vec3(0.0), clamp(hairAlpha, 0.0, 0.85));
  fragColor = vec4(mix(under, clamp(glass, 0.0, 1.0), cover), 1.0);
}
