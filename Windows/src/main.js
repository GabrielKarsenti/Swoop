import { hostname } from "node:os";
import { join } from "node:path";
import { Brain } from "./brain.js";
import { Host } from "./host.js";
import { claude, pc, store } from "./windows.js";

if (process.platform !== "win32") {
  console.error("This is Swoop for Windows. On a Mac, use Swoop itself.");
  process.exit(1);
}
const name = hostname();
const host = new Host({ name, store: store(join(process.env.LOCALAPPDATA, "Swoop")), brain: new Brain({ pc, claude: claude({ name }) }) });
await host.open();
console.log(`Swoop is ready on ${name}.`);
if (process.argv.includes("--pair") || !host.devices.length) {
  console.log("\nOpen this link on the device that should control this PC. It works once, for ten minutes:\n\n" + host.offer() + "\n");
}
let before = "";
host.onChange = () => {
  const now = host.connected().join(", ");
  if (now !== before) console.log(now ? `Connected: ${now}` : "Nobody is connected.");
  before = now;
};
