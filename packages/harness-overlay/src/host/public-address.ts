// Keeps web reading on the public internet. A public-looking name can point at
// the router or another device at home, so the address behind it is checked too.
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";

export function isPublicAddress(ip: string): boolean {
  if (isIP(ip) === 4) {
    const [a, b] = ip.split(".").map(Number) as [number, number];
    return !(a === 0 || a === 10 || a === 127 || a === 169 && b === 254 || a === 172 && b >= 16 && b <= 31 || a === 192 && b === 168 ||
      a === 100 && b >= 64 && b <= 127 || a >= 224 || a === 198 && (b === 18 || b === 19));
  }
  const lower = ip.toLowerCase();
  return isIP(ip) === 6 && !/^(::|fc|fd|fe[89ab]|ff)/.test(lower) && !lower.includes(":ffff:");
}

type Resolve = (host: string) => Promise<{ address: string }[]>;
const resolveAll: Resolve = host => lookup(host, { all: true });

/** Throws unless every address behind this web address is public. */
export async function assertPublicHost(url: string, resolve: Resolve = resolveAll): Promise<void> {
  const host = new URL(url).hostname.replace(/^\[|\]$/g, "");
  const addresses = isIP(host) ? [{ address: host }] : await resolve(host);
  if (!addresses.length || addresses.some(a => !isPublicAddress(a.address))) throw new Error("Private network addresses are not available to web reading");
}

/** `fetch`, but only to public addresses. Redirects must be followed by the caller, one request each. */
export function publicOnly(fetcher: typeof fetch, resolve: Resolve = resolveAll): typeof fetch {
  return (async (input: any, init?: RequestInit) => {
    await assertPublicHost(typeof input === "string" ? input : input.url ?? String(input), resolve);
    return fetcher(input, init);
  }) as typeof fetch;
}
