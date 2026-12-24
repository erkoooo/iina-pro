//
//  ProShader.swift
//  IINA Pro
//
//  What the graphics chip does with a picture, step by step. One text for both engines: ProLens turns it into Metal, for mpv it becomes a shader file.
//  In every step T(name, place) reads a picture, S(name) is its size, pos the place from 0 to 1, px the pixel, own the size of the new picture.
//

import Foundation

/// One step: the picture it makes, how large that is, what it reads.
struct ProStep {
  let name: String, size: String, reads: [String], body: String
}

enum ProShader {
  static let common = #"""
#define luma(c) dot((c), vec3(0.299, 0.587, 0.114))
vec3 toYUV(vec3 c) { float y = luma(c); return vec3(y, c.b - y, c.r - y); }
vec3 toRGB(vec3 c) { float r = c.x + c.z, b = c.x + c.y; return vec3(r, (c.x - 0.299 * r - 0.114 * b) / 0.587, b); }
vec2 turned(vec2 p, float n) { return n < 0.5 ? p : n < 1.5 ? vec2(p.y, 1.0 - p.x) : n < 2.5 ? 1.0 - p : vec2(1.0 - p.y, p.x); }
float bell(float x, float s) { return exp(-0.5 * x * x / (s * s)); }
float dct(float k, float n) { return (k < 0.5 ? 0.35355339 : 0.5) * cos((2.0 * n + 1.0) * k * 0.19634954); }
vec2 noise(vec2 p, float t) {
  uint x = uint(p.x) * 1664525u + 1013904223u, y = uint(p.y) * 1664525u + 1013904223u, z = uint(t) * 1664525u + 1013904223u;
  x += y * z; y += z * x; z += x * y; x ^= x >> 16u; y ^= y >> 16u; z ^= z >> 16u; x += y * z; y += z * x;
  return sqrt(-2.0 * log(max(float(x) / 4294967296.0, 1e-6))) * vec2(cos(float(y) * 1.4629181e-9), sin(float(y) * 1.4629181e-9));
}
vec4 cubic(float x) {
  float a = -0.75, y = 1.0 - x, p = x + 1.0, u = ((a * p - 5.0 * a) * p + 8.0 * a) * p - 4.0 * a, v = ((a + 2.0) * x - (a + 3.0)) * x * x + 1.0, w = ((a + 2.0) * y - (a + 3.0)) * y * y + 1.0;
  return vec4(u, v, w, 1.0 - u - v - w);
}
"""#

  private static let text = #"""
//# pass SMALL ds MAIN
// Smaller, and every pixel of the source counts.
vec2 gap = max(vec2(0.0), S(MAIN) / own - 1.0) / 4.0; vec4 sum = vec4(0.0);
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += T(MAIN, pos + (vec2(float(i), float(j)) - 1.5) * gap / S(MAIN));
return sum / 16.0;
//# pass BLURH work SMALL
vec3 sum = vec3(0.0); float all = 0.0;
for (int i = -11; i <= 11; i++) { float w = bell(float(i), 3.4); sum += w * T(SMALL, pos + vec2(float(i), 0.0) / own).rgb; all += w; }
return vec4(sum / all, 1.0);
//# pass BLUR work BLURH
vec3 sum = vec3(0.0); float all = 0.0;
for (int i = -11; i <= 11; i++) { float w = bell(float(i), 3.4); sum += w * T(BLURH, pos + vec2(0.0, float(i)) / own).rgb; all += w; }
return vec4(sum / all, 1.0);
//# four ROW pad SMALL
// Blocks of 8 x 8 at 16 places. Four of them fit into one picture, one for each colour.
float line[15]; vec4 sum = vec4(0.0);
for (int i = 0; i < 15; i++) line[i] = luma(T(SMALL, (px + vec2(float(i) - 15.0, -8.0) + 0.5) / S(SMALL)).rgb);
for (int c = 0; c < 4; c++) { float u = mod(px.x + 2.0 * float(c), 8.0), v = 0.0; for (int n = 0; n < 8; n++) v += dct(u, float(n)) * line[7 - int(u) + n]; sum[c] = v; }
return sum;
//# four COL pad ROW#
// What is weak in a block only comes from the compression.
float v = mod(px.y + 2.0 * FOUR, 8.0); vec4 sum = vec4(0.0), u = mod(vec4(px.x) + vec4(0.0, 2.0, 4.0, 6.0), 8.0);
for (int n = 0; n < 8; n++) sum += dct(v, float(n)) * T(ROW#, vec2(pos.x, (px.y - v + float(n) + 0.5) / own.y));
return sum * max(step(vec4(k0.x), abs(sum)), v < 0.5 ? vec4(1.0) - step(vec4(0.5), u) : vec4(0.0));
//# four BACK pad COL#
float n = mod(px.y + 2.0 * FOUR, 8.0); vec4 sum = vec4(0.0);
for (int v = 0; v < 8; v++) sum += dct(float(v), n) * T(COL#, vec2(pos.x, (px.y - n + float(v) + 0.5) / own.y));
return sum;
//# four LINE ds BACK#
vec4 line[15]; float sum = 0.0;
for (int i = 0; i < 15; i++) line[i] = T(BACK#, (px + vec2(float(i) + 1.0, 8.0) + 0.5) / S(BACK#));
for (int c = 0; c < 4; c++) { float n = mod(px.x + 8.0 + 2.0 * float(c), 8.0); for (int u = 0; u < 8; u++) sum += dct(float(u), n) * line[7 - int(n) + u][c]; }
return vec4(sum / 4.0, 0.0, 0.0, 1.0);
//# pass CLEAN ds LINE0 LINE1 LINE2 LINE3 SMALL
return vec4((T(LINE0, pos).x + T(LINE1, pos).x + T(LINE2, pos).x + T(LINE3, pos).x) / 4.0, toYUV(T(SMALL, pos).rgb).yz, 1.0);
//# pass WIDE work CLEAN
vec2 p = pos * S(CLEAN) - 0.5, f = fract(p), b = floor(p); vec4 x = cubic(f.x), y = cubic(f.y), sum = vec4(0.0);
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += x[i] * y[j] * T(CLEAN, (b + vec2(float(i), float(j)) - 0.5) / S(CLEAN));
return sum;
//# pass SOFTH work WIDE
// Soft from left to right like on a television, the colour even more.
vec3 sum = vec3(0.0), all = vec3(0.0);
for (int i = -21; i <= 21; i++) { float c = bell(float(i), 7.0); vec3 w = vec3(bell(float(i), 3.4), c, c); sum += w * T(WIDE, pos + vec2(float(i), 0.0) / own).rgb; all += w; }
return vec4(sum / all, 1.0);
//# pass SOFT work SOFTH
vec3 sum = vec3(0.0), all = vec3(0.0);
for (int i = -8; i <= 8; i++) { float c = bell(float(i), 2.5); vec3 w = vec3(bell(float(i), 1.7), c, c); sum += w * T(SOFTH, pos + vec2(0.0, float(i)) / own).rgb; all += w; }
return vec4(sum / all, 1.0);
//# pass EDGEH work SOFT
float sum = 0.0, all = 0.0;
for (int i = -20; i <= 20; i++) { float w = bell(float(i), 6.5); sum += w * T(SOFT, pos + vec2(float(i), 0.0) / own).x; all += w; }
return vec4(sum / all, 0.0, 0.0, 1.0);
//# pass EDGE work SOFT EDGEH
vec4 c = T(SOFT, pos); float sum = 0.0, all = 0.0;
for (int i = -2; i <= 2; i++) { float w = bell(float(i), 0.6); sum += w * T(EDGEH, pos + vec2(0.0, float(i)) / own).x; all += w; }
c.x += 0.38 * (c.x - sum / all); return c;
//# pass GLOW0 work4 EDGE
return (T(EDGE, pos + vec2(-1.0, -1.0) / S(EDGE)) + T(EDGE, pos + vec2(1.0, -1.0) / S(EDGE)) + T(EDGE, pos + vec2(-1.0, 1.0) / S(EDGE)) + T(EDGE, pos + vec2(1.0, 1.0) / S(EDGE))) / 4.0;
//# pass GLOWH work4 GLOW0
vec4 sum = vec4(0.0); float all = 0.0;
for (int i = -11; i <= 11; i++) { float w = bell(float(i), 3.6); sum += w * T(GLOW0, pos + vec2(float(i), 0.0) / own); all += w; }
return sum / all;
//# pass GLOW work4 GLOWH
vec4 sum = vec4(0.0); float all = 0.0;
for (int i = -11; i <= 11; i++) { float w = bell(float(i), 3.6); sum += w * T(GLOWH, pos + vec2(0.0, float(i)) / own); all += w; }
return sum / all;
//# pass TV work EDGE GLOW
// The light spreads a little, and fine grain.
vec3 c = T(EDGE, pos).rgb, g = T(GLOW, pos).rgb; c = mix(c, g, vec3(0.16, 0.096, 0.096)); float sum = 0.0, all = 0.0;
for (int j = 0; j < 5; j++) for (int i = 0; i < 5; i++) { float w = bell(length(vec2(float(i), float(j)) - 2.0), 0.9); sum += w * noise(px + vec2(float(i), float(j)), seed).x; all += w * w; }
c.x += 0.01096 * sum / sqrt(all); return vec4(toRGB(c), 1.0);
//# pass CAM0 cam MAIN
// The small chip of an old camera: a little too bright and cool. The last value is what runs over.
vec2 gap = max(vec2(0.0), S(MAIN) / own - 1.0) / 4.0; vec3 sum = vec3(0.0);
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += T(MAIN, pos + (vec2(float(i), float(j)) - 1.5) * gap / S(MAIN)).rgb;
sum = pow(max(sum / 16.0, vec3(0.0)), vec3(2.2)) * 1.30 * vec3(0.95, 1.0, 1.10); return vec4(sum, clamp(max(sum.r, max(sum.g, sum.b)) - 0.92, 0.0, 1.0));
//# pass HOTH cam2 CAM0
float sum = 0.0, all = 0.0;
for (int i = -13; i <= 13; i++) { float w = bell(float(i), 4.5); sum += w * T(CAM0, pos + vec2(float(i), 0.0) / own).a; all += w; }
return vec4(sum / all, 0.0, 0.0, 1.0);
//# pass HOT cam2 HOTH
float sum = 0.0, all = 0.0;
for (int i = -13; i <= 13; i++) { float w = bell(float(i), 4.5); sum += w * T(HOTH, pos + vec2(0.0, float(i)) / own).x; all += w; }
return vec4(sum / all, 0.0, 0.0, 1.0);
//# pass FALL0 camrow CAM0
float sum = 0.0; for (int i = 0; i < 4; i++) sum += T(CAM0, pos + vec2(0.0, (float(i) - 1.5) / 4.0 / own.y)).a;
return vec4(sum / 4.0, 0.0, 0.0, 1.0);
//# pass FALL camline FALL0
float sum = 0.0; for (int i = 0; i < 80; i++) sum += T(FALL0, vec2(pos.x, (float(i) + 0.5) / 80.0)).x;
return vec4(sum / 80.0, 0.0, 0.0, 1.0);
//# pass NOISE cam CAM0
return vec4(noise(px, seed * 2.0), noise(px, seed * 2.0 + 1.0));
//# pass CAM1 cam CAM0 HOT FALL NOISE
vec3 c = T(CAM0, pos).rgb, soft = vec3(0.0); float run = 0.0, all = 0.0, fine = 0.0;
for (int i = -7; i <= 7; i++) { float w = bell(float(i), 2.5); run += w * T(FALL, pos + vec2(float(i) / own.x, 0.0)).x; all += w; }
c = pow(clamp(c + (T(HOT, pos).x * 0.35 + run / all * 1.6) * 0.5, 0.0, 1.0), vec3(1.0 / 2.2)); float dark = 1.25 - (c.r + c.g + c.b) / 3.0; all = 0.0;
for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) { float w = bell(length(vec2(float(i), float(j))), 0.55); fine += w * T(NOISE, pos + vec2(float(i), float(j)) / own).a; all += w * w; }
fine /= sqrt(all); all = 0.0;
for (int j = -4; j <= 4; j++) for (int i = -4; i <= 4; i++) { float w = bell(length(vec2(float(i), float(j))), 1.7); soft += w * T(NOISE, pos + vec2(float(i), float(j)) / own).rgb; all += w * w; }
soft /= sqrt(all); c += (fine + soft - (soft.r + soft.g + soft.b) / 3.0) * 0.012 * dark;
c = clamp((c - 0.02) / 0.98, 0.0, 1.0); c = mix(c, c * c * (3.0 - 2.0 * c), 0.30); return vec4(mix(vec3(luma(c)), c, 1.04), 1.0);
//# pass CAM2 cam CAM1
vec3 c = T(CAM1, pos).rgb; float sum = 0.0, all = 0.0;
for (int j = -3; j <= 3; j++) for (int i = -3; i <= 3; i++) { float w = bell(length(vec2(float(i), float(j))), 1.05); sum += w * luma(T(CAM1, pos + vec2(float(i), float(j)) / own).rgb); all += w; }
return vec4(clamp(c + luma(c) - sum / all, 0.0, 1.0), 1.0);
//# pass JPG0 cam8 CAM2
float u = mod(px.x, 8.0), sum = 0.0; for (int n = 0; n < 8; n++) sum += dct(u, float(n)) * (luma(T(CAM2, (px + vec2(float(n) - u, 0.0) + 0.5) / S(CAM2)).rgb) * 255.0 - 128.0);
return vec4(sum, 0.0, 0.0, 1.0);
//# pass JPG1 cam8 JPG0
// JPEG as the camera wrote it.
float v = mod(px.y, 8.0), u = mod(px.x, 8.0), sum = 0.0; vec4 a, b;
for (int n = 0; n < 8; n++) sum += dct(v, float(n)) * T(JPG0, vec2(pos.x, (px.y - v + float(n) + 0.5) / own.y)).x;
if (v < 0.5) { a = vec4(6.0, 4.0, 4.0, 6.0); b = vec4(10.0, 16.0, 20.0, 24.0); } else if (v < 1.5) { a = vec4(5.0, 5.0, 6.0, 8.0); b = vec4(10.0, 23.0, 24.0, 22.0); }
else if (v < 2.5) { a = vec4(6.0, 5.0, 6.0, 10.0); b = vec4(16.0, 23.0, 28.0, 22.0); } else if (v < 3.5) { a = vec4(6.0, 7.0, 9.0, 12.0); b = vec4(20.0, 35.0, 32.0, 25.0); }
else if (v < 4.5) { a = vec4(7.0, 9.0, 15.0, 22.0); b = vec4(27.0, 44.0, 41.0, 31.0); } else if (v < 5.5) { a = vec4(10.0, 14.0, 22.0, 26.0); b = vec4(32.0, 42.0, 45.0, 37.0); }
else if (v < 6.5) { a = vec4(20.0, 26.0, 31.0, 35.0); b = vec4(41.0, 48.0, 48.0, 40.0); } else { a = vec4(29.0, 37.0, 38.0, 39.0); b = vec4(45.0, 40.0, 41.0, 40.0); }
float q = u < 3.5 ? a[int(u + 0.5)] : b[int(u - 3.5)]; return vec4(floor(sum / q + 0.5) * q, 0.0, 0.0, 1.0);
//# pass JPG2 cam8 JPG1
float n = mod(px.y, 8.0), sum = 0.0; for (int v = 0; v < 8; v++) sum += dct(float(v), n) * T(JPG1, vec2(pos.x, (px.y - n + float(v) + 0.5) / own.y)).x;
return vec4(sum, 0.0, 0.0, 1.0);
//# pass CAM cam JPG2 CAM2
float n = mod(px.x, 8.0), sum = 0.0; vec2 one = vec2(1.0) / own; for (int u = 0; u < 8; u++) sum += dct(float(u), n) * T(JPG2, (px + vec2(float(u) - n, 0.0) + 0.5) / S(JPG2)).x;
vec3 c = toYUV((T(CAM2, pos + vec2(-one.x, -one.y)).rgb + T(CAM2, pos + vec2(one.x, -one.y)).rgb + T(CAM2, pos + vec2(-one.x, one.y)).rgb + T(CAM2, pos + vec2(one.x, one.y)).rgb) / 4.0);
return vec4(clamp(toRGB(vec3((sum + 128.0) / 255.0, c.yz)), 0.0, 1.0), 1.0);
//# pass CRISP src MAIN
// Every detail a little stronger in the size of the film itself. Flat places stay quiet, and nothing gets a bright rim. k0.z: how much smaller the film is shown.
vec2 one = max(k0.z, 1.0) / S(MAIN); vec3 c = T(MAIN, pos).rgb; float l = luma(c), lo = l, hi = l, near = 0.0, far = 0.0;
for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) { float v = luma(T(MAIN, pos + vec2(float(i), float(j)) * one).rgb); lo = min(lo, v); hi = max(hi, v); near += v * (i == 0 ? 2.0 : 1.0) * (j == 0 ? 2.0 : 1.0) / 16.0; }
for (int i = 0; i < 8; i++) { float a = float(i) * 0.785398; far += luma(T(MAIN, pos + vec2(cos(a), sin(a)) * 2.4 * one).rgb) / 8.0; }
float open = smoothstep(0.012, 0.07, hi - lo), more = (0.7 * (l - near) + 0.35 * (near - far)) * open, room = 0.1 * (hi - lo);
return vec4(clamp(c + clamp(l + more, lo - room, hi + room) - l, 0.0, 1.0), 1.0);
//# pass BIG out CRISP
// Larger along the edges instead of across them, after AMD's FidelityFX Super Resolution (MIT licence).
vec2 p = pos * S(CRISP) - 0.5, f = fract(p), b = floor(p) + 0.5, one = vec2(1.0) / S(CRISP); vec3 c[12]; vec2 at[12]; float l[12];
at[0] = vec2(0.0, -1.0); at[1] = vec2(1.0, -1.0); at[2] = vec2(-1.0, 0.0); at[3] = vec2(0.0, 0.0); at[4] = vec2(1.0, 0.0); at[5] = vec2(2.0, 0.0);
at[6] = vec2(-1.0, 1.0); at[7] = vec2(0.0, 1.0); at[8] = vec2(1.0, 1.0); at[9] = vec2(2.0, 1.0); at[10] = vec2(0.0, 2.0); at[11] = vec2(1.0, 2.0);
for (int i = 0; i < 12; i++) { c[i] = T(CRISP, (b + at[i]) * one).rgb; l[i] = c[i].b * 0.5 + c[i].r * 0.5 + c[i].g; }
vec2 dir = vec2(0.0); float len = 0.0;
for (int i = 0; i < 4; i++) {
  float w, A, B, C, D, E;
  if (i == 0) { w = (1.0 - f.x) * (1.0 - f.y); A = l[0]; B = l[2]; C = l[3]; D = l[4]; E = l[7]; } else if (i == 1) { w = f.x * (1.0 - f.y); A = l[1]; B = l[3]; C = l[4]; D = l[5]; E = l[8]; }
  else if (i == 2) { w = (1.0 - f.x) * f.y; A = l[3]; B = l[6]; C = l[7]; D = l[8]; E = l[10]; } else { w = f.x * f.y; A = l[4]; B = l[7]; C = l[8]; D = l[9]; E = l[11]; }
  vec2 d = vec2(D - B, E - A), m = max(abs(vec2(D - C, E - C)), abs(vec2(C - B, C - A))), s = clamp(abs(d) / max(m, vec2(1e-5)), 0.0, 1.0); dir += d * w; len += dot(s * s, vec2(w));
}
float r = dot(dir, dir); if (r < 1.0 / 32768.0) { dir = vec2(1.0, 0.0); } else { dir /= sqrt(r); }
len = len * 0.5; len *= len; float stretch = 1.0 / max(abs(dir.x), abs(dir.y)), lob = 0.5 - 0.29 * len, all = 0.0; vec2 size = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len); vec3 sum = vec3(0.0);
for (int i = 0; i < 12; i++) { vec2 o = at[i] - f, v = vec2(dot(o, dir), dot(o, vec2(-dir.y, dir.x))) * size; float d = min(dot(v, v), 1.0 / lob), x = 0.4 * d - 1.0, y = lob * d - 1.0, w = (1.5625 * x * x - 0.5625) * y * y; sum += c[i] * w; all += w; }
return vec4(clamp(sum / all, min(min(c[3], c[4]), min(c[7], c[8])), max(max(c[3], c[4]), max(c[7], c[8]))), 1.0);
//# pass CUT out BIG CRISP
// A picture that was made larger has wide edges. Here they become as narrow as in one that was filmed that large.
vec2 u = 1.0 / S(CRISP), h = 0.5 * u; vec3 c = T(BIG, pos).rgb; float l = luma(c);
float a = luma(T(BIG, pos - h).rgb), b = luma(T(BIG, pos + vec2(h.x, -h.y)).rgb), d = luma(T(BIG, pos + vec2(-h.x, h.y)).rgb), e = luma(T(BIG, pos + h).rgb);
vec2 g = vec2(b + e - a - d, d + e - a - b); float n = length(g); if (n < 0.004) return vec4(c, 1.0);
g /= n; vec3 A = T(BIG, pos - g * 0.75 * u).rgb, B = T(BIG, pos + g * 0.75 * u).rgb; float la = luma(A), span = luma(B) - la, t = clamp((l - la) / max(span, 0.001), 0.0, 1.0);
float p = 1.0 + 0.9 * smoothstep(0.02, 0.12, span), s = t < 0.5 ? 0.5 * pow(2.0 * t, p) : 1.0 - 0.5 * pow(2.0 - 2.0 * t, p);
return vec4(clamp(c + (s - t) * (B - A), 0.0, 1.0), 1.0);
//# pass TILE net IMG
// A piece of the picture, pixel by pixel. k1.xy: where it begins.
return vec4(T(IMG, (px + 0.5 + k1.xy) / S(IMG)).rgb, 1.0);
//# pass LAY out IMG
// The enlarged piece at its place in the large picture. k1.xy: where it begins, k1.zw: the size of the film.
vec2 rate = k1.zw * 4.0 / own, q = (pos * k1.zw - k1.xy) * 4.0, gap = max(rate, vec2(0.02)) / 4.0; vec3 sum = vec3(0.0);
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += T(IMG, (q + (vec2(float(i), float(j)) - 1.5) * gap) / S(IMG)).rgb;
return vec4(sum / 16.0, 1.0);
//# pass LUMA f0 MAIN
vec2 gap = max(vec2(0.0), S(MAIN) / own - 1.0) / 4.0; float sum = 0.0;
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += luma(T(MAIN, pos + (vec2(float(i), float(j)) - 1.5) * gap / S(MAIN)).rgb);
return vec4(sum / 16.0, 0.0, 0.0, 1.0);
//# pass HALF half A
vec2 one = 0.75 / S(A); return (T(A, pos - one) + T(A, pos + one) + T(A, pos + vec2(one.x, -one.y)) + T(A, pos + vec2(-one.x, one.y))) / 4.0;
//# pass GRAD same A
vec2 one = 1.0 / S(A); float a = T(A, pos - one).x, b = T(A, pos + vec2(0.0, -one.y)).x, c = T(A, pos + vec2(one.x, -one.y)).x, d = T(A, pos + vec2(-one.x, 0.0)).x, f = T(A, pos + vec2(one.x, 0.0)).x,
  g = T(A, pos + vec2(-one.x, one.y)).x, h = T(A, pos + vec2(0.0, one.y)).x, i = T(A, pos + one).x;
return vec4(T(A, pos).x, (3.0 * (c - a) + 10.0 * (f - d) + 3.0 * (i - g)) / 32.0, (3.0 * (g - a) + 10.0 * (h - b) + 3.0 * (i - c)) / 32.0, 1.0);
//# pass SEEK patch G B
// The coarsest step looks everywhere near by.
vec2 at = px * 4.0 + 2.0, one = 1.0 / S(G), best = vec2(0.0); float a[32], low = 1e9;
for (int i = 0; i < 32; i++) a[i] = T(G, (at + vec2(float((i * 2) % 8 + (i / 4) % 2), float(i / 4)) - 3.5) * one).x;
for (int v = -5; v <= 5; v++) for (int h = -7; h <= 7; h++) {
  vec2 u = vec2(float(h), float(v)); float m = 0.0, q = 0.0;
  for (int i = 0; i < 32; i++) { float r = T(B, (at + vec2(float((i * 2) % 8 + (i / 4) % 2), float(i / 4)) - 3.5 + u) * one).x - a[i]; m += r; q += r * r; }
  q -= 0.5 * m * m / 32.0; q += 0.00002 * dot(u, u); if (q < low) { low = q; best = u; }
}
return vec4(best, sqrt(low / 32.0), 1.0);
//# pass PATCH patch G B F P
// Where has this piece of the picture gone? Starts from the coarser step, or from its neighbours if k0.y is 1.
vec2 at = px * 4.0 + 2.0, one = 1.0 / S(G), best = vec2(0.0); float a[64]; vec2 g[64]; vec2 mg = vec2(0.0); float hxx = 0.0, hxy = 0.0, hyy = 0.0;
for (int i = 0; i < 64; i++) { vec3 s = T(G, (at + vec2(float(i % 8), float(i / 8)) - 3.5) * one).rgb; a[i] = s.x; g[i] = s.yz; mg += s.yz; hxx += s.y * s.y; hxy += s.y * s.z; hyy += s.z * s.z; }
mg /= 64.0; hxx -= 64.0 * mg.x * mg.x; hxy -= 64.0 * mg.x * mg.y; hyy -= 64.0 * mg.y * mg.y;
float low = 1e9;
for (int k = 0; k < 10; k++) {
  vec2 o = k == 0 ? vec2(0.0) : k < 5 ? vec2(k % 2 == 1 ? -1.0 : 1.0, k < 3 ? -1.0 : 1.0) : k < 7 ? vec2(k == 5 ? -1.0 : 1.0, 0.0) : k < 9 ? vec2(0.0, k == 7 ? -1.0 : 1.0) : vec2(0.0);
  vec2 u = k0.y > 0.5 ? T(P, pos + o * (k < 5 ? 1.0 : k0.z) / own).xy : 2.0 * T(F, (at + o * (k < 5 ? 6.0 : 14.0)) * one).xy; if (k == 9) u = vec2(0.0); float m = 0.0, q = 0.0;
  for (int i = 0; i < 64; i += 3) { float r = T(B, (at + vec2(float(i % 8), float(i / 8)) - 3.5 + u) * one).x - a[i]; m += r; q += r * r; }
  q -= 0.5 * m * m / 22.0; if (k > 0) q += 0.0002; if (q < low) { low = q; best = u; }
}
vec2 start = best; float det = max(hxx * hyy - hxy * hxy, 0.0) + 1e-7, err = 0.0;
for (int k = 0; k < 8; k++) {
  vec2 b = vec2(0.0); float m = 0.0; err = 0.0; float r[64];
  for (int i = 0; i < 64; i++) { r[i] = T(B, (at + vec2(float(i % 8), float(i / 8)) - 3.5 + best) * one).x - a[i]; m += r[i]; }
  m /= 64.0; for (int i = 0; i < 64; i++) { b += (g[i] - mg) * (r[i] - m); err += abs(r[i] - m * 0.7); }
  vec2 d = clamp(vec2(hyy * b.x - hxy * b.y, hxx * b.y - hxy * b.x) / det, -2.0, 2.0); best -= d; if (dot(d, d) < 0.0004) break;
}
if (length(best - start) > 8.0) best = start;
return vec4(best, err / 64.0, 1.0);
//# pass FLOW same P G B
vec2 at = px + 0.5, k = floor((px - 2.0) / 4.0) - 1.0, sum = vec2(0.0); float all = 0.0, a = T(G, pos).x;
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
  vec2 n = clamp(k + vec2(float(i), float(j)), vec2(0.0), S(P) - 1.0); vec3 p = T(P, (n + 0.5) / S(P)).xyz; vec2 far = at - (n * 4.0 + 2.0);
  float w = exp(-dot(far, far) / 32.0) / max(abs(T(B, (at + p.xy) / own).x - a), 0.006) / (0.01 + p.z); sum += w * p.xy; all += w;
}
return vec4(sum / all, 0.0, 1.0);
//# pass MEND same F G
// Smooth, but not across the edges of the picture.
float a = T(G, pos).x, all = 0.0; vec2 sum = vec2(0.0);
for (int j = -3; j <= 3; j++) for (int i = -3; i <= 3; i++) { vec2 o = vec2(float(i), float(j)) * k0.x; vec2 q = pos + o / own; float d = (T(G, q).x - a) * 18.0, w = exp(-dot(o, o) / (8.0 * k0.x * k0.x) - d * d); sum += w * T(F, q).xy; all += w; }
return vec4(sum / all, 0.0, 1.0);
//# pass BETWEEN out A B F G
// The picture between two pictures. F leads from A to B, G back.
float t = k0.x; vec2 s = 1.0 / S(F), y = pos, z = pos;
for (int i = 0; i < 5; i++) { y = pos - t * T(F, y).xy * s; z = pos - (1.0 - t) * T(G, z).xy * s; }
vec2 f = T(F, y).xy, g = T(G, z).xy, y2 = y + f * s, z2 = z + g * s; vec3 a1 = T(A, y).rgb, b1 = T(B, y2).rgb, b2 = T(B, z).rgb, a2 = T(A, z2).rgb;
float e1 = length(a1 - b1), e2 = length(a2 - b2), c1 = length(f + T(G, y2).xy), c2 = length(g + T(F, z2).xy), r1 = length((y - pos) / s + t * f), r2 = length((z - pos) / s + (1.0 - t) * g);
float w1 = exp(-e1 * 14.0 - c1 * 0.7 - r1 * 2.0), w2 = exp(-e2 * 14.0 - c2 * 0.7 - r2 * 2.0), h1 = k0.y * (1.0 - t) * exp(-r1 * 2.0), h2 = k0.y * t * exp(-r2 * 2.0), n = 1e-5;
return vec4((w1 * mix(a1, b1, t) + w2 * mix(a2, b2, t) + h1 * a1 + h2 * b2 + n * mix(T(A, pos).rgb, T(B, pos).rgb, t)) / (w1 + w2 + h1 + h2 + n), 1.0);
//# pass DEPTH0 depth D IMG
// The depth follows the edges of the picture.
float a = luma(T(IMG, pos).rgb), sum = 0.0, all = 0.0; vec2 one = 1.0 / S(D);
for (int j = -3; j <= 3; j++) for (int i = -3; i <= 3; i++) { vec2 o = vec2(float(i), float(j)), q = pos + o * one * 0.8; float d = (luma(T(IMG, q).rgb) - a) * 9.0, w = exp(-dot(o, o) / 7.0 - d * d); sum += w * T(D, q).x; all += w; }
return vec4(sum / all, 0.0, 0.0, 1.0);
//# pass DEPTH1 depth DEPTH0
// Whatever is in front becomes a little larger, so its edge keeps its own colours.
float top = 0.0; vec2 one = 1.0 / own; for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) if (i * i + j * j < 6) top = max(top, T(DEPTH0, pos + vec2(float(i), float(j)) * one).x);
return vec4(top, 0.0, 0.0, 1.0);
//# pass VIEW out IMG DEPTH1
// Seen from the side: what is near moves more than what is far. k0.xy is the way of the eye, k0.z the depth that stays in its place, k0.w cuts the edge.
vec2 p = (pos - 0.5) * k0.w + 0.5, q = p; float d = 1.0, h = 0.0, back = 0.0, room = 1.0;
for (int i = 0; i <= 40; i++) { d = 1.0 - float(i) / 40.0; q = p + k0.xy * (d - k0.z); h = T(DEPTH1, q).x; if (h >= d) break; back = h; room = d - h; }
float jump = h - d; vec2 near = p + k0.xy * (mix(d, d + 0.025, jump / max(jump + room, 1e-4)) - k0.z), far = p + k0.xy * (back - k0.z);
return mix(T(IMG, near), T(IMG, far), smoothstep(0.03, 0.09, jump));
//# pass FIT net IMG
// The whole upright picture in the middle of another shape, its edges go on to the rim. k0.x: quarter turns to the right, k1: where it lies.
vec2 size = S(IMG), rate = mod(k0.x, 2.0) > 0.5 ? (size.yx / (own * k1.zw)).yx : size / (own * k1.zw), gap = max(vec2(0.0), rate - 1.0) / 4.0, p = turned(clamp((pos - k1.xy) / k1.zw, 0.0, 1.0), k0.x); vec4 sum = vec4(0.0);
for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += T(IMG, p + (vec2(float(i), float(j)) - 1.5) * gap / size);
return vec4(sum.rgb / 16.0, 1.0);
//# pass KEY key IMG PHA FGR
// The person without the background. At the edges the colours come from the network, because there the background shines through.
vec2 q = k1.xy + pos * k1.zw; float a = T(PHA, q).x; vec3 c = T(IMG, turned(pos, k0.x)).rgb;
return vec4(k0.y > 0.5 ? c : mix(T(FGR, q).rgb, c, smoothstep(0.80, 1.0, a)), a);
//# pass HALO0 halo KEY
// The shape of the person with room around it. k1: the size of the window, k2: where the film lies in it.
vec2 p = (pos * k1.xy - k2.xy) / k2.zw, q = clamp(p, 0.0, 1.0); float a = clamp(T(KEY, q).a * 1.09 - 0.06, 0.0, 1.0);
return vec4(vec3(abs(p.x - q.x) + abs(p.y - q.y) < 1e-6 ? a : 0.0), 1.0);
//# pass HALOH halo HALO0
vec2 sum = vec2(0.0), all = vec2(0.0);
for (int i = -24; i <= 24; i++) { vec2 w = vec2(bell(float(i), k0.x), bell(float(i), k0.y)); sum += w * T(HALO0, pos + vec2(float(i), 0.0) / own).x; all += w; }
return vec4(sum / all, 0.0, 1.0);
//# pass HALO halo HALOH
vec2 sum = vec2(0.0), all = vec2(0.0);
for (int i = -24; i <= 24; i++) { vec2 w = vec2(bell(float(i), k0.x), bell(float(i), k0.y)); sum += w * T(HALOH, pos + vec2(0.0, float(i)) / own).xy; all += w; }
return vec4(sum / all, 0.0, 1.0);
//# pass HOLO out KEY HALO
// k0: kind, seconds, size of a point, brightness of the beam. The colours are already multiplied with how solid they are.
vec2 p = (pos * k1.xy - k2.xy) / k2.zw; float t = k0.y, y = p.y;
if (k0.x > 2.5) { float b = fract(t * 0.37); if (abs(p.y - b) < 0.013) p.x -= 0.013; }
vec2 q = clamp(p, 0.0, 1.0), hem = min(q, 1.0 - q) * vec2(k2.z / k2.w, 1.0); float a = abs(p.x - q.x) + abs(p.y - q.y) < 1e-6 ? clamp(T(KEY, q).a * 1.09 - 0.06, 0.0, 1.0) * smoothstep(0.0, 0.03, min(hem.x, hem.y)) : 0.0;
vec3 c = T(KEY, q).rgb; vec2 g = T(HALO, pos).xy; vec3 out_ = vec3(0.0); float solid = 0.0;
if (k0.x > 0.5 && k0.x < 1.5) { solid = 0.5 * T(HALO, pos - vec2(0.046, 0.018) * k2.w / k1.xy).x; out_ = vec3(0.016, 0.024, 0.094) * solid; }
if (k0.x > 1.5) {
  vec3 cool = mix(vec3(0.310, 0.835, 0.953), vec3(0.663, 0.545, 1.0), clamp(y, 0.0, 1.0));
  vec3 light = cool * (k0.x > 2.5 ? 0.5 * g.x : 0.95 * g.x + 0.9 * g.y);
  if (k0.x > 2.5) {
    float to = (k1.y - 0.35 * k2.y - k2.y) / k2.w, down = clamp((y - 0.70) / max(0.05, to - 0.70), 0.0, 1.0), wide = mix(min(0.36 * k2.z / k2.w, 0.42), 0.055, down), off = abs((pos.x * k1.x - k2.x) / k2.z - 0.5) * k2.z / k2.w;
    float beam = (1.0 - smoothstep(wide * 0.72, wide * 1.12, off)) * pow(down, 1.25) * (1.0 + 0.10 * sin(t * 9.0)) * (y < to ? 1.0 : 0.0); vec2 disc = vec2(off, y - to) / vec2(0.055, 0.012);
    light += vec3(0.373, 0.745, 0.961) * k0.w * (0.62 * beam + 1.1 * exp(-dot(disc, disc)));
  }
  solid = 0.35 * luma(light); out_ = light;
}
if (k0.x > 1.5 && k0.x < 2.5) { float rim = clamp((1.0 - g.y) * 1.5, 0.0, 1.0) * a; c = min(c + mix(vec3(0.667, 0.941, 1.0), vec3(0.784, 0.667, 1.0), clamp(y, 0.0, 1.0)) * rim * 0.95, vec3(1.0)); }
if (k0.x > 2.5) {
  float grey = clamp((luma(c) - 0.157) * 1.45 + 0.118, 0.0, 1.0), line = 0.74 + 0.26 * step(-0.2, sin((px.y / k0.z + t * 46.0) * 1.5707963)), wave = 0.92 + 0.08 * sin((y * 3.0 - t * 0.9) * 6.2831853), way = (y - (mod(t * 0.33, 1.3) - 0.15)) / 0.045;
  c = min((mix(vec3(0.431, 0.922, 1.0), vec3(0.588, 0.471, 1.0), clamp(y, 0.0, 1.0)) * (grey * 0.95 + 0.16) + vec3(0.039, 0.078, 0.157)) * (1.0 + 0.55 * exp(-way * way)), vec3(1.0)); a *= line * wave * 0.86;
}
return vec4(out_ * (1.0 - a) + c * a, solid * (1.0 - a) + a);
//# pass PLAIN out IMG
// A film with more colours and light as a normal picture. The curves are measured from what macOS itself shows on a normal display. k0.x: 1 for PQ, 2 for HLG.
vec3 e = clamp(T(IMG, pos).rgb, 0.0, 1.0), l; float y, v;
if (k0.x < 1.5) {
  vec3 q = pow(e, vec3(0.0126833)); l = pow(max(q - 0.8359375, vec3(0.0)) / (18.8515625 - 18.6875 * q), vec3(6.2773946)); y = 0.5 * (dot(l, vec3(0.2627, 0.678, 0.0593)) + max(l.r, max(l.g, l.b)));
  float p = pow(max(y, 1e-9), 0.15930176); v = min(pow((0.8359375 + 18.8515625 * p) / (1.0 + 18.6875 * p), 78.84375) / 0.7517, 1.0); v = v * (1.2397 + v * (-6.0464 + v * (23.7967 + v * (-37.7875 + v * (27.265 - 7.4676 * v)))));
} else {
  l = mix(e * e / 3.0, (exp((e - 0.55991073) / 0.17883277) + 0.28466892) / 12.0, step(vec3(0.5), e)); y = dot(l, vec3(0.2627, 0.678, 0.0593));
  v = min(y <= 0.0833333 ? sqrt(3.0 * y) : 0.17883277 * log(12.0 * y - 0.28466892) + 0.55991073, 1.0); v = v * (1.1583 + v * (-1.1781 + v * (1.1695 + v * (0.1152 + v * (-0.2217 - 0.0433 * v)))));
}
l *= pow(max(v, 0.0), 2.2) / max(y, 1e-9); l = clamp(vec3(dot(l, vec3(1.6605, -0.5876, -0.0728)), dot(l, vec3(-0.1246, 1.1329, -0.0083)), dot(l, vec3(-0.0182, -0.1006, 1.1187))), 0.0, 1.0);
l = pow(l, vec3(0.4545455)); l = mix(l / 12.92, pow((l + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), l)); return vec4(pow(l, vec3(0.5099439)), 1.0);
//# pass SHOW out IMG
// Onto the screen: larger with soft curves, smaller without losing anything. k0.x: quarter turns to the right, k1: the part that is seen, k0.y and k0.z: mirrored.
vec2 p = turned(k1.xy + (vec2(k0.y > 0.5 ? 1.0 - pos.x : pos.x, k0.z > 0.5 ? 1.0 - pos.y : pos.y)) * k1.zw, k0.x);
vec2 size = S(IMG), rate = size * (mod(k0.x, 2.0) > 0.5 ? k1.wz / own.yx : k1.zw / own);
if (max(rate.x, rate.y) > 1.01) { vec2 gap = max(rate, vec2(1.0)) / 4.0; vec4 sum = vec4(0.0); for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) sum += T(IMG, p + (vec2(float(i), float(j)) - 1.5) * gap / size); return sum / 16.0; }
vec2 q = p * size, b = floor(q - 0.5) + 0.5, f = q - b, w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w3 = f * f * (-0.5 + 0.5 * f), w2 = 1.0 - w0 - w1 - w3, w = w1 + w2, m = (b + w2 / w) / size, l = (b - 1.0) / size, r = (b + 2.0) / size;
vec4 c = T(IMG, vec2(m.x, m.y)) * w.x * w.y + T(IMG, vec2(l.x, m.y)) * w0.x * w.y + T(IMG, vec2(r.x, m.y)) * w3.x * w.y + T(IMG, vec2(m.x, l.y)) * w.x * w0.y + T(IMG, vec2(m.x, r.y)) * w.x * w3.y
  + T(IMG, vec2(l.x, l.y)) * w0.x * w0.y + T(IMG, vec2(r.x, l.y)) * w3.x * w0.y + T(IMG, vec2(l.x, r.y)) * w0.x * w3.y + T(IMG, vec2(r.x, r.y)) * w3.x * w3.y;
