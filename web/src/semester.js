/**
 * Rutgers–New Brunswick fall and spring semesters. Keep in step with
 * lib/semester.dart. Source, checked October 12, 2026:
 * https://scheduling.rutgers.edu/academic-calendar/
 */
const semesters = [
  ["Fall 2026", "2026-09-01", "2026-12-10", "2026-12-22"],
  ["Spring 2027", "2027-01-19", "2027-05-03", "2027-05-12"],
  ["Fall 2027", "2027-09-01", "2027-12-13", "2027-12-23"],
  ["Spring 2028", "2028-01-18", "2028-05-01", "2028-05-10"],
  ["Fall 2028", "2028-09-05", "2028-12-13", "2028-12-22"],
  ["Spring 2029", "2029-01-16", "2029-04-30", "2029-05-09"],
].map(([name, ...dates]) => {
  const [start, classesEnd, end] = dates.map(dayNumber);
  return { name, start, classesEnd, end };
});

// Whole UTC days, so daylight saving never shortens one.
function dayNumber(date) {
  return Date.parse(`${date}T00:00:00Z`) / 86400000;
}
const today = (now) =>
  Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) / 86400000;
const days = (count) => `${count} ${count === 1 ? "day" : "days"}`;

/** The current semester, or the wait for the next one. */
export function semesterCountdown(now) {
  const day = today(now);
  const term = semesters.find((item) => day <= item.end);
  if (!term)
    return {
      title: "Rutgers calendar",
      detail: "Halo needs the next semester dates",
      progress: 0,
    };
  const { name, start, classesEnd, end } = term;
  if (day < start)
    return {
      title: `${days(start - day)} to ${name}`,
      detail: name.startsWith("Spring") ? "Winter break" : "Summer break",
      progress: 0,
    };
  return {
    title: day === end ? `Last day of ${name}` : `${days(end - day)} left`,
    detail:
      day < classesEnd
        ? `${name}, classes end in ${days(classesEnd - day)}`
        : day === classesEnd
          ? `${name}, last day of classes`
          : `${name}, finals`,
    progress: (day - start) / (end - start),
  };
}

export function graduationCountdown(date, now) {
  const day = dayNumber(date);
  if (Number.isNaN(day)) return "";
  const left = day - today(now);
  return left > 0
    ? `${days(left)} to graduation`
    : left === 0
      ? "Graduation is today"
      : "Graduated";
}
