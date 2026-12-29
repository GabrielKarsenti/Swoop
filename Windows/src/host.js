// The door for paired devices: Swoop on a Mac, an iPhone or an iPad. It speaks what Sources/Swoop/PhoneLink.swift does,
// so a device can't tell this PC from a Mac except by what it can do.
import { createServer } from "node:tls";
import { randomUUID } from "node:crypto";
import { PacketReader, message, read } from "./packets.js";
import { addresses, fresh, link, patience, port as usual, renewed } from "./pairing.js";

export const version = 1;
const cipher = "ECDHE-PSK-CHACHA20-POLY1305";

/** Everything a device shows of this PC. Swift wants every one of these to be there. */
export const blank = () => ({
  status: "", heard: "", request: "", answer: "", busy: false, listening: false, failed: false, front: "", locked: false, sees: false,
});

export class Host {
  #store; #brain; #name; #server; #offer; #lapse;
  #guests = new Set();
  state = blank();
  devices = [];
  onChange = () => {};

  /** `store` keeps the paired devices, `brain` does what they ask. */
  constructor({ name, store, brain, port = usual, patience: wait = patience }) {
    this.#name = name;
    this.#store = store;
    this.#brain = brain;
    this.port = port;
    this.wait = wait;
  }
  async open() {
    this.devices = await this.#store.load();
    this.#server = createServer({
      minVersion: "TLSv1.2", maxVersion: "TLSv1.2", ciphers: cipher, ecdhCurve: "X25519:P-256:P-384",
      // Without the secret there is no connection at all, and an unknown name learns nothing.
      pskCallback: (socket, identity) => {
        // Which pairing opens this connection. TLS checks its secret.
        socket.swoopName = identity;
        return this.#secret(identity);
      },
    }, (socket) => this.#welcome(socket));
    this.#server.on("tlsClientError", () => {});
    await new Promise((resolve, reject) => {
      this.#server.once("error", reject);
      this.#server.listen(this.port, () => { this.#server.off("error", reject); resolve(); });
    });
    this.port = this.#server.address().port;
  }
  close() {
    this.withdraw();
    for (const guest of this.#guests) guest.socket.destroy();
    return new Promise((resolve) => (this.#server ? this.#server.close(resolve) : resolve()));
  }
  #secret(identity) {
    const known = this.#offer?.name === identity ? this.#offer : this.devices.find((d) => d.pairing.name === identity)?.pairing;
    return known ? Buffer.from(known.secret, "base64") : null;
  }

  // Pairing

  /** A code that works once, for one device, for ten minutes. */
  offer() {
    this.withdraw();
    this.#offer = fresh(this.#name, addresses(), this.port);
    this.#lapse = setTimeout(() => this.withdraw(), this.wait);
    this.#lapse.unref();
    return link(this.#offer);
  }
  withdraw() {
    clearTimeout(this.#lapse);
    this.#offer = undefined;
  }
  async forget(name) {
    this.devices = this.devices.filter((d) => d.pairing.name !== name);
    await this.#store.save(this.devices);
    for (const guest of this.#guests) if (guest.name === name) guest.socket.end();
    this.onChange();
  }
  connected() {
    return this.devices.filter((d) => [...this.#guests].some((g) => g.name === d.pairing.name && g.channel === "talk" && !g.renewed)).map((d) => d.device.name);
  }

  // The connection

  #welcome(socket) {
    // A few at most, and none that only sits there.
    if (this.#guests.size >= 16) return socket.destroy();
    const guest = { id: randomUUID(), socket, reader: new PacketReader(), send: (...m) => { if (!socket.destroyed) socket.write(message(...m)); } };
    this.#guests.add(guest);
    socket.setNoDelay(true);
    socket.setKeepAlive(true, 5000);
    const idle = setTimeout(() => { if (!guest.channel) socket.destroy(); }, 10_000);
    let line = Promise.resolve();
    socket.on("data", (data) => {
      let packets;
      try { packets = guest.reader.add(data); } catch { return socket.destroy(); }
      // One after the other, since pairing waits for the disk.
      for (const p of packets) line = line.then(() => this.#receive(p, guest)).catch((e) => guest.send("trouble", e.message));
    });
    socket.on("error", () => {});
    socket.on("close", () => {
      clearTimeout(idle);
      this.#guests.delete(guest);
      this.onChange();
    });
  }
  async #receive(packet, guest) {
    const m = read(packet);
    if (!m) return;
    if (!guest.channel) return m.name === "hello" ? this.#greet(guest, m.values) : undefined;
    if (m.name === "kept") return this.#keep(guest);
    // Nothing else until the secret from the code is replaced.
    if (guest.renewed || guest.channel !== "talk") return;
    switch (m.name) {
      case "say": if (typeof m.first === "string" && m.first.length <= 20_000) this.#brain.ask(m.first.trim(), this); break;
      case "stop": this.#brain.stop(this); break;
      case "answer": this.#brain.answer(String(m.first).toLowerCase(), m.second === true, this); break;
      case "unpair": await this.forget(guest.name); break;
    }
  }
  #greet(guest, { version: theirs, device, channel }) {
    if (theirs !== version) {
      guest.send("trouble", theirs > version ? "Update Swoop on your PC." : "Update Swoop on this device.");
      return guest.socket.end();
    }
    if (!["talk", "screen"].includes(channel) || typeof device?.id !== "string" || typeof device?.name !== "string") return guest.socket.destroy();
    guest.name = guest.socket.swoopName;
    const known = this.devices.find((d) => d.pairing.name === guest.name);
    const offered = this.#offer?.name === guest.name && channel === "talk" ? this.#offer : undefined;
    if (!known && !offered) return guest.socket.destroy();
    // The device tries every address here at once and keeps the first that answers. Several arrive together, so only
    // the first gets an answer. Otherwise each would close the one before, and the device is left with none.
    const now = performance.now();
    if ([...this.#guests].some((g) => g !== guest && g.name === guest.name && g.channel === channel && now - g.greeted < 1000)) return guest.socket.destroy();
    guest.greeted = now;
    // A device that comes back on another network leaves its old connection behind.
    for (const old of this.#guests) if (old !== guest && old.name === guest.name && old.channel === channel) old.socket.destroy();
    guest.device = { id: device.id.slice(0, 60), name: device.name.replace(/\s+/g, " ").slice(0, 40) };
    guest.channel = channel;
    guest.renewed = known ? undefined : renewed(offered);
    guest.send("welcome", {
      version, mac: this.#name, hosts: addresses(), port: this.port, displays: [], ...(guest.renewed && { renewed: guest.renewed }),
      // What this PC can't do yet, so nobody is offered a button for it.
      takesPasswords: false, takesKeys: false, takesFingers: false, takesCare: false, guessesEnd: false, tellsUsage: false,
    });
    if (!guest.renewed && channel === "talk") guest.send("state", this.state);
    this.onChange();
  }
  async #keep(guest) {
    if (!guest.renewed || this.#offer?.name !== guest.name) return;
    // Paired again, it takes its own place.
    this.devices = [...this.devices.filter((d) => d.device.id !== guest.device.id), { pairing: guest.renewed, device: guest.device }];
    await this.#store.save(this.devices);
    // The device has the new secret, so the one in the code is worth nothing from here on.
    this.withdraw();
    guest.renewed = undefined;
    guest.send("state", this.state);
    this.onChange();
  }

  /** What changed, for every device that is connected. */
  show(changes) {
    this.state = { ...this.state, ...changes };
    if (changes.question === null) delete this.state.question;
    for (const guest of this.#guests) if (guest.channel === "talk" && !guest.renewed) guest.send("state", this.state);
  }
}
