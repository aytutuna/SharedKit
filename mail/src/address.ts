export type Address = string | { email: string; name?: string };

export class InvalidMessage extends Error {}

const BREAKS = [0x7f, 0x85, 0x2028, 0x2029];
const BARE = /^[^\s@<>()[\]\\,;:"]+@[^\s@<>()[\]\\,;:"]+\.[^\s@<>()[\]\\,;:"]+$/;

const isBreak = (ch: string) => {
  const c = ch.codePointAt(0)!;
  return c < 0x20 || BREAKS.includes(c);
};

export function hasBreak(s: string): boolean {
  return [...s].some(isBreak);
}

// line breaks and other control characters become one space
export function oneLine(s: string): string {
  return [...s].map((ch) => (isBreak(ch) ? " " : ch)).join("").replace(/ +/g, " ").trim();
}

// zero-width, bidi control and soft hyphen: invisible in a mail client, so they can disguise an address
const HIDDEN = (c: number) => c === 0xad || (c >= 0x200b && c <= 0x200f) || (c >= 0x202a && c <= 0x202e) || (c >= 0x2060 && c <= 0x2069) || c === 0xfeff;

function plain(email: string): boolean {
  return [...email].every((ch) => {
    const c = ch.codePointAt(0)!;
    return !isBreak(ch) && !(c >= 0x7f && c <= 0x9f) && !HIDDEN(c);
  });
}

export function formatAddress(a: Address): string {
  let email: string;
  let name = "";
  if (typeof a === "string") {
    const m = /^([^<>]*)<([^<>]*)>\s*$/.exec(a);
    email = (m ? m[2]! : a).trim();
    if (m) name = m[1]!.trim();
  } else {
    email = String(a.email).trim();
    name = a.name ?? "";
  }
  if (!BARE.test(email) || email.length > 254 || !plain(email)) throw new InvalidMessage("bad address");
  name = oneLine(name);
  // a name that arrives already quoted is unwrapped first, so it is not quoted twice
  if (name.length > 1 && name.startsWith('"') && name.endsWith('"')) name = name.slice(1, -1).replace(/\\(.)/g, "$1");
  if (!name) return email;
  return `"${name.replace(/[\\"]/g, "\\$&")}" <${email}>`;
}
