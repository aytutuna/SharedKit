import { identityName } from "./account.js";
import { sha256, toBase64Url } from "./b64.js";
import { canonicalEmail, normalizeEmail } from "./email.js";
import { IdentityRejectedError, KeysUnavailableError, ProviderNotConfiguredError, verifyIdToken } from "./oidc.js";
import { burnPasswordTime, equal, hashPassword, passwordOk } from "./password.js";
import { MINUTE, bytes, hmac, randomId } from "./util.js";
const ID = /^[0-9a-f]{32}$/;
const TOKEN = /^Bearer ([0-9a-f]{32})\.([A-Za-z0-9_-]{43})$/;
const NONCE_MS = 10 * MINUTE;
// Sign-in, sessions and deletion for the Lazy account, with no idea where anything is stored.
export class AccountService {
    dir;
    cfg;
    data;
    constructor(dir, cfg, data = {}) {
        this.dir = dir;
        this.cfg = cfg;
        this.data = data;
    }
    clock = () => this.cfg.now?.() ?? Date.now();
    // The app and device a session is being made for, or nothing if the body does not say.
    login(body) {
        const { app, device, label } = body;
        if (typeof app !== "string" || !this.cfg.apps.includes(app))
            return undefined;
        if (typeof device !== "string" || !ID.test(device))
            return undefined;
        if (label !== undefined && (typeof label !== "string" || label.length > 64))
            return undefined;
        return { app, device, label: (label ?? "").replace(/\p{C}/gu, "") };
    }
    // The signed-in account of an Authorization header, or nothing. Other Lazy services call this too.
    async session(authorization) {
        const m = TOKEN.exec(authorization ?? "");
        if (!m)
            return undefined;
        const found = await this.dir.account(m[1]).check(m[2]);
        return found && found.account === m[1] ? found : undefined;
    }
    // Whether a session still stands; open connections ask now and then.
    alive(account, session) {
        return this.dir.account(account).alive(session);
    }
    async address(email) {
        const typed = normalizeEmail(email);
        if (!typed || !this.cfg.idKey)
            return undefined;
        const canonical = canonicalEmail(typed);
        return { typed, canonical, port: this.dir.address(await hmac(this.cfg.idKey, `lazy address v1\0${canonical}`)) };
    }
    async entered(r, id) {
        if (!r.ok)
            return { ok: false, why: "bad" };
        return { ok: true, token: r.token, session: r.session, account: await this.dir.account(id).me() };
    }
    async signup(email) {
        const a = await this.address(email);
        if (!a)
            return normalizeEmail(email) ? "not-configured" : "bad-email";
        return a.port.requestSignup(a.typed, a.canonical);
    }
    async code(email) {
        const a = await this.address(email);
        if (!a)
            return normalizeEmail(email) ? "not-configured" : "bad-email";
        return a.port.requestSignin(a.canonical);
    }
    // The password arrives with the code, so what is confirmed is what this request holds.
    async confirm(email, code, password, login, caller = "") {
        const a = await this.address(email);
        if (!a)
            return { ok: false, why: normalizeEmail(email) ? "not-configured" : "bad-email" };
        if (!passwordOk(password))
            return { ok: false, why: "bad-password" };
        const taken = await a.port.takeCode("signup", code, a.canonical, caller);
        if (!taken.ok)
            return { ok: false, why: "bad" };
        const id = randomId();
        const account = this.dir.account(id);
        await account.create(id, taken.mailTo, await hashPassword(password, this.cfg.stages));
        if (!(await a.port.bindAccount(id, taken.mailTo))) {
            await account.erase();
            return { ok: false, why: "bad" };
        }
        return this.entered(await account.open(login), id);
    }
    async signinCode(email, code, login, caller = "") {
        const a = await this.address(email);
        if (!a)
            return { ok: false, why: normalizeEmail(email) ? "not-configured" : "bad-email" };
        const taken = await a.port.takeCode("signin", code, a.canonical, caller);
        if (!taken.ok || !taken.account)
            return { ok: false, why: "bad" };
        return this.entered(await this.dir.account(taken.account).open(login), taken.account);
    }
    async signinPassword(email, password, login, caller = "") {
        const a = await this.address(email);
        if (!a)
            return { ok: false, why: normalizeEmail(email) ? "not-configured" : "bad-email" };
        if (typeof password !== "string" || password.length > 1024)
            return { ok: false, why: "bad-password" };
        const turn = await a.port.passwordTry(caller);
        if (turn === "locked")
            return { ok: false, why: "locked" };
        if (turn === "slow")
            await (this.cfg.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms))))(1000);
        const id = await a.port.account();
        if (!id) {
            await burnPasswordTime(this.cfg.stages);
            return { ok: false, why: "bad" };
        }
        const account = this.dir.account(id);
        if (!(await account.verifyPassword(password)))
            return { ok: false, why: "bad" };
        await a.port.passwordGood(caller);
        return this.entered(await account.open(login), id);
    }
    // A nonce the app takes to Apple or Google: random, stamped with its expiry and signed, so the
    // sign-in that uses it is one this server asked for.
    async nonce() {
        if (!this.cfg.nonceKey)
            return undefined;
        const body = `${toBase64Url(crypto.getRandomValues(new Uint8Array(18)))}.${this.clock() + NONCE_MS}`;
        return `${body}.${await hmac(this.cfg.nonceKey, `lazy nonce v1\0${body}`)}`;
    }
    // Whether a nonce is one this server issued and has not let lapse; nothing is spent.
    async nonceValid(nonce) {
        return typeof nonce === "string" && this.nonceGood(nonce);
    }
    // True once for a nonce this server issued and has not seen spent; for bot checks that ask for a proof bound to one.
    async spendNonce(nonce) {
        if (typeof nonce !== "string" || !(await this.nonceGood(nonce)))
            return false;
        return this.dir.once(await sha256(`nonce:${nonce}`)).take(this.clock() + NONCE_MS + MINUTE);
    }
    async nonceGood(nonce) {
        const m = /^([A-Za-z0-9_-]{24})\.(\d{10,16})\.([0-9a-f]{64})$/.exec(nonce);
        if (!m || !this.cfg.nonceKey || Number(m[2]) < this.clock())
            return false;
        return equal(bytes(await hmac(this.cfg.nonceKey, `lazy nonce v1\0${m[1]}.${m[2]}`)), bytes(m[3]));
    }
    // Both providers hand the app an ID token for the nonce this server issued (Apple's carries its
    // SHA-256, Google's the nonce itself). A token and a nonce are good for one sign-in each.
    async social(provider, idToken, nonce, login, caller = "") {
        if (typeof idToken !== "string" || typeof nonce !== "string")
            return { ok: false, why: "bad-input" };
        if (!(await this.nonceGood(nonce)))
            return { ok: false, why: "refused" };
        let ident;
        try {
            ident = await verifyIdToken(provider, idToken, provider === "apple" ? await sha256(nonce) : nonce, provider === "apple" ? this.cfg.appleAudiences : this.cfg.googleAudiences, this.cfg.keys, this.clock());
        }
        catch (e) {
            if (e instanceof ProviderNotConfiguredError)
                return { ok: false, why: "not-configured" };
            if (e instanceof KeysUnavailableError)
                return { ok: false, why: "unavailable" };
            if (e instanceof IdentityRejectedError)
                return { ok: false, why: "refused" };
            throw e;
        }
        const id = await identityName(provider, ident.sub);
        const identity = this.dir.identity(id);
        // The nonce is spent for the whole service, not per subject: one sign-in each.
        if (!(await identity.use(await sha256(idToken), ident.exp)) || !(await this.spendNonce(nonce)))
            return { ok: false, why: "refused" };
        const known = await identity.account();
        if (known) {
            const r = await this.dir.account(known).open(login);
            if (!r.ok)
                await identity.erase();
            return r.ok ? this.entered(r, known) : { ok: false, why: "refused" };
        }
        const a = await this.address(ident.email);
        if (!a)
            return { ok: false, why: ident.email ? (normalizeEmail(ident.email) ? "not-configured" : "no-email") : "no-email" };
        // The address already has an account: the owner says yes by code before anything is linked.
        if (await a.port.account()) {
            const sent = await a.port.requestLink(a.canonical, { id, provider, app: login.app, device: login.device });
            return sent === "sent" ? { ok: false, why: "link-code" } : { ok: false, why: sent === "none" ? "refused" : sent };
        }
        const fresh = randomId();
        const account = this.dir.account(fresh);
        // The link is written before the account that holds it, so deleting the account cannot miss it.
        // If another first sign-in of this subject got there first, this one signs into that account.
        const holder = await identity.claim(fresh);
        if (holder !== fresh) {
            const r = await this.dir.account(holder).open(login);
            return r.ok ? this.entered(r, holder) : { ok: false, why: "refused" };
        }
        await account.create(fresh, a.typed, undefined, { id, provider });
        if (!(await a.port.bindAccount(fresh, a.typed))) {
            await account.erase();
            await identity.release(fresh);
            return { ok: false, why: "refused" };
        }
        return this.entered(await account.open(login), fresh);
    }
    async confirmLink(email, code, login, caller = "") {
        const a = await this.address(email);
        if (!a)
            return { ok: false, why: normalizeEmail(email) ? "not-configured" : "bad-email" };
        // The code finishes the sign-in that asked for it, on that device and nowhere else; entered
        // anywhere else it is not spent.
        const taken = await a.port.takeCode("link", code, a.canonical, caller, { device: login.device, app: login.app });
        const link = taken.ok ? taken.extra : undefined;
        if (!taken.ok || !taken.account || !link)
            return { ok: false, why: "bad" };
        const identity = this.dir.identity(link.id);
        const account = this.dir.account(taken.account);
        await identity.bind(taken.account);
        if ((await account.addIdentity({ id: link.id, provider: link.provider })) === "gone") {
            await identity.erase();
            return { ok: false, why: "bad" };
        }
        return this.entered(await account.open(login), taken.account);
    }
    me = (s) => this.dir.account(s.account).me();
    sessions = (s) => this.dir.account(s.account).sessions(s.session);
    revoke = (s, id) => this.dir.account(s.account).revoke(id);
    signout = (s) => this.dir.account(s.account).revoke(s.session);
    // A first password, on an account that has none, needs a code from the current address, whatever
    // the age of the session; a change needs the old password or a new session.
    async setPassword(s, password, current, code, caller = "") {
        if (!passwordOk(password))
            return "bad-password";
        const account = this.dir.account(s.account);
        let fresh = s.fresh;
        if (!(await account.me())?.password) {
            const email = await account.mailAddress();
            const a = email ? await this.address(email) : undefined;
            const taken = a ? await a.port.takeCode("setpw", code, a.canonical, caller) : undefined;
            if (!taken?.ok || taken.extra !== s.account)
                return "bad";
            fresh = true;
        }
        return account.setPassword(await hashPassword(password, this.cfg.stages), typeof current === "string" ? current : undefined, fresh, s.session);
    }
    // Mails that code to the current address of an account without a password.
    async passwordCode(s) {
        const account = this.dir.account(s.account);
        if ((await account.me())?.password)
            return "bad";
        if (!(await account.canAsk("password")))
            return "limited";
        const email = await account.mailAddress();
        const a = email ? await this.address(email) : undefined;
        if (!a)
            return "bad";
        const r = await a.port.requestOldCheck(a.canonical, s.account, "setpw");
        // The day's count is for mail that went; a refusal by the mail budget or the address's own window is not one.
        if (r === "sent")
            await account.ask("password");
        return r === "none" ? "bad" : r;
    }
    // The email is the way back into the account, so a change takes a new session, the password if
    // there is one, and a code from each mailbox: the current address and the new one.
    async changeEmail(s, email, password) {
        if (!s.fresh)
            return "need-fresh";
        const a = await this.address(email);
        if (!a)
            return normalizeEmail(email) ? "not-configured" : "bad-email";
        const account = this.dir.account(s.account);
        const ok = await account.authorizeEmailChange(typeof password === "string" ? password : undefined);
        if (ok !== "ok")
            return ok;
        if (!(await account.canAsk("email")))
            return "limited";
        const old = await account.mailAddress();
        const previous = old ? await this.address(old) : undefined;
        if (!previous)
            return "bad";
        // The same address in another spelling is no change.
        if (previous.canonical === a.canonical)
            return "bad-email";
        const asked = await previous.port.requestOldCheck(previous.canonical, s.account, "emailold", undefined, { typed: a.typed, canonical: a.canonical });
        if (asked !== "sent")
            return asked === "none" ? "bad" : asked;
        const sent = await a.port.requestEmail(a.typed, a.canonical, s.account);
        if (sent === "sent")
            await account.ask("email");
        return sent;
    }
    // The old address is told before the account moves, and the change waits until that mail has gone;
    // then every other session ends.
    async confirmEmail(s, email, code, caller = "", oldCode) {
        if (!s.fresh)
            return "need-fresh";
        const a = await this.address(email);
        if (!a)
            return "bad-email";
        const account = this.dir.account(s.account);
        const old = await account.mailAddress();
        const previous = old ? await this.address(old) : undefined;
        if (!previous)
            return "bad";
        // Both codes have to be right before either is spent, so a wrong one does not cost the other.
        const proof = await previous.port.takeCode("emailold", oldCode, previous.canonical, caller, undefined, undefined, true);
        if (!proof.ok)
            return "bad";
        const wants = proof.extra;
        if (wants?.account !== s.account || wants.to !== a.canonical)
            return "bad";
        const taken = await a.port.takeCode(`email:${s.account}`, code, a.canonical, caller, undefined, undefined, true);
        if (!taken.ok || taken.extra !== s.account)
            return "bad";
        await previous.port.dropCode("emailold");
        await a.port.dropCode(`email:${s.account}`);
        if (!(await previous.port.notifyChange(old, "changing", taken.mailTo)))
            return "mail-failed";
        // The old address is let go first, so a stop half way leaves an address unbound, never one bound to nothing.
        if (previous.canonical !== a.canonical)
            await previous.port.unbind(s.account);
        if (!(await a.port.bindAccount(s.account, taken.mailTo))) {
            await previous.port.bindAccount(s.account, old);
            return "bad";
        }
        await account.setEmail(taken.mailTo, s.session);
        await a.port.notifyChange(taken.mailTo, "changed", old);
        return "ok";
    }
    async export(s) {
        const apps = {};
        for (const [k, d] of Object.entries(this.data))
            apps[k] = await d.export(s.account);
        return { account: await this.dir.account(s.account).export(), apps };
    }
    // A session that is not new has to show the password. Everything that hangs off the account goes
    // first, and each step can be run again; the account itself goes last.
    async delete(s, password) {
        const acct = this.dir.account(s.account);
        const ok = await acct.authorizeDelete(s.fresh, typeof password === "string" ? password : undefined);
        if (ok !== "ok")
            return { ok: false, why: ok };
        // Sessions end first, so another signed-in device cannot write app data after its erase. Then the
        // apps: one that cannot finish leaves the account as it was, with every sign-in method still
        // there, so the person signs in again and deletes again.
        const revoked = await acct.revokeAll();
        const apps = {};
        for (const [k, d] of Object.entries(this.data))
            apps[k] = await d.erase(s.account);
        // The address next: a stop half way leaves an account nobody can reach by email, which a
        // second delete finishes, never an address bound to an account that is gone.
        const email = await acct.mailAddress();
        const a = email ? await this.address(email) : undefined;
        if (a)
            await a.port.unbind(s.account);
        for (const id of await acct.identityIds())
            await this.dir.identity(id).erase();
        const own = await acct.erase();
        return { ok: true, deleted: { account: true, ...own, sessions: Math.max(own.sessions, revoked), apps } };
    }
}
