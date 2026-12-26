export const MAX_FOCUS = 180;
export const MAX_REST = 60;
const minutes = (value, fallback, most) =>
  Number.isInteger(value) && value >= 1 && value <= most ? value : fallback;

/**
 * Focus and break countdown. It stores when the phase ends instead of counting
 * ticks, so a sleeping phone or a reload cannot make it drift.
 */
export class StudyTimer {
  constructor(saved, { onSave, onFinished, clock = Date.now }) {
    this.onSave = onSave;
    this.onFinished = onFinished;
    this.clock = clock;
    this.open = saved?.open === true;
    this.resting = saved?.resting === true;
    this.focus = minutes(saved?.focus, 25, MAX_FOCUS);
    this.rest = minutes(saved?.rest, 5, MAX_REST);
    this.left =
      saved?.left > 0 && saved.left <= this.length ? saved.left : null;
    this.endsAt = Number.isFinite(saved?.endsAt) ? saved.endsAt : null;
  }

  get length() {
    return (this.resting ? this.rest : this.focus) * 60000;
  }
  get running() {
    return this.endsAt !== null;
  }
  /** Nothing has started, so the lengths can be changed. */
  get fresh() {
    return !this.running && this.left === null;
  }
  get remaining() {
    return this.running
      ? Math.max(0, this.endsAt - this.clock())
      : (this.left ?? this.length);
  }
  get label() {
    const seconds = Math.ceil(this.remaining / 1000);
    return [Math.floor(seconds / 60), seconds % 60]
      .map((part) => String(part).padStart(2, "0"))
      .join(":");
  }

  toggleOpen() {
    this.open = !this.open;
    // Closing study mode must not leave a hidden timer running.
    if (!this.open && this.running) this.pause();
    else this.save();
  }
  setLengths({ focus, rest }) {
    this.focus = minutes(focus, this.focus, MAX_FOCUS);
    this.rest = minutes(rest, this.rest, MAX_REST);
    this.save();
  }
  start() {
    if (this.running) return;
    this.endsAt = this.clock() + this.remaining;
    this.left = null;
    this.save();
  }
  pause() {
    if (!this.running) return;
    this.left = this.remaining || null;
    this.endsAt = null;
    this.save();
  }
  reset() {
    this.endsAt = this.left = null;
    this.resting = false;
    this.save();
  }
  /** Ends this phase early. */
  skip() {
    this.endsAt = this.left = null;
    this.resting = !this.resting;
    this.save();
  }
  tick() {
    if (!this.running || this.remaining > 0) return;
    const wasResting = this.resting;
    this.skip();
    this.onFinished?.(wasResting);
  }
  save() {
    const { open, focus, rest, resting, left, endsAt } = this;
    this.onSave({ open, focus, rest, resting, left, endsAt });
  }
}
