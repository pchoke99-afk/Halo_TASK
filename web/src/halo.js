/**
 * The moving ring world behind the app. The artwork is the same shader the
 * desktop app uses: keep SHADER in step with shaders/halo.frag.
 */
export const SHADER = `float hash(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.x + p.y) * p.z);
}

float noise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = p - i;
  f = f * f * (3.0 - 2.0 * f);
  return mix(
      mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
          mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
      mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
          mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y),
      f.z);
}

float layers(vec3 p) {
  return noise(p) * 0.5 + noise(p * 2.1 + 7.0) * 0.27 +
      noise(p * 4.3 + 19.0) * 0.15 + noise(p * 8.7 + 41.0) * 0.08;
}

vec3 turnX(vec3 v, float a) {
  return vec3(v.x, cos(a) * v.y - sin(a) * v.z, sin(a) * v.y + cos(a) * v.z);
}

vec3 turnZ(vec3 v, float a) {
  return vec3(cos(a) * v.x - sin(a) * v.y, sin(a) * v.x + cos(a) * v.y, v.z);
}

vec3 spin(vec3 v, float a) {
  return vec3(cos(a) * v.x - sin(a) * v.z, v.y, sin(a) * v.x + cos(a) * v.z);
}

vec3 stars(vec2 at, float cell, float time) {
  vec2 id = floor(at / cell);
  float pick = hash(vec3(id, 3.0));
  if (pick < 0.86) return vec3(0.0);
  vec2 spot = (id + 0.2 + 0.6 * vec2(hash(vec3(id, 5.0)), hash(vec3(id, 9.0)))) * cell;
  float shine = 0.75 + 0.25 * sin(time * 0.9 + pick * 400.0);
  float size = 0.55 + 0.6 * hash(vec3(id, 11.0));
  return vec3(0.72, 0.82, 1.0) * shine * (pick - 0.86) * 4.5 *
      smoothstep(size + 0.7, size - 0.3, length(at - spot));
}

const float HALF_WIDTH = 0.135;
const float LENS = 2.8;
const float RELIEF = 0.040; // height of the tallest peaks and the side walls
const float TREES = 560.0; // trees that fit once around the ring
// Low and to the side: golden hour over the middle of the view.
const vec3 SUN = vec3(-0.70, 0.30, 0.62);
// The mirror below the ring: which way it faces, and how far down it lies.
const vec3 MIRROR = vec3(0.0, 0.98639, -0.16441);
const float MIRROR_DEPTH = 0.70;

vec3 toRing(vec3 v, float time) {
  return turnX(turnZ(v, -0.30 + 0.025 * sin(time * 0.037)),
      -0.42 + 0.035 * sin(time * 0.05));
}

// How much of the view along a ray the ring blocks, for the light shafts.
float blocked(vec2 p, float time) {
  vec3 eye = toRing(vec3(0.0, 0.0, 3.0), time);
  vec3 ray = toRing(vec3(p, -LENS), time);
  float a = dot(ray.xz, ray.xz);
  float b = dot(eye.xz, ray.xz);
  float d = b * b - a * (dot(eye.xz, eye.xz) - 1.0);
  if (d <= 0.0) return 0.0;
  float root = sqrt(d);
  float far = abs(eye.y + ray.y * (root - b) / a);
  float near = abs(eye.y - ray.y * (root + b) / a);
  return 1.0 - smoothstep(HALF_WIDTH - 0.01, HALF_WIDTH + 0.01, min(far, near));
}

// One tree per grid cell, each with its own place, size and tint, so a whole
// forest costs the same as a single tree. Returns height and tint.
vec2 tree(vec3 q, float wood) {
  vec2 grid = vec2(atan(q.z, q.x) * TREES / 6.2831853, q.y * TREES / 6.2831853);
  grid.x += 0.5 * mod(floor(grid.y), 2.0);
  grid += (vec2(noise(q * 70.0), noise(q * 70.0 + 9.0)) - 0.5) * 1.3;
  vec2 cell = floor(grid);
  float pick = hash(vec3(cell, 21.0));
  float size = 0.26 + 0.22 * hash(vec3(cell, 23.0));
  vec2 stem = 0.5 + (vec2(hash(vec3(cell, 27.0)), hash(vec3(cell, 29.0))) - 0.5) *
      (1.0 - 2.0 * size);
  float away = length(grid - cell - stem) / size;
  float crown = sqrt(max(1.0 - away * away, 0.0));
  return vec2(crown * step(pick, wood) * (0.55 + 0.45 * pick), pick);
}

// The land at a point on the inner face: x is its height, y how far it is
// above the shoreline, z the tree cover there and w the tree tint.
vec4 terrain(vec3 q) {
  float land = layers(q * vec3(5.0, 7.0, 5.0)) - 0.462;
  float ridge = 1.0 - abs(2.0 * noise(q * 15.0 + 5.0) - 1.0);
  float rough = noise(q * 52.0);
  float hills = clamp(land * 5.0, 0.0, 1.0);
  float rise = hills * (0.12 + 0.88 * ridge * ridge * hills) + hills * rough * 0.10;
  float wood = smoothstep(0.40, 0.62, noise(q * 11.0 + 40.0)) *
      smoothstep(0.02, 0.05, land) * smoothstep(0.62, 0.40, rise);
  vec2 leaf = tree(q, wood * 0.92);
  return vec4(max(rise * RELIEF * 0.86, 0.0) + leaf.x * 0.0085, land, leaf.x, leaf.y);
}

// Height including the side walls that hold the air in.
float relief(vec3 q) {
  return max(terrain(q).x, RELIEF * smoothstep(HALF_WIDTH - 0.010, HALF_WIDTH - 0.007, abs(q.y)));
}

// Walks from the ground toward the sun. Near misses count too, which is what
// makes the shadow edges soft.
float sunlit(vec3 hit, vec3 sun, float turn) {
  float open = 1.0;
  float walk = 0.004;
  for (int i = 0; i < 6; i++) {
    vec3 at = hit + sun * walk;
    float gap = 1.0 - length(at.xz) - relief(spin(at, turn));
    open = min(open, 0.5 + 9.0 * gap / walk);
    walk *= 1.70;
  }
  open = clamp(open, 0.0, 1.0);
  return open * open * (3.0 - 2.0 * open);
}

// Draws the ring over the given color: land and sea on the inner face, plated metal
// on the outer one. The world turns; its sun stays put.
vec3 ring(vec3 color, vec3 eye, vec3 ray, float pixel, float time, bool fine) {
  float a = dot(ray.xz, ray.xz);
  float b = dot(eye.xz, ray.xz);
  float d = b * b - a * (dot(eye.xz, eye.xz) - 1.0);
  if (d <= 0.0) return color;
  float root = sqrt(d);
  float turn = time * 0.045;
  vec3 sun = normalize(SUN);

  // Far wall: the living inner face.
  float t = (-b + root) / a;
  vec3 hit = eye + ray * t;
  float edge = t * pixel;
  float y = abs(hit.y);
  vec3 normal = vec3(-hit.x, 0.0, -hit.z);
  float light = smoothstep(-0.35, 0.75, dot(normal, sun));
  float off = max(y - HALF_WIDTH, 0.0);
  float ends = smoothstep(0.0, 0.25, root);
  // Air glow: a tight line, then the wide bloom around it.
  color += (mix(vec3(0.13, 0.32, 0.70), vec3(0.62, 0.34, 0.20), smoothstep(0.9, 0.25, light) * 0.6) * exp(-off * 30.0) +
      vec3(0.025, 0.070, 0.17) * exp(-off * 7.0)) * (0.08 + 0.62 * light) * ends;
  if (t > 0.0 && y < HALF_WIDTH + edge + RELIEF) {
    float solid = 0.0;
    if (fine) {
      // Displacement: step through the layer of air above the ground until
      // the view meets a hill, a tree or a wall.
      float top = 1.0 - RELIEF;
      float skim = b * b - a * (dot(eye.xz, eye.xz) - top * top);
      float from = (-b + sqrt(max(skim, 0.0))) / a;
      float stride = (t - from) / 8.0;
      float low = from;
      float high = t;
      float found = 0.0;
      for (int i = 0; i < 8; i++) {
        float next = from + stride * (float(i) + 1.0);
        vec3 at = eye + ray * next;
        float under = step(1.0 - length(at.xz), relief(spin(at, turn))) *
            step(abs(at.y), HALF_WIDTH);
        if (found < 0.5) {
          if (under > 0.5) {
            high = next;
            found = 1.0;
          } else {
            low = next;
          }
        }
      }
      for (int i = 0; i < 3; i++) {
        float middle = (low + high) * 0.5;
        vec3 at = eye + ray * middle;
        if (1.0 - length(at.xz) < relief(spin(at, turn)) && abs(at.y) < HALF_WIDTH) high = middle;
        else low = middle;
      }
      // Seen over the top of a side wall, whose outer face is solid.
      solid = found * step(HALF_WIDTH, abs(eye.y + ray.y * from));
      t = high;
      hit = eye + ray * t;
      y = abs(hit.y);
    }
    normal = normalize(vec3(-hit.x, 0.0, -hit.z));
    vec3 q = spin(hit, turn);
    vec4 here = terrain(q);
    float wall = smoothstep(HALF_WIDTH - 0.010, HALF_WIDTH - 0.007, y);
    vec3 face = normal;
    float shade = 1.0;
    if (fine) {
      float gap = max(edge * 0.7, 0.0016);
      vec3 side = vec3(-normal.z, 0.0, normal.x);
      float level = here.x;
      float slopeA = terrain(spin(hit + side * gap, turn)).x - level;
      float slopeB = terrain(spin(hit + vec3(0.0, gap, 0.0), turn)).x - level;
      face = normalize(normal - (side * slopeA + vec3(0.0, slopeB, 0.0)) / gap * (1.0 - wall));
      shade = sunlit(hit + normal * 0.0015, sun, turn);
    }
    float height = here.x / RELIEF;
    float land = here.y;
    float shore = smoothstep(0.004, 0.012, land);
    float grit = noise(q * 120.0);
    float mottle = noise(q * 31.0 + 11.0);
    float steep = 1.0 - clamp(dot(face, normal), 0.0, 1.0);

    // Materials, all made from noise: sand, grass, rock in layers, snow.
    vec3 soil = mix(vec3(0.42, 0.33, 0.20), vec3(0.17, 0.23, 0.08), smoothstep(0.012, 0.045, land + mottle * 0.012));
    soil = mix(soil, vec3(0.30, 0.28, 0.11), smoothstep(0.45, 0.8, mottle) * 0.6);
    float strata = 0.5 + 0.5 * sin(height * 46.0 + mottle * 5.0);
    vec3 rock = mix(vec3(0.20, 0.165, 0.14), vec3(0.38, 0.31, 0.25), strata * 0.6 + grit * 0.4);
    soil = mix(soil, rock, clamp(smoothstep(0.10, 0.30, steep) + smoothstep(0.34, 0.52, height), 0.0, 1.0));
    soil = mix(soil, vec3(0.86, 0.87, 0.90), smoothstep(0.62, 0.78, height + grit * 0.12) * smoothstep(0.5, 0.2, steep));
    soil *= 0.78 + 0.44 * grit;
    vec3 leaves = mix(vec3(0.045, 0.115, 0.035), vec3(0.20, 0.17, 0.035), here.w * here.w);
    soil = mix(soil, leaves * (0.55 + 0.75 * here.z), smoothstep(0.02, 0.20, here.z));
    vec3 sea = mix(vec3(0.010, 0.055, 0.13), vec3(0.03, 0.20, 0.27), smoothstep(-0.10, 0.0, land));
    vec3 ground = mix(sea, soil, shore);

    // Golden hour: the lower the sun stands, the redder its light.
    float rise = dot(normal, sun);
    vec3 warm = mix(vec3(1.70, 0.62, 0.20), vec3(1.55, 1.12, 0.72), smoothstep(0.05, 0.75, rise));
    float day = smoothstep(-0.10, 0.12, rise);
    float direct = max(dot(face, sun), 0.0) * shade * day;
    vec3 drift = spin(hit, turn * 1.35);
    float cloud = smoothstep(0.56, 0.76, layers(drift * vec3(7.0, 13.0, 7.0) + 60.0));
    float veil = fine ? smoothstep(0.52, 0.78, layers(spin(hit + sun * 0.035, turn * 1.35) * vec3(7.0, 13.0, 7.0) + 60.0)) : cloud;
    vec3 fill = mix(vec3(0.030, 0.040, 0.075), vec3(0.22, 0.27, 0.44), smoothstep(-0.30, 0.45, rise));
    fill *= 0.70 + 0.30 * dot(face, normal);
    ground *= fill + warm * direct * 1.75 * (1.0 - 0.65 * veil);
    // Sunlight glancing off the sea.
    vec3 chop = normalize(normal + (vec3(grit, mottle, noise(q * 90.0 + time * 0.2)) - 0.5) * 0.22);
    float glint = pow(max(dot(reflect(ray, chop), sun), 0.0), 14.0);
    ground += warm * glint * 0.60 * (1.0 - shore) * day * shade;
    // Light through the leaves at the crowns' sunny edges.
    ground += warm * vec3(0.10, 0.09, 0.02) * here.z * shade * day * shore;
    ground = mix(ground, vec3(0.80, 0.82, 0.88) * fill + warm * 0.50 * day * (0.35 + 0.65 * max(rise, 0.0)), cloud * 0.80);
    float town = smoothstep(0.38, 0.60, noise(q * 40.0) * noise(q * 170.0)) * shore * (1.0 - cloud);
    ground += vec3(1.0, 0.58, 0.22) * town * 0.60 * smoothstep(0.06, -0.12, rise);
    // Warm haze pooling along the walls.
    ground += mix(vec3(0.05, 0.12, 0.28), vec3(0.42, 0.20, 0.09), day * smoothstep(0.8, 0.1, rise)) *
        (0.08 + 0.35 * light) * smoothstep(0.35, 1.0, y / HALF_WIDTH);
    vec3 trim = vec3(0.42, 0.46, 0.54) * (fill + warm * max(rise + 0.15, 0.0) * 0.8);
    ground = mix(ground, trim, wall);
    color = mix(color, ground, max(solid, smoothstep(HALF_WIDTH + edge, HALF_WIDTH - edge, y)));
  }

  // Near wall: the machined outer hull.
  t = (-b - root) / a;
  if (t <= 0.0) return color;
  hit = eye + ray * t;
  edge = t * pixel;
  y = abs(hit.y);
  vec3 q = spin(hit, turn);
  float along = atan(q.z, q.x) * 15.2788745; // 96 plates around
  float track = abs(y - HALF_WIDTH * 0.42);
  ends = smoothstep(0.05, 0.40, root);
  if (y < HALF_WIDTH + edge) {
    normal = vec3(hit.x, 0.0, hit.z);
    float plate = hash(vec3(floor(along), floor(hit.y * 34.0), 2.0));
    float seam = smoothstep(0.03, 0.07, 0.5 - abs(fract(along) - 0.5));
    float rib = smoothstep(0.035, 0.05, abs(fract(along / 8.0) - 0.5));
    float lit = (0.07 + 0.95 * smoothstep(-0.2, 1.0, dot(normal, sun))) *
        smoothstep(0.02, 0.30, root);
    vec3 metal = vec3(0.13, 0.165, 0.22) * (0.66 + 0.5 * plate);
    metal *= mix(0.55, 1.0, seam) * mix(1.5, 1.0, rib);
    metal *= mix(0.35, 1.0, smoothstep(0.012, 0.018, track));
    metal *= lit * mix(vec3(0.75, 0.85, 1.10), vec3(1.55, 1.05, 0.68), smoothstep(0.1, 0.8, dot(normal, sun)));
    float sheen = pow(max(dot(reflect(ray, normal), sun), 0.0), 10.0);
    metal += vec3(1.0, 0.66, 0.36) * sheen * 0.30 * (0.4 + plate) * seam;
    float rim = smoothstep(HALF_WIDTH - 0.013, HALF_WIDTH - 0.008, y);
    metal = mix(metal, vec3(0.62, 0.54, 0.48) * lit, rim);
    color = mix(color, metal, smoothstep(HALF_WIDTH + edge, HALF_WIDTH - edge, y));
  }
  // Emissive lamps in the grooves. The glow spills over the plates and past
  // the hull; pulses of light run along the ring.
  float cell = floor(along * 2.0);
  float on = step(0.78, hash(vec3(cell, 4.0, 8.0)));
  float wide = abs(fract(along * 2.0) - 0.5);
  float pulse = 0.55 + 0.9 * pow(0.5 + 0.5 * sin(along * 0.3926991 - time * 0.7), 6.0);
  float core = on * smoothstep(0.32, 0.16, wide) * smoothstep(0.007, 0.002, track);
  float spill = on * exp(-wide * wide * 14.0) * smoothstep(0.5, 0.36, wide);
  vec3 lamp = vec3(0.70, 0.92, 1.0) * core * 1.5;
  lamp += vec3(0.10, 0.42, 1.0) * spill * (exp(-track * 95.0) * 0.8 + exp(-track * 26.0) * 0.22);
  lamp += vec3(0.05, 0.22, 0.62) * exp(-track * 60.0) * 0.30;
  return color + lamp * pulse * ends;
}

// Sunlight scattered by thin dust, cut into shafts where the ring stands in
// the way. Both points are on the screen.
vec3 shafts(vec2 p, vec2 source, float grain, float time) {
  vec2 away = p - source;
  float reach = length(away);
  float open = 0.0;
  for (int i = 0; i < 12; i++) {
    float along = (float(i) + grain) / 12.0;
    open += (1.0 - blocked(source + away * along, time)) * (1.0 - 0.55 * along);
  }
  open /= 8.7;
  vec2 aim = away / max(reach, 0.001);
  float dust = noise(vec3(aim * 5.0, time * 0.05)) * 0.6 +
      noise(vec3(aim * 13.0, 9.0 - time * 0.07)) * 0.4;
  float beam = open * open * (0.25 + 1.5 * dust * dust);
  return vec3(1.0, 0.66, 0.34) * beam * exp(-reach * 2.0) * 0.40 +
      vec3(0.62, 0.42, 0.42) * beam * exp(-reach * 0.8) * 0.14;
}

// Film-style grade: soft highlights, cool shadows, warm lights, darker corners.
vec3 grade(vec3 color, vec2 p, float grain) {
  color *= 1.0 - 0.16 * smoothstep(0.7, 2.0, length(p));
  color = (color * (2.51 * color + 0.03)) / (color * (2.43 * color + 0.59) + 0.14);
  float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
  color = mix(vec3(luma), color, 0.94);
  color += vec3(-0.010, 0.004, 0.018) * (1.0 - smoothstep(0.0, 0.35, luma));
  color *= mix(vec3(1.0), vec3(1.07, 1.0, 0.88), smoothstep(0.25, 0.85, luma));
  // Held back so text on top stays readable, with grain to hide banding.
  return clamp(color * 0.76 + (grain - 0.5) * 0.010, 0.0, 1.0);
}

vec3 halo(vec2 at, vec2 center, float scale, float time) {
  vec2 p = (at - center) / scale;
  p.y = -p.y;
  float pixel = 1.2 / (scale * LENS);
  float grain = hash(vec3(floor(at), 1.0));
  vec3 ray = normalize(vec3(p, -LENS));
  // The sun itself stays out of sight, above the picture.
  vec2 source = vec2(-0.30, max(1.25, center.y / scale + 0.40));
  float fall = dot(ray, MIRROR);
  vec3 color = vec3(0.020, 0.028, 0.046);
  if (fall > 0.0) {
    color += vec3(0.010, 0.024, 0.056) * exp(-dot(p, p) * 0.9);
    float west = exp(-(p.x - source.x) * (p.x - source.x) * 0.9);
    color += mix(vec3(0.018, 0.045, 0.090), vec3(0.46, 0.205, 0.070), west) * exp(-fall * 16.0);
    color += stars(at + vec2(time * 0.6, 0.0), 34.0, time) * smoothstep(0.0, 0.05, fall);
  } else {
    // Planar reflection: bounce the view off the mirror and draw the ring
    // again from there, broken up by slow ripples.
    float t = (3.0 * MIRROR.z + MIRROR_DEPTH) / max(-fall, 0.0005);
    vec3 spot = vec3(0.0, 0.0, 3.0) + ray * t;
    float calm = 1.0 / (1.0 + t * 0.35);
    vec2 wave = vec2(
        noise(vec3(spot.xz * vec2(12.0, 34.0), time * 0.30)) - 0.5,
        noise(vec3(spot.xz * vec2(15.0, 42.0) + 30.0, time * 0.34)) - 0.5);
    vec3 face = normalize(MIRROR + vec3(wave.x, 0.0, wave.y) * 0.045 * calm);
    vec3 bounce = reflect(ray, face);
    float shine = 0.40 + 0.60 * pow(1.0 - max(-fall, 0.0), 5.0);
    vec3 sky = vec3(0.020, 0.028, 0.046) +
        mix(vec3(0.018, 0.045, 0.090), vec3(0.40, 0.18, 0.07), exp(-p.x * p.x * 0.8)) * exp(-abs(bounce.y) * 9.0);
    vec3 seen = ring(sky, toRing(spot, time), toRing(bounce, time), pixel * 2.0, time, false);
    float haze = exp(-t * 0.10);
    color = mix(mix(vec3(0.026, 0.050, 0.092), vec3(0.19, 0.095, 0.050), exp(-p.x * p.x * 0.8)),
        vec3(0.008, 0.013, 0.024) + seen * shine * vec3(0.95, 1.05, 1.2), haze);
  }
  color = ring(color, toRing(vec3(0.0, 0.0, 3.0), time), toRing(ray, time), pixel, time, true);

  color += shafts(p, source, grain, time) * 1.8;
  return grade(color, p, grain);
}
`;

