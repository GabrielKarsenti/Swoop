// The only part that needs Windows. Nothing here goes through a shell, so words in a request never become a command.
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

function run(program, args, { input = "", signal, onLine, limit = 30_000 } = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(program, args, { windowsHide: true, signal, stdio: ["pipe", "pipe", "pipe"] });
    let out = "", rest = "", problem = "";
    const late = setTimeout(() => child.kill(), limit);
    child.stdout.setEncoding("utf8").on("data", (data) => {
      out += data;
      if (!onLine) return;
      const lines = (rest + data).split("\n");
      rest = lines.pop();
      lines.forEach(onLine);
    });
    child.stderr.setEncoding("utf8").on("data", (data) => { problem = (problem + data).slice(-400); });
    child.on("error", (e) => { clearTimeout(late); reject(e.name === "AbortError" ? new Error("Stopped.") : e); });
    child.on("close", (code) => {
      clearTimeout(late);
      code === 0 ? resolve(out) : reject(new Error(problem.trim() || `${program} stopped with ${code}.`));
    });
    child.stdin.on("error", () => {});
    child.stdin.end(input);
  });
}
const powershell = (script, input) => run("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script], { input });
/** `explorer.exe` opens things and then ends with 1 even when it worked, so only a failed start counts. */
const explorer = (what) => new Promise((resolve, reject) => {
  const child = spawn("explorer.exe", [what], { detached: true, stdio: "ignore" });
  child.on("error", reject).on("spawn", () => { child.unref(); resolve(); });
});

export const pc = {
  /** Everything in the Start menu. */
  async apps() {
    const found = JSON.parse(await powershell("[Console]::OutputEncoding = [Text.Encoding]::UTF8; ConvertTo-Json -Compress @(Get-StartApps | Select-Object Name, AppID)") || "[]");
    return found.map((x) => ({ name: x.Name, id: x.AppID }));
  },
  launch: (app) => explorer(`shell:AppsFolder\\${app.id}`),
  async browse(url) {
    const { protocol } = new URL(url);
    if (protocol !== "https:" && protocol !== "http:") throw new Error("That isn’t a website.");
    await explorer(url);
  },
};

/** Where Claude's own installer puts it, which may not be in the PATH of an open window yet. */
const usual = join(homedir(), ".local", "bin", "claude.exe");

/** Claude Code on this PC, with the account that is signed in there. It gets no tools and none of the user's settings. */
export function claude({ program = existsSync(usual) ? usual : "claude.exe", model = "sonnet", name = "this PC" } = {}) {
  return async (text, { signal, onText }) => {
    let words = "", final = "";
    await run(program, [
      "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--model", model, "--tools", "",
      "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
      "--system-prompt", `You are Swoop, an assistant on a Windows PC called ${name}. Answer in a few plain sentences. You can’t see or touch the PC yet, so say so when that is what they need.`,
    ], {
      input: text, signal, limit: 180_000,
      onLine(line) {
        let event;
        try { event = JSON.parse(line); } catch { return; }
        const more = event.type === "stream_event" && event.event?.delta?.type === "text_delta" ? event.event.delta.text : "";
        if (more) onText(words += more);
        if (event.type === "result") final = event.result ?? "";
      },
    }).catch((e) => { throw e.code === "ENOENT" ? new Error("I didn’t find claude.exe. Install Claude Code on this PC with its Windows installer, not with npm.") : e; });
    return (final || words).trim();
  };
}

/** Paired devices in one file, encrypted by Windows for this user, so another account or another PC can't read it. */
export function store(folder) {
  const file = join(folder, "devices.bin");
  const protect = (way) => `Add-Type -AssemblyName System.Security; $b = [Convert]::FromBase64String([Console]::In.ReadToEnd()); [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::${way}($b, $null, 'CurrentUser'))`;
  return {
    async load() {
      let kept;
      try { kept = await readFile(file, "utf8"); } catch (e) { if (e.code === "ENOENT") return []; throw e; }
      return JSON.parse(Buffer.from((await powershell(protect("Unprotect"), kept)).trim(), "base64").toString("utf8"));
    },
    async save(devices) {
      await mkdir(folder, { recursive: true });
      const kept = await powershell(protect("Protect"), Buffer.from(JSON.stringify(devices)).toString("base64"));
      await writeFile(file + ".new", kept.trim());
      await rename(file + ".new", file);
    },
  };
}
