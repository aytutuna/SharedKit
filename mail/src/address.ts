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

export function formatAddress(a: Address): string {
  let email: string;
  let name = "";
  if (typeof a === "string") {
    const m = /^([^<>]*)<([^<>]*)>\s*$/.exec(a);
    email = (m ? m[2]! : a).trim();
    if (m) name = m[1]!.trim().replace(/^"(.*)"$/, "$1");
  } else {
    email = String(a.email).trim();
    name = a.name ?? "";
  }
  if (!BARE.test(email) || email.length > 254) throw new InvalidMessage("bad address");
  name = oneLine(name);
  if (!name) return email;
  return `"${name.replace(/[\\"]/g, "\\$&")}" <${email}>`;
}
