// What Swoop's devices send each other: a kind, a length and the bytes. The same as Sources/Policy/Link/Wire.swift.
export const Kind = { message: 1, microphone: 2, speech: 3, format: 4, picture: 5 };
export const limit = 12_000_000;

export function packet(kind, body) {
  const head = Buffer.alloc(5);
  head[0] = kind;
  head.writeUInt32BE(body.length, 1);
  return Buffer.concat([head, body]);
}

/** Puts packets back together, however the network cut them up. Throws when it isn't Swoop on the other side. */
export class PacketReader {
  #buffer = Buffer.alloc(0);
  add(data) {
    this.#buffer = Buffer.concat([this.#buffer, data]);
    const packets = [];
    while (this.#buffer.length >= 5) {
      const kind = this.#buffer[0];
      const length = this.#buffer.readUInt32BE(1);
      if (kind < 1 || kind > 5 || length > limit) throw new Error("unreadable");
      if (this.#buffer.length < 5 + length) break;
      packets.push({ kind, body: Buffer.from(this.#buffer.subarray(5, 5 + length)) });
      this.#buffer = this.#buffer.subarray(5 + length);
    }
    return packets;
  }
}

// Swift writes a message as {"say":{"_0":"open Notepad"}} and one without a value as {"stop":{}}.
export function message(name, ...values) {
  const labels = values.length === 1 && values[0]?.constructor === Labels ? values[0].values : Object.fromEntries(values.map((v, i) => [`_${i}`, v]));
  return packet(Kind.message, Buffer.from(JSON.stringify({ [name]: labels })));
}
class Labels { constructor(values) { this.values = values; } }
/** For a message whose values have names. */
export const named = (values) => new Labels(values);

/** The name of a message and its values, or nothing when it can't be read. */
export function read({ kind, body }) {
  if (kind !== Kind.message) return undefined;
  try {
    const all = JSON.parse(body.toString("utf8"));
    const [name, ...more] = Object.keys(all);
    if (!name || more.length || typeof all[name] !== "object" || all[name] === null) return undefined;
    return { name, values: all[name], first: all[name]._0, second: all[name]._1 };
  } catch { return undefined; }
}
