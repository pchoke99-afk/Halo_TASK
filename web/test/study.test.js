import test from "node:test";
import assert from "node:assert/strict";
import { StudyTimer } from "../src/study.js";
import { graduationCountdown, semesterCountdown } from "../src/semester.js";

test("Counts down to the end of the semester, then to the next one", () => {
  const on = (month, day, year = 2026) =>
    semesterCountdown(new Date(year, month - 1, day, 23, 59));
  assert.equal(on(10, 12).title, "71 days left");
  assert.equal(on(10, 12).detail, "Fall 2026, classes end in 59 days");
  assert.equal(on(10, 12).progress, 41 / 112);
  assert.equal(on(12, 11).detail, "Fall 2026, finals");
  assert.equal(on(12, 22).title, "Last day of Fall 2026");
  assert.equal(on(12, 26).title, "24 days to Spring 2027");
  assert.equal(on(1, 1, 2030).title, "Rutgers calendar");
  assert.equal(graduationCountdown("", new Date()), "");
  assert.equal(
    graduationCountdown("2027-03-15", new Date(2027, 2, 13)),
    "2 days to graduation",
  );
});

test("Study timer runs by the clock, survives a reload and moves to the break", () => {
  let now = 1e12;
  let saved;
  const finished = [];
  const open = (from) =>
    new StudyTimer(from, {
      onSave: (value) => (saved = structuredClone(value)),
      onFinished: (wasResting) => finished.push(wasResting),
      clock: () => now,
    });
  const timer = open(null);
  timer.setLengths({ focus: 50, rest: 10 });
  timer.setLengths({ focus: 0, rest: 999 });
  timer.start();
  now += 20 * 60000;
  timer.pause();
  now += 3600000;
  assert.equal(timer.label, "30:00");
  timer.start();

  now += 10 * 60000;
  const again = open(saved);
  assert.deepEqual([again.running, again.label], [true, "20:00"]);
  again.tick();
  assert.deepEqual(finished, []);
  now += 21 * 60000;
  again.tick();
  again.tick();
  assert.deepEqual(finished, [false]);
  assert.deepEqual(
    [again.running, again.resting, again.label],
    [false, true, "10:00"],
  );
  again.start();
  again.toggleOpen();
  again.toggleOpen();
  assert.equal(again.running, false);
  assert.equal(open({ focus: "x", endsAt: "y", left: -1 }).label, "25:00");
});
