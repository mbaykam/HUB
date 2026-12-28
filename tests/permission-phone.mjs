import {createCipheriv, createDecipheriv, createECDH, createHash, createHmac, pbkdf2Sync} from "node:crypto";

/** The iPhone's side of the sealed line (HubSealedLine.swift), for tests on the PC. */
const NAME = "HUB permission screens 1", LETTERS = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const mac = (key, ...text) => { const one = createHmac("sha256", key); for (const part of text) one.update(part); return one.digest(); };
export const makeKey = secret => { const key = createECDH("prime256v1"); if (secret) key.setPrivateKey(secret); else key.generateKeys(); return key; };
const agree = (mine, theirs) => createHash("sha256").update(mine.computeSecret(theirs)).digest();

export function phoneCode(pc, phone) {
  const raw = pbkdf2Sync(Buffer.concat([pc, phone]), NAME + " code", 300_000, 10, "sha256");
  let bits = "", code = "";
  for (const one of raw) bits += one.toString(2).padStart(8, "0");
  for (let at = 0; at < 80; at += 5) code += LETTERS[parseInt(bits.slice(at, at + 5), 2)];
  return code;
}

export class PhoneLine {
  constructor(pc, key, once = makeKey()) { this.pc = pc; this.key = key; this.once = once; this.out = 0n; this.in = 0n; }
  get opening() { return this.once.getPublicKey(); }
  answer(pcOnce) {
    const salt = createHash("sha256").update(NAME).update(this.pc).update(this.key.getPublicKey()).update(this.opening).update(pcOnce).digest();
    const start = mac(salt, agree(this.once, pcOnce), agree(this.key, pcOnce), agree(this.once, this.pc));
    this.outKey = mac(start, Buffer.from([1])); this.inKey = mac(start, this.outKey, Buffer.from([2]));
  }
  #nonce(number) { const nonce = Buffer.alloc(12); nonce.writeBigUInt64BE(number, 4); return nonce; }
  seal(value) {
    const cipher = createCipheriv("aes-256-gcm", this.outKey, this.#nonce(this.out++));
    return Buffer.concat([cipher.update(Buffer.from(JSON.stringify(value))), cipher.final(), cipher.getAuthTag()]);
  }
  unseal(body) {
    const plain = createDecipheriv("aes-256-gcm", this.inKey, this.#nonce(this.in++));
    plain.setAuthTag(body.subarray(-16));
    return Buffer.concat([plain.update(body.subarray(0, -16)), plain.final()]);
  }
}
