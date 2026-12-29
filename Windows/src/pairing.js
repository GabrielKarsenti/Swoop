// What one device and this PC share. Whoever holds the secret can control the PC. The same as Sources/Policy/Link/Pairing.swift.
import { randomBytes } from "node:crypto";
import { networkInterfaces } from "node:os";

export const port = 47_623;
/** How long an unused code can pair a device. */
export const patience = 600_000;

const isTailscale = (address) => {
  const [a, b] = address.split(".").map(Number);
  return a === 100 && b >= 64 && b <= 127;
};
/** Tailscale's own range first, then the local network. */
export function addresses(all = networkInterfaces()) {
  const usable = Object.values(all).flat()
    .filter((x) => x.family === "IPv4" && !x.internal && !x.address.startsWith("169.254."))
    .map((x) => x.address);
  return [...usable.filter(isTailscale), ...usable.filter((x) => !isTailscale(x))].slice(0, 6);
}
export function fresh(name, hosts = addresses(), at = port) {
  return { name: randomBytes(6).toString("hex"), secret: randomBytes(32).toString("base64"), mac: name.slice(0, 60), hosts, port: at };
}
/** The same PC with a secret that was never shown on a screen. */
export const renewed = (pairing) => ({ ...pairing, secret: randomBytes(32).toString("base64") });

export const link = (pairing) => "swoop://pair?code=" + Buffer.from(JSON.stringify(pairing)).toString("base64url");
export function parse(text) {
  const code = /swoop:\/\/pair\?code=([A-Za-z0-9_-]{1,3999})/.exec(text)?.[1];
  if (!code) return undefined;
  try {
    const pairing = JSON.parse(Buffer.from(code, "base64url").toString("utf8"));
    return usable(pairing) ? pairing : undefined;
  } catch { return undefined; }
}
export function usable(p) {
  return typeof p?.secret === "string" && Buffer.from(p.secret, "base64").length === 32
    && /^[0-9a-fA-F]{4,40}$/.test(p.name) && typeof p.mac === "string" && p.mac.length <= 80
    && Array.isArray(p.hosts) && p.hosts.length <= 8 && p.hosts.every((h) => typeof h === "string" && h.length > 0 && h.length <= 255)
    && Number.isInteger(p.port) && p.port > 0 && p.port < 65536;
}
