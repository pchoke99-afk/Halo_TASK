/** Phones only: a computer has room for the timer beside the tasks. */
export const isPhone = () =>
  matchMedia("(pointer: coarse)").matches &&
  Math.min(screen.width, screen.height) < 600;

/** Soft bells: three light strikes that ring out over each other. */
export function chime(audio) {
  if (audio?.state !== "running") return;
  for (const [strike, note] of [880, 1108.7, 1318.5].entries()) {
    const at = audio.currentTime + 0.05 + strike * 0.9;
    // A bell is a few tones at once, the higher ones fading first.
    for (const [ratio, level, length] of [
      [1, 0.22, 2.4],
      [2.76, 0.06, 1.1],
      [5.4, 0.025, 0.5],
    ]) {
      const tone = audio.createOscillator();
      const volume = audio.createGain();
      tone.frequency.value = note * ratio;
      volume.gain.setValueAtTime(0.0001, at);
      volume.gain.exponentialRampToValueAtTime(level, at + 0.012);
      volume.gain.exponentialRampToValueAtTime(0.0001, at + length);
      tone.connect(volume).connect(audio.destination);
      tone.start(at);
      tone.stop(at + length);
    }
  }
}

/** Leaves the page alone when nothing changed, which saves redrawing it. */
function setText(node, text) {
  if (node.textContent !== text) node.textContent = text;
}

/** The timer over the whole screen, for a phone propped up on a desk. */
export class FocusScreen {
  constructor(dialog, study, { onStart, onToggle }) {
    this.dialog = dialog;
    this.study = study;
    this.onStart = onStart;
    this.onToggle = onToggle;
    this.finished = null;
    this.lock = null;
    const on = (part, action) =>
      this.part(part).addEventListener("click", action);
    on("toggle", () => (study.running ? study.pause() : this.onStart()));
    on("end", () => {
      study.reset();
      dialog.close();
    });
    on("close", () => dialog.close());
    dialog.addEventListener("pointerdown", () => this.wake());
    dialog.addEventListener("keydown", () => this.wake());
    dialog.addEventListener("close", () => {
      clearTimeout(this.idle);
      this.finished = null;
      this.keepAwake();
      onToggle(false);
    });
    // The system drops the lock whenever the app is hidden.
    document.addEventListener("visibilitychange", () => this.keepAwake());
  }

  part(name) {
    return this.dialog.querySelector(`[data-focus="${name}"]`);
  }

  open() {
    if (!this.dialog.open) {
      this.dialog.showModal();
      this.onToggle(true);
    }
    this.finished = null;
    this.wake();
    this.render();
  }

  finish(wasResting) {
    if (!this.dialog.open) return;
    this.finished = wasResting ? "Break over" : "Focus done";
    this.wake();
    this.render();
  }

  /** Shows the buttons, then hides them again while the timer runs. */
  wake() {
    this.dialog.classList.remove("idle");
    clearTimeout(this.idle);
    this.idle = setTimeout(() => {
      if (this.study.running) this.dialog.classList.add("idle");
    }, 4000);
  }

  render() {
    if (!this.dialog.open) return;
    const { study, dialog } = this;
    if (study.running) this.finished = null;
    else dialog.classList.remove("idle");
    dialog.classList.toggle("resting", study.resting);
    dialog.classList.toggle("finished", Boolean(this.finished));
    dialog.classList.toggle("long", study.label.length > 5);
    setText(
      this.part("phase"),
      this.finished ??
        (study.resting ? "Break" : "Focus") + (study.running ? "" : " paused"),
    );
    if (this.part("time").textContent !== study.label) {
      this.part("time").textContent = study.label;
      this.part("left").style.transform =
        `scaleX(${study.remaining / study.length})`;
    }
    setText(
      this.part("toggle"),
      study.running
        ? "Pause"
        : this.finished
          ? study.resting
            ? "Start break"
            : "Start focus"
          : "Resume",
    );
    // Moves a little each minute, so still digits don't mark the screen.
    const minute = Math.floor(study.remaining / 60000);
    dialog.style.setProperty("--shift-x", `${((minute * 5) % 13) - 6}px`);
    dialog.style.setProperty("--shift-y", `${((minute * 3) % 9) - 4}px`);
    this.keepAwake();
  }

  /** Keeps the screen on while the timer runs here. */
  async keepAwake() {
    const wanted = () =>
      this.dialog.open && this.study.running && !document.hidden;
    if (!wanted()) {
      this.lock?.release().catch(() => {});
      this.lock = null;
      return;
    }
    if (this.asking || (this.lock && !this.lock.released)) return;
    this.asking = true;
    try {
      this.lock = await navigator.wakeLock?.request("screen");
    } catch {
      // Low Power Mode can refuse. The timer and its alert still work.
    } finally {
      this.asking = false;
    }
    if (!wanted()) {
      this.lock?.release().catch(() => {});
      this.lock = null;
    }
  }
}
