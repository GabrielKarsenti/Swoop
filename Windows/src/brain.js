// What to do with a request. Opening something goes by rules and is instant. Everything else is a question for Claude,
// which gets no tools in this version, so it can answer but not touch the PC.
const site = /^(?:https?:\/\/)?((?:[a-z0-9-]+\.)+[a-z]{2,})(\/\S*)?$/i;

/** “Open Notepad and then github.com” → what to open, or nothing when it is about something else. */
export function opens(text) {
  const plain = text.trim().replace(/^(?:hey\s+)?swoop[, ]+/i, "").replace(/^(?:please|can you|could you)\s+/i, "").replace(/[.!?]+$/, "").replace(/\s+please$/i, "");
  const what = /^(?:open|launch|start)(?:\s+up)?\s+(.+)$/i.exec(plain)?.[1];
  if (!what) return undefined;
  const names = what.split(/\s*,?\s+and(?:\s+then)?\s+(?:open\s+)?|\s*,\s*/i).map((x) => x.replace(/^(?:the|my)\s+/i, "").replace(/\s+app$/i, "").trim()).filter(Boolean);
  // “Open the door and tell me a story” isn't a list of apps. A name that doesn't exist is told apart later.
  return names.length && names.every((x) => x.split(/\s+/).length <= 4) ? names : undefined;
}
export function address(name) {
  const found = site.exec(name);
  return found ? `https://${found[1].toLowerCase()}${found[2] ?? ""}` : undefined;
}
const squeeze = (x) => x.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
/** The app somebody means: its exact name, or the only one that begins with it. Never a guess between two. */
export function pick(name, apps) {
  const wanted = squeeze(name);
  if (!wanted) return undefined;
  const exact = apps.find((a) => squeeze(a.name) === wanted);
  if (exact) return exact;
  const near = apps.filter((a) => squeeze(a.name).startsWith(wanted));
  return near.length === 1 ? near[0] : undefined;
}

export class Brain {
  #pc; #claude; #run = 0; #stop;
  /** `pc` opens things, `claude` answers a question and calls back with the words so far. */
  constructor({ pc, claude }) { this.#pc = pc; this.#claude = claude; }

  async ask(text, host) {
    if (!text) return;
    this.stop();
    const run = ++this.#run;
    const show = (changes) => { if (run === this.#run) host.show(changes); };
    const abort = new AbortController();
    this.#stop = abort;
    show({ request: text, answer: "", failed: false, busy: true, status: "Thinking…" });
    try {
      const answer = await this.#act(text, show, abort.signal);
      show({ answer, busy: false, status: "" });
    } catch (e) {
      show({ answer: e.message, busy: false, failed: true, status: "" });
    }
  }
  async #act(text, show, signal) {
    const names = opens(text);
    if (names) {
      const done = [];
      const apps = names.every(address) ? [] : await this.#pc.apps();
      const found = names.map((name) => ({ name, url: address(name), app: address(name) ? undefined : pick(name, apps) }));
      const missing = found.find((x) => !x.url && !x.app);
      // Nothing is opened unless all of it is clear.
      if (missing) throw new Error(`I didn’t find “${missing.name}” on this PC.`);
      for (const x of found) {
        if (signal.aborted) throw new Error("Stopped.");
        show({ status: `Opening ${x.app?.name ?? x.name}…` });
        await (x.url ? this.#pc.browse(x.url) : this.#pc.launch(x.app));
        done.push(x.app?.name ?? x.name);
      }
      return `Opened ${done.join(" and ")}.`;
    }
    const answer = await this.#claude(text, { signal, onText: (words) => show({ answer: words, status: "Answering…" }) });
    if (!answer) throw new Error("Claude didn’t answer.");
    return answer;
  }
  stop(host) {
    if (!this.#stop) return;
    this.#stop.abort();
    this.#stop = undefined;
    this.#run += 1;
    if (host?.state.busy) host.show({ busy: false, status: "", answer: "Stopped." });
  }
  /** Nothing in this version asks before it goes on. */
  answer() {}
}
