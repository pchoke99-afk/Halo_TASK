/**
 * Repeating reminders. A rule is a short text such as "1d", "2w:14" (every two
 * weeks on Monday and Thursday) or "1m:31". The reminder's own date starts it.
 * Keep in step with lib/repeat.dart and notifier/service.py, which share the
 * examples in test/repeat_cases.json.
 */
const DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
export const LONG_DAYS = [
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
  "Sunday",
];

/** Monday is 1 and Sunday is 7. */
export const weekday = (date) => date.getDay() || 7;

export function parseRepeat(text) {
  const match = /^([1-9]\d{0,2})(?:(d)|(w):([1-7]{1,7})|(m):(\d{1,2}))$/.exec(
    text ?? "",
  );
  if (!match || /\s/.test(text)) return null;
  const every = Number(match[1]);
  if (match[2]) return { every, unit: "d" };
  if (match[3])
    return {
      every,
      unit: "w",
      days: [...new Set(match[4])].map(Number).sort(),
    };
  const day = Number(match[6]);
  return day >= 1 && day <= 31 ? { every, unit: "m", day } : null;
}

const on = (from, year, month, day) =>
  new Date(year, month, day, from.getHours(), from.getMinutes());
const daysBetween = (a, b) =>
  Math.round(
    (Date.UTC(b.getFullYear(), b.getMonth(), b.getDate()) -
      Date.UTC(a.getFullYear(), a.getMonth(), a.getDate())) /
      86400000,
  );

function* candidates(rule, from, after) {
  const y = from.getFullYear();
  const m = from.getMonth();
  const d = from.getDate();
  // Skip straight to the last step before `after`.
  const steps = (span) => Math.max(0, Math.floor(span / rule.every));
  if (rule.unit === "d") {
    const first = steps(daysBetween(from, after));
    for (let i = first; i < first + 3; i++)
      yield on(from, y, m, d + i * rule.every);
  } else if (rule.unit === "w") {
    const monday = d + 1 - weekday(from);
    const span = daysBetween(new Date(y, m, monday), after);
    const first = steps(Math.floor(span / 7));
    for (let i = first; i < first + 3; i++)
      for (const day of rule.days)
        yield on(from, y, m, monday + i * rule.every * 7 + day - 1);
  } else {
    const span = (after.getFullYear() - y) * 12 + after.getMonth() - m;
    const first = steps(span);
    for (let i = first; i < first + 3; i++) {
      const month = m + i * rule.every;
      const last = new Date(y, month + 1, 0).getDate();
      yield on(from, y, month, Math.min(rule.day, last));
    }
  }
}

/** The first time after both `from` and `after`, or null without a valid rule. */
export function nextRepeat(text, from, after = from) {
  const rule = parseRepeat(text);
  if (!rule) return null;
  for (const date of candidates(rule, from, after))
    if (date > from && date > after) return date;
  return null;
}

/** Moves a date that is not on one of the chosen weekdays to the next one. */
export function alignToRepeat(text, date) {
  const rule = parseRepeat(text);
  if (rule?.unit !== "w" || rule.days.includes(weekday(date))) return date;
  return nextRepeat(`1w:${rule.days.join("")}`, date);
}

export function formatRepeat(text) {
  const rule = parseRepeat(text);
  if (!rule) return "";
  if (text === "1w:12345") return "Every weekday";
  const { every, unit } = rule;
  const yearly = unit === "m" && every % 12 === 0;
  const count = yearly ? every / 12 : every;
  const name = yearly ? "year" : { d: "day", w: "week", m: "month" }[unit];
  const base = count === 1 ? `Every ${name}` : `Every ${count} ${name}s`;
  if (unit === "w")
    return `${base} on ${rule.days.map((day) => DAYS[day - 1]).join(", ")}`;
  return unit === "m" && !yearly ? `${base} on day ${rule.day}` : base;
}

/** The ready-made choices for a reminder on `date`. */
export function repeatChoices(date) {
  const name = LONG_DAYS[weekday(date) - 1];
  return [
    ["", "Does not repeat"],
    ["1d", "Every day"],
    ["1w:12345", "Every weekday"],
    [`1w:${weekday(date)}`, `Every week on ${name}`],
    [`2w:${weekday(date)}`, `Every 2 weeks on ${name}`],
    [`1m:${date.getDate()}`, `Every month on day ${date.getDate()}`],
    [`12m:${date.getDate()}`, "Every year"],
  ];
}

/** What finishing a task changes. A repeating one moves on to its next time. */
export function completionFields(task, remindAt, now = new Date()) {
  const next =
    remindAt &&
    nextRepeat(task.repeat, remindAt, remindAt > now ? remindAt : now);
  return next
    ? { completed_at: now.toISOString(), remind_at: next.toISOString() }
    : { is_completed: true, completed_at: now.toISOString() };
}

/** Keeps "every month" or "every week" true to a newly chosen date. */
export function rebaseRepeat(text, date) {
  const rule = parseRepeat(text);
  if (rule?.unit === "m") return `${rule.every}m:${date.getDate()}`;
  if (rule?.unit === "w" && rule.days.length === 1)
    return `${rule.every}w:${weekday(date)}`;
  return rule ? text : "";
}