return clamp(c, 0.0, 1.0);
"""#

  /// "four" stands for four steps that only differ in a number.
  static let steps: [String: ProStep] = {
    var all = [String: ProStep](), now: [(name: String, size: String, reads: [String], number: Int?)] = [], body = ""
    func close() {
      for one in now {
        let own = one.number.map { (n: Int) in body.replacingOccurrences(of: "#", with: String(n)).replacingOccurrences(of: "FOUR", with: String(n) + ".0") } ?? body
        all[one.name] = ProStep(name: one.name, size: one.size, reads: one.reads, body: own)
      }
      body = ""
    }
    for line in text.components(separatedBy: "\n") {
      guard line.hasPrefix("//# ") else { body += line + "\n"; continue }
      close()
      let words = line.split(separator: " ").map(String.init), reads = Array(words.dropFirst(4))
      now = words[1] == "four" ? (0..<4).map { (n: Int) in (words[2] + String(n), words[3], reads.map { $0.replacingOccurrences(of: "#", with: String(n)) }, n) } : [(words[2], words[3], reads, nil)]
    }
    close()
    return all
  }()

  static let four: [String] = (0..<4).flatMap { (n: Int) in ["ROW", "COL", "BACK", "LINE"].map { $0 + String(n) } }

  /// The steps of a look, the last one is the result.
  static func chain(_ style: ProStyle) -> [String] {
    switch style {
    case .sharp: return ["CRISP", "BIG", "CUT"]
    case .digicam: return ["CAM0", "HOTH", "HOT", "FALL0", "FALL", "NOISE", "CAM1", "CAM2", "JPG0", "JPG1", "JPG2", "CAM"]
    case .blur: return ["SMALL", "BLURH", "BLUR"]
    case .tv: return ["SMALL"] + four + ["CLEAN", "WIDE", "SOFTH", "SOFT", "EDGEH", "EDGE", "GLOW0", "GLOWH", "GLOW", "TV"]
    }
  }

  // MARK: - Sizes

  /// `stored` is the picture as it lies in the file, `seen` with square pixels, `out` what is wanted at the end.
  static func size(_ name: String, stored: CGSize, seen: CGSize, out: CGSize) -> (Int, Int) {
    func even(_ v: CGFloat) -> Int { max(2, Int((v / 2).rounded()) * 2) }
    let short = max(1, min(seen.width, seen.height)), k = 720 / short, work = (even(seen.width * k), even(seen.height * k)), small = min(stored.width, stored.height) <= 720
    let ds = small ? (Int(stored.width), Int(stored.height)) : work, c = 640 / max(1, max(seen.width, seen.height)), cam = (even(seen.width * c), even(seen.height * c))
    switch name {
    case "work": return work
    case "work4": return ((work.0 + 3) / 4, (work.1 + 3) / 4)
    case "ds": return ds
    case "src": return (max(2, Int(stored.width)), max(2, Int(stored.height)))
    case "pad": return (ds.0 + 16, ds.1 + 16)
    case "cam": return cam
    case "cam2": return ((cam.0 + 1) / 2, (cam.1 + 1) / 2)
    case "cam8": return ((cam.0 + 7) / 8 * 8, (cam.1 + 7) / 8 * 8)
    case "camrow": return (cam.0, (cam.1 + 7) / 8)
    case "camline": return (cam.0, 1)
    default: return (max(2, Int(out.width)), max(2, Int(out.height)))
    }
  }

  /// How weak something in a block of 8 x 8 has to be to count as an error of the compression. Small old videos have the worst ones.
  static func weak(_ stored: CGSize) -> Double { 42.0 / 219 * max(0.35, min(1, 288 / Double(max(1, min(stored.width, stored.height))))) }

  // MARK: - Metal

  static let metal: String = {
    var out = """
      #include <metal_stdlib>
      using namespace metal;
      #pragma clang diagnostic ignored "-Wunused-variable"
      #define vec2 float2
      #define vec3 float3
      #define vec4 float4
      #define mod(x, y) ((x) - (y) * floor((x) / (y)))
      #define T(t, p) t.sample(smooth_, (p), level(0))
      #define S(t) float2(t.get_width(), t.get_height())
      constexpr sampler smooth_(filter::linear, address::clamp_to_edge);
      struct Way { float4 position [[position]]; };
      struct Values { float4 k0, k1, k2; float2 own; float seed; };
      vertex Way whole(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1) }; }

      """ + common + "\n"
    for step in steps.values.sorted(by: { $0.name < $1.name }) {
      let reads = step.reads.enumerated().map { "texture2d<float> \($1) [[texture(\($0))]]" }
      out += "fragment float4 f_\(step.name)(Way way_ [[stage_in]], constant Values &in_ [[buffer(0)]]" + reads.map { ", " + $0 }.joined() + ") {\n"
        + "float2 px = floor(way_.position.xy), own = in_.own, pos = (px + 0.5) / own; float4 k0 = in_.k0, k1 = in_.k1, k2 = in_.k2; float seed = in_.seed;\n" + step.body + "}\n"
    }
    return out
  }()

  // MARK: - mpv

  /// The same look as a shader file for mpv. The sizes are fixed, so a new film needs a new file.
  static func mpv(_ style: ProStyle, stored: CGSize, seen: CGSize, out: CGSize) -> String {
    let list = chain(style), weak = String(format: "%.5f", self.weak(stored)), less = String(format: "%.4f", max(1, min(4, seen.width / max(1, out.width))))
    return list.enumerated().compactMap { i, name -> String? in
      guard let step = steps[name] else { return nil }
      let (w, h) = size(step.size, stored: stored, seen: seen, out: out), last = i == list.count - 1
      var text = "//!HOOK MAIN\n//!DESC IINA Pro \(name)\n" + step.reads.map { "//!BIND " + ($0 == "MAIN" ? "HOOKED" : "PRO_" + $0) + "\n" }.joined()
      if !last { text += "//!SAVE PRO_\(name)\n" }
      text += "//!WIDTH \(w)\n//!HEIGHT \(h)\n//!COMPONENTS 4\n"
      for read in step.reads { let n = read == "MAIN" ? "HOOKED" : "PRO_" + read; text += "#define \(read)_t(p) \(n)_tex(p)\n#define \(read)_s \(n)_size\n" }
      // The names of the pictures are put together with the reading.
      text += "#define T(t, p) t##_t(p)\n#define S(t) t##_s\n" + common + "\n"
      let first = step.reads.first.map { $0 == "MAIN" ? "HOOKED" : "PRO_" + $0 } ?? "HOOKED"
      return text + "vec4 hook() {\nvec2 own = vec2(\(w).0, \(h).0), px = floor(\(first)_pos * own), pos = (px + 0.5) / own; vec4 k0 = vec4(\(weak), 1.0, \(less), 0.0); float seed = float(frame % 4096);\n" + step.body + "}\n"
    }.joined(separator: "\n")
  }
}
