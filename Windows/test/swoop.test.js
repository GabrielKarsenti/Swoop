import assert from "node:assert/strict";
import { connect } from "node:tls";
import { once } from "node:events";
import { test } from "node:test";
import { Brain, address, opens, pick } from "../src/brain.js";
import { Host } from "../src/host.js";
import { Kind, PacketReader, message, named, packet, read } from "../src/packets.js";
import { addresses, fresh, link, parse } from "../src/pairing.js";

const memory = () => ({ kept: [], async load() { return this.kept; }, async save(x) { this.kept = structuredClone(x); } });
const apps = [{ name: "Notepad", id: "notepad" }, { name: "Google Chrome", id: "chrome" }, { name: "Word", id: "word" }, { name: "WordPad", id: "wordpad" }, { name: "Visual Studio Code", id: "code" }, { name: "Visual Studio 2026", id: "vs" }];

async function set({ claude = async () => "42", wait } = {}) {
  const opened = [], store = memory();
  const pc = { apps: async () => apps, launch: async (a) => opened.push(a.id), browse: async (u) => opened.push(u) };
  const host = new Host({ name: "Test PC", store, brain: new Brain({ pc, claude }), port: 0, patience: wait });
  await host.open();
  return { host, store, opened };
}
/** What a phone or a Mac does. */
async function device(pairing, { id = "one", channel = "talk", version = 1 } = {}) {
  const socket = connect({
    host: "127.0.0.1", port: pairing.port, minVersion: "TLSv1.2", maxVersion: "TLSv1.2", ciphers: "ECDHE-PSK-CHACHA20-POLY1305",
    pskCallback: () => ({ psk: Buffer.from(pairing.secret, "base64"), identity: pairing.name }), checkServerIdentity: () => undefined,
  });
  await once(socket, "secureConnect");
  const reader = new PacketReader(), got = [], waiting = [];
  socket.on("data", (d) => { for (const p of reader.add(d)) { got.push(read(p)); waiting.splice(0).forEach((f) => f()); } });
  socket.on("close", () => waiting.splice(0).forEach((f) => f()));
  socket.on("error", () => {});
  const until = async (is) => {
    for (;;) {
      const at = got.findIndex(is);
      if (at >= 0) return got.splice(0, at + 1).at(-1);
      if (socket.destroyed) throw new Error("closed");
      await new Promise((f) => waiting.push(f));
    }
  };
  const send = (...m) => socket.write(message(...m));
  send("hello", named({ version, device: { id, name: "MacBook" }, channel }));
  return { socket, send, until, state: (is) => until((m) => m.name === "state" && is(m.first)).then((m) => m.first) };
}
async function paired(host, id) {
  const d = await device(parse(host.offer()), { id });
  const { renewed } = (await d.until((m) => m.name === "welcome")).first;
  d.send("kept");
  await d.state(() => true);
  return { ...d, pairing: renewed };
}

