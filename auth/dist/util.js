export const MINUTE = 60_000;
export const DAY = 86_400_000;
// The name the mails give the account: short, one line, no control characters.
export function checkBrand(name) {
    if (name.trim() === "" || name.length > 40 || /\p{C}/u.test(name))
        throw new Error("the brand is empty, longer than 40 characters or has control characters");
    return name;
}
export const bytes = (s) => new TextEncoder().encode(s);
export async function hmac(key, text) {
    const k = await crypto.subtle.importKey("raw", bytes(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    return Array.from(new Uint8Array(await crypto.subtle.sign("HMAC", k, bytes(text))), (b) => b.toString(16).padStart(2, "0")).join("");
}
export const randomId = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
export function randomDigits() {
    for (;;) {
        const n = crypto.getRandomValues(new Uint32Array(1))[0];
        if (n < 4_294_000_000)
            return String(n % 1_000_000).padStart(6, "0");
    }
}
export const emptyWindow = () => ({ count: 0, since: 0 });
function roll(w, now, ms) {
    if (now - w.since >= ms) {
        w.count = 0;
        w.since = now;
    }
    return w;
}
export const windowFull = (w, now, ms, limit) => roll(w, now, ms).count >= limit;
export function windowAdd(w, now, ms) {
    roll(w, now, ms).count++;
}
export const windowIdle = (w, now, ms) => w.count === 0 || now - w.since >= ms;
// Wrong tries by each caller, a caller being the network a request came from. Kept in the memory of
// the object that counts and never written down, so no address is ever stored; a restart forgets them.
export class CallerCounts {
    ms;
    max;
    by = new Map();
    constructor(ms, max = 200) {
        this.ms = ms;
        this.max = max;
    }
    full(caller, now, limit) {
        const w = this.by.get(caller);
        return w !== undefined && windowFull(w, now, this.ms, limit);
    }
    add(caller, now) {
        let w = this.by.get(caller);
        if (!w) {
            if (this.by.size >= this.max)
                this.prune(now);
            if (this.by.size >= this.max)
                this.by.delete(this.by.keys().next().value);
            w = emptyWindow();
            this.by.set(caller, w);
        }
        windowAdd(w, now, this.ms);
    }
    forgive(caller) {
        this.by.delete(caller);
    }
    prune(now) {
        for (const [k, w] of this.by)
            if (now - w.since >= this.ms)
                this.by.delete(k);
    }
}