const VERTEX = "attribute vec2 a;void main(){gl_Position=vec4(a,0,1);}";
const FRAGMENT = `precision highp float;
uniform vec2 uCenter;
uniform float uScale, uTime, uRatio, uHeight;
${SHADER}
void main() {
  vec2 at = vec2(gl_FragCoord.x, uHeight - gl_FragCoord.y) / uRatio;
  gl_FragColor = vec4(halo(at, uCenter, uScale, uTime), 1.0);
}`;

/** Where the ring sits, in CSS pixels. Keep in step with haloPlacement. */
export function placement(width, height, mode) {
  // Around the digits of the full-screen timer, upright or sideways.
  if (mode === "focus")
    return {
      x: width * 0.5,
      y: height * 0.46,
      scale: Math.max(width * 0.4, height * 0.3),
    };
  if (mode === "phone") return { x: width * 0.8, y: 190, scale: width * 0.62 };
  return {
    x: width * 0.7,
    y: height * 0.42,
    scale: Math.max(width * 0.4, height * 0.5),
  };
}

function prepare(canvas, picky) {
  // A computer drawing this without a graphics chip keeps the still artwork.
  const gl = canvas.getContext("webgl", {
    alpha: false,
    antialias: false,
    depth: false,
    failIfMajorPerformanceCaveat: picky,
    powerPreference: "low-power",
  });
  if (!gl) return null;
  const program = gl.createProgram();
  for (const [type, source] of [
    [gl.VERTEX_SHADER, VERTEX],
    [gl.FRAGMENT_SHADER, FRAGMENT],
  ]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(
    gl.ARRAY_BUFFER,
    new Float32Array([-1, -1, 3, -1, -1, 3]),
    gl.STATIC_DRAW,
  );
  const corner = gl.getAttribLocation(program, "a");
  gl.enableVertexAttribArray(corner);
  gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
  const at = (name) => gl.getUniformLocation(program, name);
  const places = {
    center: at("uCenter"),
    scale: at("uScale"),
    time: at("uTime"),
    ratio: at("uRatio"),
    height: at("uHeight"),
  };
  return (seconds, mode, sharpness) => {
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    // Capped, so a large or very sharp screen costs no more.
    const most = mode === "focus" ? 300000 : 700000;
    const limit = Math.sqrt(most / Math.max(width * height, 1));
    const ratio = Math.min(devicePixelRatio || 1, 1.5, limit) * sharpness;
    const w = Math.round(width * ratio);
    const h = Math.round(height * ratio);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
    }
    const spot = placement(width, height, mode);
    gl.uniform2f(places.center, spot.x, spot.y);
    gl.uniform1f(places.scale, spot.scale);
    gl.uniform1f(places.time, seconds);
    gl.uniform1f(places.ratio, ratio);
    gl.uniform1f(places.height, h);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
}

/**
 * Starts the moving artwork, or leaves the still one if it can't run. Nothing
 * is drawn while the page is hidden or, on a computer, not the active window.
 * Phones pass `onlyFocus`: they show a picture of the ring, which costs nothing,
 * and draw it live only behind the full-screen timer.
 */
export function startHalo(backdrop, { onlyFocus = false } = {}) {
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const phone = matchMedia("(max-width: 719px)");
  const touch = matchMedia("(pointer: coarse)");
  let canvas = null;
  let draw = null;
  let frame = 0;
  let timer = 0;
  let last = 0;
  let seconds = 0;
  let sharpness = 1;
  let slow = 0;
  let focus = false;
  let held = false;
  let retries = 3;

  const seen = () =>
    !document.hidden && (touch.matches || document.hasFocus());
  const moving = () => draw && seen() && !held && !still.matches;
  // The ring turns slowly, so a few frames a second look smooth.
  const pace = 66;

  function tick(now) {
    frame = 0;
    if (!draw || document.hidden) return;
    const late = now - last;
    last = now;
    if (moving() && late < 1000)
      seconds += (late / 1000) * (focus ? 2 : 1);
    // Struggling graphics get a softer picture rather than a sluggish app.
    slow = late > pace * 2 && late < 2000 ? slow + 1 : 0;
    if (slow > 12 && sharpness > 0.4) {
      sharpness *= 0.7;
      slow = 0;
    }
    draw(
      seconds,
      focus ? "focus" : phone.matches ? "phone" : "computer",
      sharpness,
    );
    if (moving()) timer = setTimeout(wake, pace - 10);
  }
  /** Draws once, and carries on from there if the ring may move. */
  function wake() {
    clearTimeout(timer);
    if (draw && !frame) frame = requestAnimationFrame(tick);
  }
  function rest() {
    clearTimeout(timer);
    cancelAnimationFrame(frame);
    frame = 0;
  }
  function stop() {
    rest();
    draw = null;
    const old = canvas;
    canvas = null;
    old?.remove();
    // Hands the memory back now instead of whenever the browser tidies up.
    old?.getContext("webgl")?.getExtension("WEBGL_lose_context")?.loseContext();
    backdrop.classList.remove("moving");
  }
  function start() {
    if (canvas) return wake();
    if (document.hidden || (onlyFocus && !focus)) return;
    const mine = (canvas = document.createElement("canvas"));
    backdrop.append(canvas);
    draw = prepare(canvas, !touch.matches);
    if (!draw) {
      stop();
      return;
    }
    // Phones may take the graphics away while the app is in the background.
    canvas.addEventListener("webglcontextlost", () => {
      if (canvas !== mine) return;
      stop();
      if (retries-- > 0) setTimeout(start, 1000);
    });
    backdrop.classList.add("moving");
    wake();
  }
  addEventListener("resize", wake);
  addEventListener("focus", wake);
  addEventListener("blur", () => seen() || rest());
  still.addEventListener("change", wake);
  document.addEventListener("visibilitychange", () =>
    document.hidden ? rest() : start(),
  );
  start();
  return {
    /** Moves the ring behind the full-screen timer, or back. */
    focus(on) {
      focus = on;
      if (!onlyFocus) return wake();
      if (!on) return stop();
      retries = 3;
      // Preparing the artwork takes a moment, so the timer appears first.
      setTimeout(start, 400);
    },
    /** Keeps the ring still, for a timer that isn't running. */
    hold(on) {
      if (held === on) return;
      held = on;
      wake();
    },
  };
}
