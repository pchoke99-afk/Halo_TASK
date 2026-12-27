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

// A band-shaped world seen from outside: land and sea on the inner face,
// plated metal on the outer one. The world turns; its sun stays put.
vec3 halo(vec2 at, vec2 center, float scale, float time) {
  vec3 color = vec3(0.027, 0.035, 0.055);
  vec2 p = (at - center) / scale;
  p.y = -p.y;
  color += vec3(0.035, 0.075, 0.17) * exp(-dot(p, p) * 0.9);
  color += stars(at + vec2(time * 0.6, 0.0), 34.0, time);

  float tilt = -0.42 + 0.035 * sin(time * 0.05);
  float roll = -0.30 + 0.025 * sin(time * 0.037);
  vec3 eye = turnX(turnZ(vec3(0.0, 0.0, 3.0), roll), tilt);
  vec3 ray = turnX(turnZ(normalize(vec3(p, -2.8)), roll), tilt);
  vec3 sun = normalize(vec3(-0.45, 0.30, 0.80));

  float a = dot(ray.xz, ray.xz);
  float b = dot(eye.xz, ray.xz);
  float d = b * b - a * (dot(eye.xz, eye.xz) - 1.0);
  if (d <= 0.0) return color;
  float root = sqrt(d);
  float turn = time * 0.045;

  // Far wall: the living inner face.
  float t = (-b + root) / a;
  vec3 hit = eye + ray * t;
  float edge = t / (scale * 2.8) * 1.2;
  float y = abs(hit.y);
  vec3 normal = vec3(-hit.x, 0.0, -hit.z);
  float light = smoothstep(-0.35, 0.75, dot(normal, sun));
  float air = exp(-max(y - HALF_WIDTH, 0.0) * 26.0);
  color += vec3(0.10, 0.30, 0.62) * air * (0.12 + 0.5 * light) *
      smoothstep(0.0, 0.25, root);
  if (y < HALF_WIDTH + edge) {
    vec3 q = spin(hit, turn);
    float land = layers(q * vec3(5.0, 7.0, 5.0));
    float detail = noise(q * 46.0);
    vec3 ground = mix(vec3(0.016, 0.085, 0.20), vec3(0.03, 0.22, 0.36),
        smoothstep(0.36, 0.50, land));
    vec3 soil = mix(vec3(0.10, 0.21, 0.13), vec3(0.32, 0.31, 0.22),
        smoothstep(0.52, 0.66, land + detail * 0.08));
    ground = mix(ground, soil, smoothstep(0.495, 0.52, land + detail * 0.03));
    vec3 drift = spin(hit, turn * 1.35);
    float cloud = smoothstep(0.50, 0.72, layers(drift * vec3(7.0, 13.0, 7.0) + 60.0));
    ground = mix(ground, vec3(0.80, 0.88, 0.96), cloud * 0.85);
    ground *= 0.05 + 0.62 * light;
    ground += vec3(0.05, 0.16, 0.34) * (0.18 + 0.55 * light) *
        smoothstep(0.3, 1.0, y / HALF_WIDTH);
    float wall = smoothstep(HALF_WIDTH - 0.011, HALF_WIDTH - 0.007, y);
    ground = mix(ground, vec3(0.42, 0.52, 0.64) * (0.10 + 0.75 * light), wall);
    color = mix(color, ground, smoothstep(HALF_WIDTH + edge, HALF_WIDTH - edge, y));
  }

  // Near wall: the machined outer hull.
  t = (-b - root) / a;
  hit = eye + ray * t;
  edge = t / (scale * 2.8) * 1.2;
  y = abs(hit.y);
  if (y < HALF_WIDTH + edge) {
    normal = vec3(hit.x, 0.0, hit.z);
    vec3 q = spin(hit, turn);
    float along = atan(q.z, q.x) * 15.2788745; // 96 plates around
    float plate = hash(vec3(floor(along), floor(hit.y * 34.0), 2.0));
    float seam = smoothstep(0.03, 0.07, abs(fract(along) - 0.5) * -1.0 + 0.5);
    float rib = smoothstep(0.035, 0.05, abs(fract(along / 8.0) - 0.5));
    float lit = (0.10 + 0.95 * smoothstep(-0.2, 1.0, dot(normal, sun))) *
        smoothstep(0.02, 0.30, root);
    vec3 metal = vec3(0.17, 0.205, 0.26) * (0.72 + 0.42 * plate);
    metal *= mix(0.62, 1.0, seam) * mix(1.45, 1.0, rib);
    float groove = smoothstep(0.012, 0.018, abs(y - HALF_WIDTH * 0.42));
    metal *= mix(0.45, 1.0, groove);
    metal *= lit;
    float rim = smoothstep(HALF_WIDTH - 0.013, HALF_WIDTH - 0.008, y);
    metal = mix(metal, vec3(0.42, 0.52, 0.66) * lit, rim);
    float lamp = step(0.80, hash(vec3(floor(along * 2.0), 4.0, 8.0))) *
        smoothstep(0.30, 0.12, abs(fract(along * 2.0) - 0.5)) *
        smoothstep(0.006, 0.002, abs(y - HALF_WIDTH * 0.42)) *
        smoothstep(0.10, 0.40, root);
    metal += vec3(0.25, 0.62, 1.0) * lamp * 0.8;
    color = mix(color, metal, smoothstep(HALF_WIDTH + edge, HALF_WIDTH - edge, y));
  }
  return color;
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
  if (phone) return { x: width * 0.8, y: 200, scale: width * 0.62 };
  return {
    x: width * 0.7,
    y: height * 0.4,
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
