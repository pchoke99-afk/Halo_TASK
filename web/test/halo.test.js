import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import test from "node:test";
import { SHADER } from "../src/halo.js";

const desktop = new URL("../../shaders/halo.frag", import.meta.url);

test(
  "the browser and desktop apps draw the same ring",
  { skip: !existsSync(desktop) },
  () => assert.ok(readFileSync(desktop, "utf8").includes(SHADER)),
);
