const at = (now, days, hour) =>
  new Date(now.getFullYear(), now.getMonth(), now.getDate() + days, hour);

export function reminderPresets(now) {
  const soon = new Date(now.getTime() + 60 * 60000);
  soon.setSeconds(0, 0);
  const evening = at(now, 0, 18);
  return [
    { label: "In 1 hour", date: soon },
    ...(evening - now > 30 * 60000
      ? [{ label: "This evening", date: evening }]
      : []),
    { label: "Tomorrow morning", date: at(now, 1, 9) },
    { label: "Next Monday", date: at(now, (8 - now.getDay()) % 7 || 7, 9) },
  ];
}

export function formatReminder(date, now) {
  const time = date.toLocaleTimeString(undefined, {
    hour: "numeric",
    minute: "2-digit",
  });
  // Rounding absorbs the 23 and 25 hour days around daylight saving changes.
  const days = Math.round((at(date, 0, 0) - at(now, 0, 0)) / 86400000);
  const name = { "-1": "Yesterday", 0: "Today", 1: "Tomorrow" }[days];
  if (name) return `${name} ${time}`;
  const day = date.toLocaleDateString(undefined, {
    weekday: "short",
    month: "short",
    day: "numeric",
    ...(date.getFullYear() === now.getFullYear() ? {} : { year: "numeric" }),
  });
  return `${day}, ${time}`;
}
