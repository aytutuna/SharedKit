import { sha256, toBase64Url } from "./b64.js";
import { burnPasswordTime, equal, verifyPassword } from "./password.js";
import { DAY, MINUTE, bytes, checkBrand, emptyWindow, windowAdd, windowFull } from "./util.js";
const SESSION_IDLE_MS = 30 * DAY;
const SESSION_MAX_MS = 180 * DAY;
const SEEN_REFRESH_MS = 3_600_000;
const FRESH_MS = 10 * MINUTE;
const MAX_SESSIONS = 20;
const ASKS_PER_DAY = 3;
const REAUTH_WINDOW_MS = 15 * MINUTE;
const REAUTH_FAILS = 10;
export const identityName = (provider, sub) => sha256(`lazy identity v1\0${provider}\0${sub}`);
// One person's sign-in methods and sessions, under a random id that nothing else is derived from.
// It knows nothing of any app's data; apps ask it who a session belongs to. Counting wrong tries at
// the front door is the address object's job; this one counts only the checks made with a live
// session (changing the password, deleting the account).
export class AccountCore {
    store;
    deps;
    s;
    brand;
    constructor(store, deps) {
        this.store = store;
        this.deps = deps;
        // Checked once, so a bad name stops the object before it sends, charges or saves anything.
        this.brand = checkBrand(deps.brand?.() ?? "Lazy");
    }
    async load() {
        this.s = await this.store.get();
    }
    clock = () => this.deps.now?.() ?? Date.now();
    async save() {
        await this.store.put(this.s);
        const next = this.nextWake();
        if (next !== undefined)
            await this.store.wakeBy(next);
    }
    // When the first session lapses; no wake while there is none to lapse.
    nextWake() {
        const times = this.s.sessions.map((x) => Math.min(x.seen + SESSION_IDLE_MS, x.created + SESSION_MAX_MS));
        return times.length > 0 ? Math.min(...times) + 1 : undefined;
    }
    // Tells the person by mail that something about their sign-in changed; a failure to send is ignored.
    notify(subject, text) {
        this.deps.defer(this.deps.mailer().send({ to: this.s.email, subject, text }).catch(() => undefined));
    }
    // False when the id is taken.
    async create(id, email, password, identity, now = this.clock()) {
        if (this.s)
            return false;
        this.s = { id, email, created: now, password, identities: identity ? [identity] : [], sessions: [], reauth: emptyWindow() };
        await this.save();
        return true;
    }
    async addIdentity(identity) {
        const s = this.s;
        if (!s)
            return "gone";
        if (!s.identities.some((i) => i.id === identity.id)) {
            s.identities.push(identity);
            await this.save();
            this.notify(`A sign-in method was added to your ${this.brand} account`, `${identity.provider === "apple" ? "Sign in with Apple" : "Sign in with Google"} can now sign in to your ${this.brand} account. If that was not you, change your password and remove the sessions you do not know in the app.`);
        }
        return "ok";
    }
    async open(login, now = this.clock()) {
        const s = this.s;
        if (!s)
            return { ok: false, why: "bad" };
        const secret = toBase64Url(crypto.getRandomValues(new Uint8Array(32)));
        const id = toBase64Url(crypto.getRandomValues(new Uint8Array(9)));
        // A device that signs in again replaces its own earlier session for the same app.
        s.sessions = s.sessions.filter((x) => !(x.app === login.app && x.device === login.device));
        s.sessions.push({ id, hash: await sha256(secret), app: login.app, device: login.device, label: login.label, created: now, seen: now });
        if (s.sessions.length > MAX_SESSIONS)
            s.sessions.sort((a, b) => a.seen - b.seen).splice(0, s.sessions.length - MAX_SESSIONS);
        await this.save();
        return { ok: true, token: `${s.id}.${secret}`, session: id };
    }
    // Takes as long for an account without a password as for one with it.
    async verifyPassword(password) {
        const rec = this.s?.password;
        if (!rec) {
            await burnPasswordTime(this.deps.stages?.());
            return false;
        }
        return verifyPassword(password, rec);
    }
    async check(secret, now = this.clock()) {
        const s = this.s;
        if (!s)
            return undefined;
        const hash = bytes(await sha256(secret));
        const found = s.sessions.find((x) => equal(bytes(x.hash), hash));
        if (!found)
            return undefined;
        if (now - found.seen > SESSION_IDLE_MS || now - found.created > SESSION_MAX_MS) {
            s.sessions = s.sessions.filter((x) => x !== found);
            await this.save();
            return undefined;
        }
        if (now - found.seen >= SEEN_REFRESH_MS) {
            found.seen = now;
            await this.save();
        }
        return { account: s.id, session: found.id, app: found.app, device: found.device, fresh: now - found.created < FRESH_MS };
    }
    exists() {
        return this.s !== undefined;
    }
    // Whether a session still stands, for open connections to ask now and then.
    // A session counts as used while a connection made with it is open, but lapses at its absolute end.
    async alive(session, now = this.clock()) {
        const found = this.s?.sessions.find((x) => x.id === session);
        if (!found || now - found.seen > SESSION_IDLE_MS || now - found.created > SESSION_MAX_MS)
            return false;
        if (now - found.seen >= SEEN_REFRESH_MS) {
            found.seen = now;
            await this.save();
        }
        return true;
    }
    sessions(current) {
        return (this.s?.sessions ?? []).map(({ hash, ...x }) => ({ ...x, current: x.id === current }));
    }
    async revoke(id) {
        const s = this.s;
        if (!s || !s.sessions.some((x) => x.id === id))
            return false;
        s.sessions = s.sessions.filter((x) => x.id !== id);
        await this.save();
        return true;
    }
    async checkPassword(password, now) {
        const s = this.s;
        if (typeof password !== "string" || !s.password)
            return "bad";
        if (windowFull(s.reauth, now, REAUTH_WINDOW_MS, REAUTH_FAILS))
            return "locked";
        windowAdd(s.reauth, now, REAUTH_WINDOW_MS);
        await this.save();
        if (!(await verifyPassword(password, s.password)))
            return "bad";
        s.reauth.count = 0;
        return "ok";
    }
    // A session made in the last minutes may act on its own; an older one has to show the password,
    // and where there is none it has to sign in again.
    async reauth(fresh, password, now) {
        const s = this.s;
        if (!s)
            return "bad";
        if (fresh)
            return "ok";
        if (!s.password)
            return "need-fresh";
        return this.checkPassword(password, now);
    }
    // Even a new session shows the password, if the account has one.
    async authorizeEmailChange(password, now = this.clock()) {
        if (!this.s)
            return "bad";
        return this.s.password ? this.checkPassword(password, now) : "ok";
    }
    // Whether another request of this kind is allowed today; nothing is counted.
    async canAsk(kind, now = this.clock()) {
        const mine = (this.s?.asks?.[kind] ?? []).filter((t) => now - t < DAY);
        return Boolean(this.s) && mine.length < ASKS_PER_DAY;
    }
    // A few requests a day for mail that goes to an address, counted when asked, after the mail went.
    async ask(kind, now = this.clock()) {
        const s = this.s;
        if (!s)
            return false;
        s.asks ??= {};
        const mine = (s.asks[kind] ?? []).filter((t) => now - t < DAY);
        if (mine.length >= ASKS_PER_DAY)
            return false;
        mine.push(now);
        s.asks[kind] = mine;
        await this.save();
        return true;
    }
    async setPassword(next, current, fresh, session, now = this.clock()) {
        const r = await this.reauth(fresh, current, now);
        if (r !== "ok")
            return r;
        const s = this.s;
        s.password = next;
        s.sessions = s.sessions.filter((x) => x.id === session);
        await this.save();
        this.notify(`Your ${this.brand} password was changed`, `The password of your ${this.brand} account was changed and your other sessions were signed out. If that was not you, ask for a sign-in code and change it again.`);
        return "ok";
    }
    authorizeDelete(fresh, password, now = this.clock()) {
        return this.reauth(fresh, password, now);
    }
    mailAddress() {
        return this.s?.email;
    }
    // Every session but the one that asked ends.
    async setEmail(email, keep) {
        if (!this.s)
            return;
        this.s.email = email;
        this.s.sessions = this.s.sessions.filter((x) => x.id === keep);
        await this.save();
    }
    me() {
        const s = this.s;
        if (!s)
            return undefined;
        return { email: s.email, created: s.created, providers: [...new Set(s.identities.map((i) => i.provider))], password: Boolean(s.password), sessions: s.sessions.length };
    }
    identityIds() {
        return (this.s?.identities ?? []).map((i) => i.id);
    }
    export() {
        const s = this.s;
        if (!s)
            return undefined;
        return {
            email: s.email,
            created: s.created,
            hasPassword: Boolean(s.password),
            identities: s.identities.map((i) => ({ provider: i.provider, subjectHash: i.id })),
            sessions: s.sessions.map(({ hash, ...x }) => x),
        };
    }
    // Every session ends, the caller's included. Deletion starts here, so a device that is still signed in cannot write after the apps have erased.
    async revokeAll() {
        const s = this.s;
        if (!s || s.sessions.length === 0)
            return 0;
        const count = s.sessions.length;
        s.sessions = [];
        await this.save();
        return count;
    }
    async erase() {
        const gone = { sessions: this.s?.sessions.length ?? 0, identities: this.s?.identities.length ?? 0 };
        await this.store.cancel();
        await this.store.erase();
        this.s = undefined;
        return gone;
    }
    // Forgets sessions that have lapsed.
    async sweep() {
        const s = this.s;
        if (!s)
            return;
        const now = this.clock();
        s.sessions = s.sessions.filter((x) => now - x.seen <= SESSION_IDLE_MS && now - x.created <= SESSION_MAX_MS);
        await this.save();
    }
}
