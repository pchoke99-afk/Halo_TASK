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
const vec3 SUN = vec3(-0.42, 0.28, 0.86);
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

// Draws the ring over the given color: land and sea on the inner face, plated metal
// on the outer one. The world turns; its sun stays put.
vec3 ring(vec3 color, vec3 eye, vec3 ray, float pixel, float time) {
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
  color += (vec3(0.13, 0.36, 0.74) * exp(-off * 30.0) +
      vec3(0.025, 0.070, 0.17) * exp(-off * 7.0)) * (0.08 + 0.62 * light) * ends;
  if (t > 0.0 && y < HALF_WIDTH + edge) {
    vec3 q = spin(hit, turn);
    float land = layers(q * vec3(5.0, 7.0, 5.0));
    float detail = noise(q * 46.0);
    vec3 ground = mix(vec3(0.012, 0.070, 0.18), vec3(0.03, 0.24, 0.38),
        smoothstep(0.36, 0.50, land));
    float shore = smoothstep(0.495, 0.52, land + detail * 0.03);
    // Sunlight glancing off the sea.
    float glint = pow(max(dot(reflect(ray, normal), sun), 0.0), 18.0);
    ground += vec3(1.0, 0.82, 0.58) * glint * 0.55 * (0.6 + 0.6 * detail);
    vec3 soil = mix(vec3(0.09, 0.20, 0.11), vec3(0.34, 0.30, 0.20),
        smoothstep(0.52, 0.66, land + detail * 0.08));
    ground = mix(ground, soil, shore);
    vec3 drift = spin(hit, turn * 1.35);
    float cloud = smoothstep(0.50, 0.72, layers(drift * vec3(7.0, 13.0, 7.0) + 60.0));
    ground = mix(ground, vec3(0.82, 0.88, 0.95), cloud * 0.85);
    ground *= vec3(0.03, 0.04, 0.06) + vec3(1.05, 0.98, 0.90) * light;
    // City light on the night side.
    float town = smoothstep(0.66, 0.90, noise(q * 58.0)) * shore * (1.0 - cloud);
    ground += vec3(1.0, 0.62, 0.26) * town * 0.55 * smoothstep(0.35, 0.02, light);
    ground += vec3(0.05, 0.17, 0.38) * (0.12 + 0.6 * light) *
        smoothstep(0.3, 1.0, y / HALF_WIDTH);
    float wall = smoothstep(HALF_WIDTH - 0.011, HALF_WIDTH - 0.007, y);
    ground = mix(ground, vec3(0.50, 0.66, 0.86) * (0.10 + 1.0 * light), wall);
    color = mix(color, ground, smoothstep(HALF_WIDTH + edge, HALF_WIDTH - edge, y));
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
    metal *= lit;
    float sheen = pow(max(dot(reflect(ray, normal), sun), 0.0), 10.0);
    metal += vec3(0.62, 0.72, 0.88) * sheen * 0.16 * (0.4 + plate) * seam;
    float rim = smoothstep(HALF_WIDTH - 0.013, HALF_WIDTH - 0.008, y);
    metal = mix(metal, vec3(0.42, 0.54, 0.70) * lit, rim);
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
  return vec3(1.0, 0.80, 0.56) * beam * exp(-reach * 2.0) * 0.40 +
      vec3(0.30, 0.48, 0.90) * beam * exp(-reach * 0.75) * 0.20;
}

// Film-style grade: soft highlights, cool shadows, warm lights, darker corners.
vec3 grade(vec3 color, vec2 p, float grain) {
  color *= 1.0 - 0.16 * smoothstep(0.7, 2.0, length(p));
  color = (color * (2.51 * color + 0.03)) / (color * (2.43 * color + 0.59) + 0.14);
  float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
  color = mix(vec3(luma), color, 0.94);
  color += vec3(-0.010, 0.004, 0.018) * (1.0 - smoothstep(0.0, 0.35, luma));
  color *= mix(vec3(1.0), vec3(1.05, 1.0, 0.93), smoothstep(0.25, 0.85, luma));
  // Held back so text on top stays readable, with grain to hide banding.
  return clamp(color * 0.66 + (grain - 0.5) * 0.010, 0.0, 1.0);
}

vec3 halo(vec2 at, vec2 center, float scale, float time) {
  vec2 p = (at - center) / scale;
  p.y = -p.y;
  float pixel = 1.2 / (scale * LENS);
  float grain = hash(vec3(floor(at), 1.0));
  vec3 ray = normalize(vec3(p, -LENS));
  vec2 source = vec2(-0.14, 0.395);
  float fall = dot(ray, MIRROR);
  vec3 color = vec3(0.020, 0.028, 0.046);
  if (fall > 0.0) {
    color += vec3(0.010, 0.024, 0.056) * exp(-dot(p, p) * 0.9);
    color += vec3(0.018, 0.045, 0.090) * exp(-fall * 14.0);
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
        vec3(0.018, 0.045, 0.090) * exp(-abs(bounce.y) * 9.0);
    vec3 seen = ring(sky, toRing(spot, time), toRing(bounce, time), pixel * 2.0, time);
    float haze = exp(-t * 0.10);
    color = mix(vec3(0.026, 0.050, 0.092),
        vec3(0.008, 0.013, 0.024) + seen * shine * vec3(0.95, 1.05, 1.2), haze);
  }
  color = ring(color, toRing(vec3(0.0, 0.0, 3.0), time), toRing(ray, time), pixel, time);

  // The sun, rising over the far edge, with its own bloom.
  float reach = length(p - source);
  float clear = 1.0 - blocked(p, time);
  color += vec3(1.0, 0.92, 0.80) * smoothstep(0.022, 0.012, reach) * 2.0 * clear;
  color += vec3(1.0, 0.74, 0.46) * (exp(-reach * 26.0) * 0.55 + exp(-reach * 7.0) * 0.10);
  color += shafts(p, source, grain, time);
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
export function placement(width, height, phone) {
  if (phone) return { x: width * 0.8, y: 190, scale: width * 0.62 };
  return {
    x: width * 0.7,
    y: height * 0.42,
    scale: Math.max(width * 0.4, height * 0.5),
  };
}

function prepare(canvas) {
  // A computer drawing this without a graphics chip keeps the still artwork.
  const gl = canvas.getContext("webgl", {
    alpha: false,
    antialias: false,
    depth: false,
    failIfMajorPerformanceCaveat: true,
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
  return (seconds, phone) => {
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    const ratio = Math.min(devicePixelRatio || 1, 1.5);
    const w = Math.round(width * ratio);
    const h = Math.round(height * ratio);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
    }
    const spot = placement(width, height, phone);
    gl.uniform2f(places.center, spot.x, spot.y);
    gl.uniform1f(places.scale, spot.scale);
    gl.uniform1f(places.time, seconds);
    gl.uniform1f(places.ratio, ratio);
    gl.uniform1f(places.height, h);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
}

/** Starts the moving artwork, or leaves the still one if it can't run. */
export function startHalo(backdrop) {
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const phone = matchMedia("(max-width: 719px)");
  let canvas = null;
  let draw = null;
  let frame = 0;
  let last = -Infinity;

  function tick(now) {
    frame = 0;
    if (!draw) return;
    // Thirty frames a second is smooth for something this slow.
    if (now - last > 31) {
      last = now;
      draw(still.matches ? 0 : now / 1000, phone.matches);
    }
    if (!still.matches) frame = requestAnimationFrame(tick);
  }
  function wake() {
    last = -Infinity;
    if (!frame) frame = requestAnimationFrame(tick);
  }
  function stop() {
    draw = null;
    canvas?.remove();
    canvas = null;
    backdrop.classList.remove("moving");
  }
  function start() {
    if (canvas) return wake();
    canvas = document.createElement("canvas");
    backdrop.append(canvas);
    draw = prepare(canvas);
    if (!draw) {
      stop();
      return;
    }
    // Phones may take the graphics away while the app is in the background.
    canvas.addEventListener("webglcontextlost", stop);
    backdrop.classList.add("moving");
    wake();
  }
  addEventListener("resize", () => draw && wake());
  still.addEventListener("change", () => draw && wake());
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) start();
  });
  start();
}