test("packets survive any cut", () => {
  const all = Buffer.concat([message("say", "open Notepad"), packet(Kind.microphone, Buffer.alloc(700, 3)), message("stop")]);
  for (const size of [1, 4, 5, 6, 333, all.length]) {
    const reader = new PacketReader(), got = [];
    for (let at = 0; at < all.length; at += size) got.push(...reader.add(all.subarray(at, at + size)));
    assert.equal(got.length, 3);
    assert.equal(read(got[0]).first, "open Notepad");
    assert.equal(read(got[2]).name, "stop");
  }
  assert.throws(() => new PacketReader().add(Buffer.from("GET / HTTP/1.1")));
  assert.throws(() => new PacketReader().add(Buffer.from([1, 255, 255, 255, 255])));
});
test("a message Swift wrote is read the same", () => {
  assert.deepEqual(JSON.parse(message("answer", "AB", true).subarray(5)), { answer: { _0: "AB", _1: true } });
  assert.deepEqual(JSON.parse(message("stop").subarray(5)), { stop: {} });
  assert.equal(read(packet(1, Buffer.from("[1]"))), undefined);
  assert.equal(read(packet(1, Buffer.from('{"a":{},"b":{}}'))), undefined);
});
test("the code", () => {
  const pairing = fresh("PC", ["100.64.0.1"]);
  assert.deepEqual(parse("Open " + link(pairing) + " now"), pairing);
  assert.equal(parse("swoop://pair?code=abc"), undefined);
  assert.equal(parse(link({ ...pairing, secret: "short" })), undefined);
  assert.deepEqual(addresses({ a: [{ family: "IPv4", address: "192.168.1.4" }, { family: "IPv4", address: "169.254.1.1" }], b: [{ family: "IPv4", address: "100.70.0.2" }], c: [{ family: "IPv4", address: "127.0.0.1", internal: true }] }), ["100.70.0.2", "192.168.1.4"]);
});
test("a code pairs one device, once", async () => {
  const { host, store } = await set();
  const code = parse(host.offer());
  const d = await device(code);
  const welcome = (await d.until((m) => m.name === "welcome")).first;
  assert.equal(welcome.mac, "Test PC");
  assert.notEqual(welcome.renewed.secret, code.secret);
  // Nothing before the new secret is in the device's keychain.
  d.send("say", "open Notepad");
  d.send("kept");
  assert.equal((await d.state(() => true)).request, "");
  assert.equal(store.kept.length, 1);
  await assert.rejects(device(code), "the old code is worth nothing");
  // It comes back on another network, and the old connection goes. Sooner, it would only be another try of the same.
  await new Promise((f) => setTimeout(f, 1050));
  const again = await device(welcome.renewed);
  assert.equal((await again.until((m) => m.name === "welcome")).first.renewed, undefined);
  if (!d.socket.destroyed) await once(d.socket, "close");
  await host.close();
});
test("without the secret there is no way in", async () => {
  const { host } = await set();
  const { pairing } = await paired(host);
  await assert.rejects(device({ ...pairing, secret: Buffer.alloc(32, 1).toString("base64") }));
  await assert.rejects(device({ ...pairing, name: "abcdef" }));
  const plain = (await import("node:net")).connect(host.port, "127.0.0.1");
  plain.on("error", () => {});
  plain.write("GET / HTTP/1.1\r\n\r\n");
  plain.resume();
  await once(plain, "close");
  await host.close();
});
test("a code runs out", async () => {
  const { host } = await set({ wait: 20 });
  const code = parse(host.offer());
  await new Promise((f) => setTimeout(f, 60));
  await assert.rejects(device(code));
  await host.close();
});
test("open an app and a site", async () => {
  const { host, opened } = await set();
  const d = await paired(host);
  d.send("say", "Please open Notepad and then github.com.");
  const state = await d.state((s) => s.answer);
  assert.equal(state.answer, "Opened Notepad and github.com.");
  assert.equal(state.busy, false);
  assert.deepEqual(opened, ["notepad", "https://github.com"]);
  // Nothing opens when a part isn't clear.
  d.send("say", "open Chrome and Word and Banana");
  assert.match((await d.state((s) => s.failed)).answer, /Chrome/);
  assert.equal(opened.length, 2);
  await host.close();
});
test("a question goes to Claude, and stop stops it", async () => {
  let stopped = false;
  const claude = (text, { signal, onText }) => new Promise((resolve, reject) => {
    onText("Par");
    if (text.includes("France")) return resolve("Paris.");
    signal.addEventListener("abort", () => { stopped = true; reject(new Error("Stopped.")); });
  });
  const { host } = await set({ claude });
  const d = await paired(host);
  d.send("say", "What is the capital of France?");
  await d.state((s) => s.answer === "Par" && s.busy);
  await d.state((s) => s.answer === "Paris." && !s.busy);
  d.send("say", "Think for a long time");
  await d.state((s) => s.answer === "Par");
  d.send("stop");
  await d.state((s) => s.answer === "Stopped." && !s.busy);
  assert.equal(stopped, true);
  await host.close();
});
test("two devices see the same, and one can be forgotten", async () => {
  const { host, store } = await set();
  const [a, b] = [await paired(host, "one"), await paired(host, "two")];
  a.send("say", "open Word");
  await b.state((s) => s.answer === "Opened Word.");
  assert.equal(host.connected().length, 2);
  a.send("unpair");
  await once(a.socket, "close");
  assert.equal(store.kept.length, 1);
  await assert.rejects(device(a.pairing));
  await host.close();
});
test("another version is told so", async () => {
  const { host } = await set();
  const { pairing } = await paired(host);
  const d = await device(pairing, { version: 2 });
  assert.equal((await d.until((m) => m.name === "trouble")).first, "Update Swoop on your PC.");
  await host.close();
});
test("what counts as opening something", () => {
  assert.deepEqual(opens("Open the calculator app"), ["calculator"]);
  assert.deepEqual(opens("Swoop, launch Spotify, Slack and Teams."), ["Spotify", "Slack", "Teams"]);
  assert.equal(opens("How do I open a jar?"), undefined);
  assert.equal(opens("open the document I was writing yesterday about cats"), undefined);
  assert.equal(address("Github.com/me"), "https://github.com/me");
  assert.equal(address("file:///C:/x"), undefined);
  assert.equal(address("notepad"), undefined);
  assert.equal(pick("word", apps).id, "word");
  assert.equal(pick("google", apps).id, "chrome");
  assert.equal(pick("visual studio", apps), undefined);
});
test("a device that tries several addresses at once keeps one connection", async () => {
  const { host, store } = await set();
  const code = parse(host.offer());
  const tries = await Promise.all([1, 2, 3, 4].map(() => device(code)));
  const answers = await Promise.all(tries.map((d) => d.until((m) => m.name === "welcome").then((m) => [d, m.first.renewed], () => undefined)));
  const [first, ...others] = answers.filter(Boolean);
  assert.equal(others.length, 0);
  first[0].send("kept");
  await first[0].state(() => true);
  assert.equal(store.kept.length, 1);
  assert.equal(host.connected().length, 1);
  await host.close();
});
