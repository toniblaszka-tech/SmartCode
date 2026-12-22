// Which network addresses the server may connect to on a user's behalf (Server Connect, DeepSearch).
// Works on parsed addresses, never on their spelling: "::ffff:7f00:1", "0:0:0:0:0:0:0:1" and
// "127.0.0.1" are all the same machine.
import { BlockList, isIP } from "node:net";
import { lookup as dnsLookup, type LookupAddress } from "node:dns";

const v4 = new BlockList();
for (const [net, bits] of [["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16], ["172.16.0.0", 12],
  ["192.0.0.0", 24], ["192.0.2.0", 24], ["192.88.99.0", 24], ["192.168.0.0", 16], ["198.18.0.0", 15], ["198.51.100.0", 24], ["203.0.113.0", 24],
  ["224.0.0.0", 4], ["240.0.0.0", 4]] as const) v4.addSubnet(net, bits, "ipv4");

// IPv6: only global unicast (2000::/3) is public. Tunnels that carry an IPv4 address inside are excluded.
const v6public = new BlockList();
v6public.addSubnet("2000::", 3, "ipv6");
const v6blocked = new BlockList();
for (const [net, bits] of [["2001::", 23], ["2001:db8::", 32], ["2002::", 16], ["3fff::", 20]] as const) v6blocked.addSubnet(net, bits, "ipv6");

/** True for everything that is not a public internet address (also for text that is no address at all). */
export function isInternalAddress(ip: string): boolean {
  const a = ip.trim().replace(/^\[|\]$/g, "").replace(/%.*$/, "");
  const kind = isIP(a);
  if (kind === 4) return v4.check(a, "ipv4");
  if (kind === 6) return !v6public.check(a, "ipv6") || v6blocked.check(a, "ipv6");
  return true;
}

/** Same address, whatever the spelling. */
export function sameAddress(a: string, b: string): boolean {
  const ka = isIP(a), kb = isIP(b);
  if (!ka || ka !== kb) return false;
  const l = new BlockList();
  l.addAddress(a, ka === 4 ? "ipv4" : "ipv6");
  return l.check(b, kb === 4 ? "ipv4" : "ipv6");
}

/**
 * DNS lookup for outgoing connections: checked in the same step that opens the socket, so a name cannot
 * answer with a public address for the check and with an internal one for the connection (DNS rebinding).
 */
export function publicLookup(host: string, options: { all?: boolean; family?: number | string } | undefined,
                             cb: (err: Error | null, address?: string | LookupAddress[], family?: number) => void) {
  dnsLookup(host, { all: true, verbatim: true }, (err, list) => {
    if (err) return cb(err);
    if (!list.length || list.some((a) => isInternalAddress(a.address))) return cb(new Error("blocked address"));
    if (options?.all) return cb(null, list);
    cb(null, list[0]!.address, list[0]!.family);
  });
}

/** Key for rate limits: IPv4 as it is, IPv6 by /64 (one customer usually owns the whole /64). */
export function clientKey(ip: string): string {
  if (isIP(ip) !== 6) return ip;
  if (/^::ffff:\d+\.\d+\.\d+\.\d+$/i.test(ip)) return ip.slice(7);
  const [head = "", tail = ""] = ip.split("::");
  const h = head ? head.split(":") : [], t = tail ? tail.split(":") : [];
  const full = ip.includes("::") ? [...h, ...Array(Math.max(0, 8 - h.length - t.length)).fill("0"), ...t] : h;
  return `${full.slice(0, 4).map((x) => (parseInt(x, 16) || 0).toString(16)).join(":")}::/64`;
}
